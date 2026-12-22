//
//  RiveController.swift
//  RiveRuntime
//
//  Created by Cursor Assistant on 2/20/26.
//

import Foundation
import Combine
#if !os(macOS) || RIVE_MAC_CATALYST
import UIKit
#endif

// MARK: - RiveControllerDelegate

@MainActor
protocol RiveControllerDelegate: AnyObject, ScaleProvider {
    var drawableSize: CGSize { get }
    /// Reports focus discovery changes that may unblock a pending view request.
    func controllerDidChangeFocusability(_ controller: RiveController)
    #if !os(macOS) || RIVE_MAC_CATALYST
    var accessibilityContainer: AnyObject { get }
    func controller(_ controller: RiveController, didUpdateModalState isModal: Bool) -> Bool
    #endif
}

// MARK: - RiveController

/// Coordinates playback, rendering, and input behavior for a Rive view.
///
/// Native focus and confirmed first-responder ownership permit authored input through
/// ``KeyboardController``. Only native focus enables unhandled keys to fall back
/// to ``FocusController`` navigation. Platform adapters manage acquiring and losing
/// ownership; this controller coordinates the resulting Rive behavior.
@MainActor
final class RiveController {
    let rive: Rive
    var isPaused = false {
        didSet {
            guard oldValue != isPaused else { return }
            focusController.isPaused = isPaused
            keyboardController.isPaused = isPaused
            if isPaused {
                resetTiming()
            } else {
                // Resume with an advance even if settled, so focus state
                // can be refreshed after polling was paused.
                markDirty()
            }
        }
    }

    private(set) var isSettled = false {
        didSet {
            guard oldValue != isSettled else { return }

            if isSettled {
                // Nil lastTimestamp so the first advance after re-unsettling
                // starts at delta 0 instead of jumping by the wall-clock
                // time spent settled.
                resetTiming()
            }

            #if TESTING
            onIsSettledChangedForTesting?(isSettled)
            #endif
        }
    }

    private var hasPendingSettle = false
    private var isDirty = false

    private var cancellables = Set<AnyCancellable>()
    private var settledStreamTask: Task<Void, Never>?
    private var dirtyStreamTasks: [ViewModelInstance.ViewModelInstanceHandle: Task<Void, Never>] = [:]
    private let inputHandler: InputHandler
    /// The worker's command queue, drained once per frame so listeners run
    /// before the frame advances even when the main queue is busy.
    private let commandQueue: CommandQueueProtocol
    private weak var delegate: RiveControllerDelegate?
    private var lastTimestamp: TimeInterval?
    private var hasProcessedFirstDraw = false
    private var wasOnscreen = false
    private var lastDrawnDrawableSize: CGSize?
    private var lastSentDisplayScale: CGFloat?

    private let focusController: FocusController
    private let keyboardController: KeyboardController

    #if !os(macOS) || RIVE_MAC_CATALYST
    let semanticsController: SemanticsController

    var semantics: Semantics {
        get { semanticsController.semantics }
        set { semanticsController.semantics = newValue }
    }
    #endif

    // MARK: Testing
    #if TESTING
    var onIsSettledChangedForTesting: ((Bool) -> Void)?
    var onHasPendingSettleForTesting: (() -> Void)?
    var onDirtyObservationStartedForTesting: ((ViewModelInstance.ViewModelInstanceHandle) -> Void)?
    var onDirtyObservationCancelledForTesting: ((ViewModelInstance.ViewModelInstanceHandle) -> Void)?
    var dirtyObservationHandlesForTesting: Set<ViewModelInstance.ViewModelInstanceHandle> {
        return Set(dirtyStreamTasks.keys)
    }
    #endif

    // MARK: -

    #if !os(macOS) || RIVE_MAC_CATALYST
    init(
        rive: Rive,
        delegate: RiveControllerDelegate,
        focusSystem: any FocusSystem,
        hasNativeFocus: Bool = false,
        accessibility: UIAccessibilityProtocol.Type = UIAccessibility.self,
        notificationCenter: NotificationCenterProtocol = NotificationCenter.default
    ) {
        RiveLog.debug(tag: .view, "[RiveUIView] Initializing controller")
        self.rive = rive
        self.delegate = delegate
        let commandQueue = rive.file.worker.dependencies.workerService.dependencies.commandQueue
        self.commandQueue = commandQueue
        self.inputHandler = InputHandler(dependencies: .init(commandQueue: commandQueue))
        self.focusController = FocusController(
            dependencies: .init(
                stateMachine: rive.stateMachine,
                focusSystem: focusSystem
            ),
            hasNativeFocus: hasNativeFocus
        )

        self.keyboardController = KeyboardController(dependencies: .init(stateMachine: rive.stateMachine))
        self.semanticsController = SemanticsController(
            dependencies: .init(
                stateMachine: rive.stateMachine,
                accessibility: accessibility,
                notificationCenter: notificationCenter
            )
        )

        setupSubscriptions()
        focusController.delegate = self
        keyboardController.delegate = self
        semanticsController.delegate = self
    }
    #else
    init(
        rive: Rive,
        delegate: RiveControllerDelegate,
        focusSystem: any FocusSystem,
        hasNativeFocus: Bool = false
    ) {
        RiveLog.debug(tag: .view, "[RiveUIView] Initializing controller")
        self.rive = rive
        self.delegate = delegate
        let commandQueue = rive.file.worker.dependencies.workerService.dependencies.commandQueue
        self.commandQueue = commandQueue
        self.inputHandler = InputHandler(dependencies: .init(commandQueue: commandQueue))
        self.focusController = FocusController(
            dependencies: .init(
                stateMachine: rive.stateMachine,
                focusSystem: focusSystem
            ),
            hasNativeFocus: hasNativeFocus
        )

        self.keyboardController = KeyboardController(dependencies: .init(stateMachine: rive.stateMachine))
        setupSubscriptions()
        focusController.delegate = self
        keyboardController.delegate = self
    }
    #endif

    deinit {
        // Deinitialization is nonisolated; finish focus teardown on the main
        // actor without retaining this controller after its lifetime ends.
        Task { @MainActor [focusController, keyboardController] in
            focusController.invalidate()
            keyboardController.invalidate()
        }
        settledStreamTask?.cancel()
        for (handle, task) in dirtyStreamTasks {
            task.cancel()
            #if TESTING
            onDirtyObservationCancelledForTesting?(handle)
            #endif
        }
    }

    func handleInput(_ input: Input) {
        RiveLog.trace(tag: .view, "[RiveUIView] Handling input event")
        inputHandler.handle(input, in: rive.stateMachine)
        markDirty()
    }

    func resetTiming() {
        RiveLog.trace(tag: .view, "[RiveUIView] Resetting frame timing")
        // This will cause the initial advance on next play to be 0.
        lastTimestamp = nil
    }

    func invalidate() {
        focusController.invalidate()
        keyboardController.invalidate()
    }

    /// Offers keyboard input to Rive before trying focus navigation.
    ///
    /// The native event adapter supplies focus ownership. First-responder
    /// ownership enables authored input without native navigation. Once native
    /// focus is active, unhandled keys can fall back to focus traversal.
    /// A `false` result leaves the event to its platform without assuming that
    /// native focus actually left Rive.
    func handleKeyInput(
        _ key: StateMachine.Key,
        modifiers: StateMachine.KeyModifiers,
        isPressed: Bool,
        isRepeat: Bool,
        hasNativeFocus: Bool,
        hasExplicitKeyboardFocus: Bool = false
    ) -> Bool {
        guard hasNativeFocus || hasExplicitKeyboardFocus else { return false }
        if keyboardController.keyInput(key, modifiers: modifiers, isPressed: isPressed, isRepeat: isRepeat) {
            return true
        }
        // First-responder ownership can precede UIKit keyboard navigation.
        // Let UIKit establish native focus before attempting navigation fallback.
        guard hasNativeFocus else { return false }
        return focusController.handleNavigationKey(key, modifiers: modifiers, isPressed: isPressed)
    }

    func advance(
        now: TimeInterval,
        isOnscreen: Bool,
        drawableSize: CGSize,
        scaleProvider: ScaleProvider
    ) -> RiveUIRendererConfiguration? {
        /*
         | Condition                                             | Advance?                         | Draw? |
         |-------------------------------------------------------|----------------------------------|-------|
         | First frame (hasProcessedFirstDraw == false)          | Yes (always, delta 0)           | Yes   |
         | Paused && hasProcessedFirstDraw && !sizeChanged       | No                               | No    |
         | Settled && !becameOnscreen && !sizeChanged && !first  | No                               | No    |
         | Unsettled && offscreen && !first frame                | Yes                              | No    |
         | Unsettled && onscreen                                 | Yes                              | Yes   |
         | Settled && becameOnscreen                             | No                               | Yes   |
         | Paused && drawable size changed                       | If unsettled or layout, delta 0  | Yes   |
         | Settled && drawable size changed                      | Layout only, delta 0             | Yes   |
         | Unpaused && display scale changed && !first frame     | Yes (unsettles)                  | Yes   |
         */
        // Track visibility transitions so settled views can redraw once when they return onscreen.
        let becameOnscreen = wasOnscreen == false && isOnscreen
        defer { wasOnscreen = isOnscreen }

        // Track drawable-size changes so settled views can redraw once on resize.
        let drawableSizeChanged = lastDrawnDrawableSize != nil && lastDrawnDrawableSize != drawableSize

        // Track display scale changes so settled views advance for their scripts to respond.
        let displayScale = rive.fit.displayScale(from: scaleProvider)
        let displayScaleChanged = displayScale != lastSentDisplayScale
        if displayScaleChanged {
            // Ahead of the size below, so the layout it triggers uses the new scale.
            rive.artboard.setDisplayScale(Float(displayScale))
            lastSentDisplayScale = displayScale
            // The first frame advances anyway.
            if hasProcessedFirstDraw {
                markDirty()
            }
        }

        // Apply .layout fit's artboard size on first frame, on resize, and on a display scale change.
        var needsLayoutUpdate = false
        if case .layout = rive.fit, lastDrawnDrawableSize != drawableSize || displayScaleChanged {
            let fitBridge = rive.fit.bridged(from: scaleProvider)
            rive.artboard.setSize(drawableSize, scale: Float(fitBridge.scaleFactor))
            needsLayoutUpdate = isOnscreen && drawableSizeChanged
        }

        // Once paused and already drawn, we can stop producing render work —
        // unless the drawable size changed, in which case allow one redraw so
        // the static content re-fits the new bounds without advancing time.
        if isPaused, hasProcessedFirstDraw, drawableSizeChanged == false {
            RiveLog.trace(tag: .view, "[RiveUIView] Skipping frame: paused after first draw")
            return nil
        }

        let delta: TimeInterval
        if isPaused {
            // Paused bootstrap draws should render a frame, but not advance time.
            delta = 0
        } else {
            // Unpaused timing: first frame advances by 0, subsequent frames use timestamp delta.
            if let lastTimestamp {
                // The CACurrentMediaTime() fallback in DisplayLink can
                // slightly overshoot the first real vsync timestamp,
                // producing a small negative delta. Clamp to zero since
                // negative advances are not supported by the C++ runtime.
                delta = max(0, now - lastTimestamp)
            } else {
                delta = 0
            }
            lastTimestamp = now
        }

        #if !os(macOS) || RIVE_MAC_CATALYST
        semanticsController.commitDiffs()
        #endif

        resolvePendingEvents()
        // The queue delivers messages on its own, but only when the main queue
        // gets to it. Draining here runs any pending listeners before this
        // advance. Listeners hop to the main actor, so their effects land
        // after it.
        commandQueue.processMessages()

        let shouldAdvancePlayback = hasProcessedFirstDraw == false || isSettled == false
        if shouldAdvancePlayback || needsLayoutUpdate {
            // Setting the artboard size invalidates layout. A settled machine
            // must apply it before drawing, without moving animation time.
            let delta = shouldAdvancePlayback ? delta : 0
            isDirty = false
            RiveLog.trace(tag: .view, "[RiveUIView] Advancing state machine (dt=\(delta))")
            rive.stateMachine.advance(by: delta)
            focusController.didAdvance()

            #if !os(macOS) || RIVE_MAC_CATALYST
            let semanticsFitBridge = rive.fit.bridged(from: scaleProvider)
            semanticsController.drainDiffs(
                fit: semanticsFitBridge.fit,
                alignment: semanticsFitBridge.alignment,
                scaleFactor: Float(semanticsFitBridge.scaleFactor),
                viewBounds: drawableSize
            )
            #endif
        }

        if isSettled {
            // Settled views do not animate, but we still allow:
            // 1) one bootstrap draw,
            // 2) one redraw when transitioning back onscreen, and
            // 3) one redraw when the drawable size changes (resize, scale factor).
            if hasProcessedFirstDraw, becameOnscreen == false, drawableSizeChanged == false {
                RiveLog.trace(tag: .view, "[RiveUIView] Skipping frame: settled with no onscreen transition or resize")
                return nil
            }
        }

        // After the first draw, offscreen frames skip render output.
        if isOnscreen == false, hasProcessedFirstDraw {
            return nil
        }

        // Build renderer configuration only when this frame should be drawn.
        let fitBridge = rive.fit.bridged(from: scaleProvider)
        let configuration = RiveUIRendererConfiguration(
            artboardHandle: rive.artboard.artboardHandle,
            stateMachineHandle: rive.stateMachine.stateMachineHandle,
            fit: fitBridge.fit,
            alignment: fitBridge.alignment,
            size: drawableSize,
            pixelFormat: MTLRiveColorPixelFormat(),
            layoutScale: fitBridge.scaleFactor,
            color: rive.backgroundColor.argbValue
        )

        hasProcessedFirstDraw = true
        lastDrawnDrawableSize = drawableSize

        return configuration
    }

    // MARK: - Private

    private func markDirty() {
        isDirty = true
        hasPendingSettle = false
        guard isSettled else { return }
        isSettled = false
    }

    private func resolvePendingEvents() {
        guard hasPendingSettle else { return }
        if isDirty {
            isDirty = false
        } else {
            isSettled = true
        }
        hasPendingSettle = false
    }

    #if TESTING
    func resolveForTesting() {
        resolvePendingEvents()
    }
    #endif

    private func setupSubscriptions() {
        RiveLog.debug(tag: .view, "[RiveUIView] Setting up subscriptions")
        rive
            .fitDidChange
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] fit in
                guard let self else { return }
                let provider: ScaleProvider = delegate ?? FallbackScaleProvider()
                let displayScale = fit.displayScale(from: provider)
                if displayScale != lastSentDisplayScale {
                    rive.artboard.setDisplayScale(Float(displayScale))
                    lastSentDisplayScale = displayScale
                }
                if case .layout = fit {
                    RiveLog.debug(tag: .view, "[RiveUIView] Applying layout fit to artboard size")
                    let drawableSize = delegate?.drawableSize ?? .zero
                    let scale = fit.bridged(from: provider).scaleFactor
                    rive.artboard.setSize(drawableSize, scale: Float(scale))
                } else {
                    RiveLog.debug(tag: .view, "[RiveUIView] Resetting artboard size for non-layout fit")
                    rive.artboard.resetSize()
                }
                RiveLog.trace(tag: .view, "[RiveUIView] Settled state changed: false (fit)")
                markDirty()
            }
            .store(in: &cancellables)

        rive
            .backgroundColorDidChange
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                RiveLog.trace(tag: .view, "[RiveUIView] Settled state changed: false (backgroundColor)")
                self.markDirty()
            }
            .store(in: &cancellables)

        rive
            .stateMachine
            .bindingsDidChange
            .sink { [weak self] in
                guard let self else { return }
                updateDirtyStreamTasks()
                markDirty()
            }
            .store(in: &cancellables)

        rive.file.worker.globalAssetsDidChange
            .sink { [weak self] in
                self?.markDirty()
            }
            .store(in: &cancellables)

        FontFallbackBridge.fontsDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.markDirty()
            }
            .store(in: &cancellables)

        // Settled and dirty events are observed directly via @MainActor Tasks
        // rather than bridging through Combine (PassthroughSubject → merge →
        // removeDuplicates → receive(on:) → sink). This eliminates two async
        // hops per event and preserves FIFO ordering on the actor executor.
        //
        // Streams are captured as locals before the Task so that `guard let self`
        // only lives inside each loop iteration — never across the `for await`
        // suspension — avoiding a retain cycle between the Task and the controller.
        settledStreamTask?.cancel()
        let settledStream = rive.stateMachine.settledStream()
        settledStreamTask = Task { @MainActor [weak self] in
            for await _ in settledStream {
                guard let self else { break }
                if Task.isCancelled { break }
                hasPendingSettle = true
                #if TESTING
                onHasPendingSettleForTesting?()
                #endif
            }
        }

        updateDirtyStreamTasks()
    }

    private func updateDirtyStreamTasks() {
        var viewModelInstances: [ViewModelInstance.ViewModelInstanceHandle: ViewModelInstance] = [:]
        if let mainBinding = rive.stateMachine.mainBinding {
            viewModelInstances[mainBinding.viewModelInstanceHandle] = mainBinding
        }
        for globalBinding in rive.stateMachine.globalBindings.values {
            viewModelInstances[globalBinding.viewModelInstanceHandle] = globalBinding
        }

        let observedHandles = Set(dirtyStreamTasks.keys)
        let currentHandles = Set(viewModelInstances.keys)

        for handle in observedHandles.subtracting(currentHandles) {
            dirtyStreamTasks.removeValue(forKey: handle)?.cancel()
            #if TESTING
            onDirtyObservationCancelledForTesting?(handle)
            #endif
        }

        for (handle, viewModelInstance) in viewModelInstances where observedHandles.contains(handle) == false {
            let dirtyStream = viewModelInstance._dirtyStream()
            dirtyStreamTasks[handle] = Task { @MainActor [weak self] in
                for await _ in dirtyStream {
                    guard let self else { break }
                    if Task.isCancelled { break }
                    markDirty()
                }
            }
            #if TESTING
            onDirtyObservationStartedForTesting?(handle)
            #endif
        }
    }
}

/// Used when a `[weak self]` scale provider has gone away by the time the
/// controller needs to resolve a scale factor. Resolves to 1x, matching the
/// pre-concurrency default.
fileprivate struct FallbackScaleProvider: ScaleProvider {
    var nativeScale: CGFloat? { nil }
    var displayScale: CGFloat { 1 }
}

// MARK: - RiveController + SemanticsControllerDelegate

#if !os(macOS) || RIVE_MAC_CATALYST
extension RiveController: SemanticsControllerDelegate {
    func semanticsControllerDidRequestWake(_ controller: SemanticsController) {
        markDirty()
    }

    func semanticsControllerDidEnableSemantics(_ controller: SemanticsController) {
        guard let delegate else { return }
        let fitBridge = rive.fit.bridged(from: delegate)
        controller.drainDiffs(
            fit: fitBridge.fit,
            alignment: fitBridge.alignment,
            scaleFactor: Float(fitBridge.scaleFactor),
            viewBounds: delegate.drawableSize
        )
    }

    func semanticsController(_ controller: SemanticsController, didUpdateModalState isModal: Bool) -> Bool {
        delegate?.controller(self, didUpdateModalState: isModal) ?? false
    }

    func accessibilityContainerForSemanticsController(_ controller: SemanticsController) -> AnyObject {
        delegate?.accessibilityContainer ?? NSObject()
    }

    func displayScaleForSemanticsController(_ controller: SemanticsController) -> CGFloat {
        delegate?.displayScale ?? 1.0
    }
}
#endif

// MARK: - RiveController + FocusControllerDelegate

extension RiveController: FocusControllerDelegate {
    func focusControllerDidChangeFocusability(_ controller: FocusController) {
        delegate?.controllerDidChangeFocusability(self)
    }

    func focusControllerDidRequestWake(_ controller: FocusController) {
        markDirty()
    }
}

extension RiveController: KeyboardControllerDelegate {
    func keyboardControllerDidRequestWake(_ controller: KeyboardController) {
        focusController.prepareForKeyboardInput()
        markDirty()
    }
}
