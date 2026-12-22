//
//  RiveUIView.swift
//  RiveRuntime
//
//  Created by David Skuza on 9/17/25.
//  Copyright © 2025 Rive. All rights reserved.
//

import Foundation
import MetalKit
import SwiftUI

#if canImport(UIKit) || RIVE_MAC_CATALYST
import UIKit
public typealias NativeView = UIView
public typealias NativeViewRepresentable = UIViewRepresentable
#else
import AppKit
public typealias NativeView = NSView
public typealias NativeViewRepresentable = NSViewRepresentable
#endif

public protocol RiveUIViewDelegate: AnyObject {
    /// Called on the main actor when the view encounters an error.
    @MainActor
    func view(_ view: RiveUIView, didReceiveError: RiveUIViewError)
}

/// A UIView / NSView subclass that renders Rive animations using Metal.
///
/// RiveUIView provides a native view that can display Rive animations with automatic rendering,
/// state machine advancement, and touch / pointer input handling. It uses Metal for high-performance
/// rendering.
public class RiveUIView: NativeView, MTKViewDelegate, ScaleProvider, DisplayLink, RiveControllerDelegate {
    public enum Constants {
        public enum Defaults {
            public static let isPaused = false
            public static let frameRate: FrameRate = .default
            #if !os(macOS) || RIVE_MAC_CATALYST
            public static let semantics: Semantics = .off
            #endif
        }
    }

    public var rive: Rive? {
        didSet {
            // Treat identity changes as updates
            guard rive !== oldValue else {
                return
            }

            if oldValue != nil { keyboardFocusDelegate?.viewDidCancelKeyboardFocusRequest(self) }

            #if os(macOS) && !RIVE_MAC_CATALYST
            releasePointerLock(of: oldValue)
            oldValue?.stateMachine.observePointerLock(nil)
            rive?.stateMachine.observePointerLock { [weak self] in self?.pointerLockWanted($0) }
            #endif

            setupRive()
        }
    }

    class MetalView: MTKView {
        /// Uses this view's layer capacity to coordinate drawable acquisition and retirement.
        private(set) lazy var drawableCoordinator: DrawableCoordinator? = {
            guard let metalLayer = layer as? CAMetalLayer else {
                RiveLog.error(tag: .view, "[RiveUIView] Cannot coordinate drawables: expected a Metal layer")
                return nil
            }
            return DrawableCoordinator(layer: metalLayer)
        }()

        #if !os(macOS) || RIVE_MAC_CATALYST
        override func willMove(toWindow newWindow: UIWindow?) {
            #if !os(visionOS)
            if autoResizeDrawable, let screen = newWindow?.screen {
                // Avoid MetalKit's transform-dependent contentScaleFactor setter.
                layer.contentsScale = screen.nativeScale
                // Layer scale changes alone do not invalidate the drawable size.
                setNeedsLayout()
            }
            #endif
            super.willMove(toWindow: newWindow)
        }
        #else
        override func convertToBacking(_ size: NSSize) -> NSSize {
            guard autoResizeDrawable else { return super.convertToBacking(size) }
            // MetalKit uses this conversion for automatic drawable sizing. The
            // backing texture uses layer coordinates, before ancestor transforms.
            let scale = layer?.contentsScale ?? window?.backingScaleFactor ?? 1
            let localSize = convertToLayer(size)
            return NSSize(width: localSize.width * scale, height: localSize.height * scale)
        }

        override func convertFromBacking(_ size: NSSize) -> NSSize {
            guard autoResizeDrawable else { return super.convertFromBacking(size) }
            let scale = layer?.contentsScale ?? window?.backingScaleFactor ?? 1
            return convertFromLayer(NSSize(width: size.width / scale, height: size.height / scale))
        }
        #endif
    }

    #if !os(macOS) || RIVE_MAC_CATALYST
    typealias PlatformMetalView = UIKitMetalView
    #else
    typealias PlatformMetalView = AppKitMetalView
    #endif
    private var mtkView: PlatformMetalView?
    #if os(macOS) && !RIVE_MAC_CATALYST
    private var contentsScaleObservation: NSKeyValueObservation?
    private let pointerLock = PointerLock()
    #endif
    private var renderer: (any RiveUIRendererProtocol)?
    private var pendingConfiguration: RiveUIRendererConfiguration?

    private var controller: RiveController? {
        didSet {
            oldValue?.invalidate()
            mtkView?.controller = controller
        }
    }
    private var setupTask: Task<Void, Never>?

    /// The SwiftUI coordinator awaiting initial keyboard-focus readiness.
    weak var keyboardFocusDelegate: (any RiveUIViewKeyboardFocusDelegate)?

    #if !os(macOS) || RIVE_MAC_CATALYST
    private var focusSystem: UIKitFocusSystem?
    #endif

    // MARK: ScaleProvider
    var nativeScale: CGFloat? {
#if canImport(UIKit) || RIVE_MAC_CATALYST
    #if os(visionOS)
        return nil
    #else
        return window?.windowScene?.screen.nativeScale
    #endif
#else
        return nil
#endif
    }

    var displayScale: CGFloat {
#if canImport(UIKit) || RIVE_MAC_CATALYST
        return traitCollection.displayScale
#else
        return window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
#endif
    }

    // MARK: RiveControllerDelegate

    var drawableSize: CGSize {
        mtkView?.drawableSize ?? .zero
    }

    func controllerDidChangeFocusability(_ controller: RiveController) {
        guard self.controller === controller else { return }
        keyboardFocusDelegate?.viewKeyboardFocusReadinessDidChange(self)
    }

    #if !os(macOS) || RIVE_MAC_CATALYST
    var accessibilityContainer: AnyObject { self }

    func controller(_ controller: RiveController, didUpdateModalState isModal: Bool) -> Bool {
        let transitioned = accessibilityViewIsModal != isModal
        accessibilityViewIsModal = isModal
        return transitioned
    }
    #endif

    // MARK: DisplayLink

    private var displayLink: DisplayLink? {
        didSet {
            // This cannot be called in deinit (here or in a concrete implementation), as a DisplayLink is main-actor-isolated, 
            // and deinit is nonisolated.
            oldValue?.invalidate()
        }
    }

    // Backing store for `isPaused`. Propagates changes to the controller and
    // display link so all rendering subsystems stay in sync.
    //
    // This is the source of truth for pause state. Async setup tasks must
    // never overwrite it from a captured init parameter — they should read
    // `self.isPaused` instead, so post-init mutations by the caller are
    // respected.
    private var _isPaused: Bool = true {
        didSet {
            let newValue = _isPaused
            if newValue, newValue != oldValue {
                keyboardFocusDelegate?.viewDidCancelKeyboardFocusRequest(self)
            }
            #if os(macOS) && !RIVE_MAC_CATALYST
            if newValue {
                releasePointerLock(of: rive)
            }
            #endif
            controller?.isPaused = newValue
            #if !os(macOS) || RIVE_MAC_CATALYST
            displayLink?.isPaused = newValue
            #else
            if #unavailable(macOS 14) {
                mtkView?.enableSetNeedsDisplay = newValue
                mtkView?.isPaused = newValue
            } else {
                displayLink?.isPaused = newValue
            }
            #endif
        }
    }

    // Public accessor for `_isPaused`. Tracks pause state independently of
    // `self` acting as its own DisplayLink (macOS < 14) so that newly created
    // display links inherit the correct starting state.
    // Satisfies the DisplayLink protocol.
    public var isPaused: Bool {
        get {
            return _isPaused
        } set {
            _isPaused = newValue
        }
    }

    // Used when self.displayLink == self (i.e macOS < 14)
    var timestamp: TimeInterval {
        CACurrentMediaTime()
    }

    /// Initial `MTKView.preferredFramesPerSecond` captured during setup.
    ///
    /// Used to restore deterministic behavior when `frameRate` returns to `.default`.
    private var defaultFramesPerSecond: Int?

    // MARK: Helpers

    // MARK: Public

    // This is for implementing DisplayLink as well as the public view property
    public var frameRate: FrameRate = Constants.Defaults.frameRate {
        didSet {
            guard frameRate != oldValue else { return }
            // Calling displayLink?.frameRate here would cause an infinite loop,
            // so if we are the display link, we want to directly modify mtkView
            // This will typically be encountered when macOS < 14
            if displayLink === self {
                // This fallback implementation only controls `MTKView` scalar FPS.
                // `DefaultDisplayLink` owns full range support where available.
                // However, we only want to modify MTKView when the display link is self
                // (i.e macOS < 14)
                switch frameRate {
                case .default:
                    // Restore the initial MTKView FPS captured in `setup()`.
                    guard let fps = defaultFramesPerSecond else {
                        return
                    }
                    mtkView?.preferredFramesPerSecond = fps
                case .fps(let fps):
                    mtkView?.preferredFramesPerSecond = fps
                case .range(_, let maximum, _):
                    // `MTKView` has no range API here, so collapse range to scalar FPS.
                    mtkView?.preferredFramesPerSecond = Int(maximum)
                }
            } else {
                // Otherwise, forward the frame rate to the display link (i.e DefaultDisplayLink)
                displayLink?.frameRate = frameRate
            }
        }
    }

    public weak var delegate: RiveUIViewDelegate?

    private var _isOpaque: Bool = false

    public override var isOpaque: Bool {
        get { _isOpaque }
        set {
            _isOpaque = newValue
            #if canImport(UIKit) || RIVE_MAC_CATALYST
            mtkView?.isOpaque = newValue
            #else
            mtkView?.layer?.isOpaque = newValue
            #endif
        }
    }

    #if os(iOS) || os(visionOS) || RIVE_MAC_CATALYST
    public override var isMultipleTouchEnabled: Bool {
        didSet {
            mtkView?.isMultipleTouchEnabled = isMultipleTouchEnabled
        }
    }
    #endif

    #if !os(macOS) || RIVE_MAC_CATALYST
    private var _semantics: Semantics = Constants.Defaults.semantics {
        didSet {
            controller?.semantics = _semantics
        }
    }

    /// The VoiceOver accessibility semantics mode for this Rive view.
    public var semantics: Semantics {
        get { _semantics }
        set { _semantics = newValue }
    }

    public override var accessibilityElements: [Any]? {
        get { controller?.semanticsController.accessibilityElements ?? [] }
        set { }
    }
    #endif

    // MARK: -

    /// Creates a new RiveUIView that asynchronously loads a Rive configuration.
    ///
    /// This initializer creates a view and then asynchronously loads the Rive configuration
    /// from the provided closure. The view will start rendering once the configuration is loaded.
    ///
    /// - Parameter rive: An async closure that returns a `Rive` configuration
    @MainActor
    public convenience init(rive: @MainActor @escaping () async throws -> Rive, delegate: RiveUIViewDelegate? = nil, isPaused: Bool = Constants.Defaults.isPaused) {
        self.init(rive: nil, delegate: delegate, isPaused: isPaused)
        RiveLog.debug(tag: .view, "[RiveUIView] Initializing with async Rive loader")

        Task { @MainActor [weak self] in
            guard let self else { return }
            await setupTask?.value
            do {
                self.rive = try await rive()
                RiveLog.debug(tag: .view, "[RiveUIView] Loaded Rive configuration from async loader")
            } catch {
                keyboardFocusDelegate?.viewDidCancelKeyboardFocusRequest(self)
                RiveLog.error(tag: .view, error: error, "[RiveUIView] Failed to load Rive configuration")
                delegate?.view(self, didReceiveError: .failedToLoad(error))
            }
        }
    }

    /// Creates a new RiveUIView with an optional Rive configuration.
    ///
    /// If a configuration is provided, the view will immediately start rendering.
    /// If `nil` is provided, the view will be created but won't render until a configuration is set.
    ///
    /// - Parameter rive: An optional `Rive` configuration to display
    @MainActor
    public init(rive: Rive?, delegate: RiveUIViewDelegate? = nil, isPaused: Bool = Constants.Defaults.isPaused) {
        RiveLog.debug(tag: .view, "[RiveUIView] Initializing view")
        #if !os(macOS) || RIVE_MAC_CATALYST
        defer { Notifications.observe() }
        #endif

        self.rive = rive
        self.delegate = delegate
        super.init(frame: .zero)

        #if os(iOS) || RIVE_MAC_CATALYST
        // Give the Rive focus environment its own group so UIKit places its
        // focusable rendering descendant according to this view's position
        // among sibling content.
        focusGroupIdentifier = "app.rive.focus.\(ObjectIdentifier(self))"
        #endif

        #if os(iOS) || os(visionOS) || RIVE_MAC_CATALYST
        self.isMultipleTouchEnabled = true
        #endif

        self.isPaused = isPaused

        setupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await setupView()
            setupRive()
        }
    }

    /// Initializer for Interface Builder (not supported).
    ///
    /// This initializer is not implemented and will always fatal error.
    public required init?(coder: NSCoder) {
        fatalError("init?(coder:) is not yet implemented")
    }

    #if !os(macOS) || RIVE_MAC_CATALYST
    deinit {
        Notifications.unobserve()
    }
    #endif

    #if !os(macOS) || RIVE_MAC_CATALYST
    public override func willMove(toWindow newWindow: UIWindow?) {
        if window != nil, window !== newWindow {
            keyboardFocusDelegate?.viewDidCancelKeyboardFocusRequest(self)
        }
        super.willMove(toWindow: newWindow)
    }

    public override func didMoveToWindow() {
        // This is also called when the view is removed (before deinit), which will
        // implicitly invalidate the display link. 
        updateDisplayLink()
        keyboardFocusDelegate?.viewKeyboardFocusReadinessDidChange(self)
    }
    #else
    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window != nil, window !== newWindow {
            keyboardFocusDelegate?.viewDidCancelKeyboardFocusRequest(self)
            releasePointerLock(of: rive)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToWindow() {
        // This is also called when the view is removed (before deinit), which will
        // implicitly invalidate the display link.
        updateDisplayLink()
        keyboardFocusDelegate?.viewKeyboardFocusReadinessDidChange(self)
    }
    #endif

    /// Makes the view the keyboard responder, so authored keyboard input works
    /// without the user first tabbing into the view.
    ///
    /// Focuses the graphic's first authored focus node, unless a node is already
    /// focused. This does not enable text input or present a software
    /// keyboard. In SwiftUI, use `keyboardFocused(_:onResult:)` to make a request
    /// once the content is ready.
    ///
    /// - Returns: Whether the view became, or already was, the keyboard responder.
    ///   Returns `false` if the view isn't loaded, playing, in the key window, or
    ///   ready with authored focus nodes. A `true` result doesn't indicate whether
    ///   a focus node was entered or will handle a given key.
    @discardableResult
    public func becomeKeyboardResponder() -> Bool {
        guard !isPaused, let mtkView, let focusSystem = mtkView.focusSystem else { return false }
        return focusSystem.requestKeyboardFocus(in: mtkView)
    }

    /// Relinquishes the view's keyboard-responder ownership without affecting
    /// other views.
    ///
    /// - Returns: Whether the view is no longer the keyboard responder, including
    ///   when it wasn't the keyboard responder before the call.
    @discardableResult
    public func resignKeyboardResponder() -> Bool {
        guard let mtkView else { return true }
        #if !os(macOS) || RIVE_MAC_CATALYST
        if mtkView.isFirstResponder { mtkView.resignFirstResponder() }
        return !mtkView.isFirstResponder
        #else
        if let window = mtkView.window, window.firstResponder === mtkView {
            window.makeFirstResponder(nil)
        }
        return mtkView.window?.firstResponder !== mtkView
        #endif
    }

    /// Whether a pending SwiftUI request can make its single native attempt.
    var canRequestKeyboardFocus: Bool {
        !isPaused && window?.isKeyWindow == true && mtkView?.focusSystem?.isFocusable == true
    }

    #if !os(macOS) || RIVE_MAC_CATALYST
    public override var canBecomeFocused: Bool {
        false
    }

    public override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        guard super.shouldUpdateFocus(in: context) else { return false }
        return focusSystem?.shouldUpdateFocus(in: context) ?? true
    }

    public override func didUpdateFocus(
        in context: UIFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        super.didUpdateFocus(in: context, with: coordinator)
        focusSystem?.didUpdateFocus(in: context)
    }
    #endif
    
    @MainActor
    private func setupView() async {
        guard mtkView == nil else { return }
        guard let device = await MetalDevice.shared.defaultDevice()?.value else {
            RiveLog.error(tag: .view, "[RiveUIView] Failed to set up MTKView: missing Metal device")
            return
        }
        let mtkView = PlatformMetalView(frame: bounds, device: device)
        mtkView.delegate = self
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        #if os(iOS) || os(visionOS) || RIVE_MAC_CATALYST
        mtkView.isMultipleTouchEnabled = isMultipleTouchEnabled
        #endif
        self.mtkView = mtkView
        #if os(macOS) && !RIVE_MAC_CATALYST
        contentsScaleObservation = mtkView.observe(\.layer?.contentsScale, options: [.old, .new]) { view, change in
            MainActor.assumeIsolated {
                guard view.autoResizeDrawable, change.oldValue != change.newValue else { return }
                // Layer scale changes do not invalidate MetalKit's drawable size.
                // Reapply the point size to refresh its automatic pixel sizing.
                view.setFrameSize(view.frame.size)
                if view.enableSetNeedsDisplay {
                    view.needsDisplay = true
                } else if view.isPaused {
                    // The macOS 13 display-link fallback needs an explicit frame while paused.
                    view.draw()
                }
            }
        }
        #endif
        addSubview(mtkView)

        mtkView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mtkView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: trailingAnchor),
            mtkView.topAnchor.constraint(equalTo: topAnchor),
            mtkView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

#if canImport(UIKit) || RIVE_MAC_CATALYST
        backgroundColor = .clear
        mtkView.backgroundColor = .clear
        mtkView.isOpaque = isOpaque
#else
        layer?.backgroundColor = NSColor.clear.cgColor
        mtkView.layer?.backgroundColor = NSColor.clear.cgColor
        mtkView.layer?.isOpaque = isOpaque
#endif

        // Capture defaults once so `.default` does not rely on undocumented resets.
        defaultFramesPerSecond = mtkView.preferredFramesPerSecond
    }

    private func setupRive() {
        pendingConfiguration = nil
        if let rive {
            RiveLog.debug(tag: .view, "[RiveUIView] Setting up Rive renderer and controller")
            renderer = rive.makeRenderer()

            #if !os(macOS) || RIVE_MAC_CATALYST
            let focusSystem = UIKitFocusSystem(
                dependencies: .init(focusEnvironment: self)
            )
            self.focusSystem = focusSystem
            #else
            let focusSystem = AppKitFocusSystem()
            #endif
            mtkView?.focusSystem = focusSystem
            controller = RiveController(
                rive: rive,
                delegate: self,
                focusSystem: focusSystem,
                hasNativeFocus: mtkView?.hasNativeFocus ?? false
            )
            controller?.isPaused = isPaused
            #if !os(macOS) || RIVE_MAC_CATALYST
            controller?.semantics = semantics
            #endif

            mtkView?.draw()
        } else {
            RiveLog.debug(tag: .view, "[RiveUIView] Clearing Rive renderer and controller")
            renderer = nil
            controller = nil
            #if !os(macOS) || RIVE_MAC_CATALYST
            mtkView?.focusSystem = nil
            focusSystem = nil
            #endif
        }

        updateDisplayLink()
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // Drawable size changes (window resize, backing scale factor change) do
        // not otherwise trigger a draw when the MTKView is paused + uses
        // enableSetNeedsDisplay. Request a single redraw; the controller will
        // detect the new drawableSize and emit a fresh configuration even if
        // the state machine has settled.
        #if !os(macOS) || RIVE_MAC_CATALYST
        view.setNeedsDisplay()
        #else
        view.needsDisplay = true
        #endif
    }

    /// Renders the Rive animation to the Metal view.
    ///
    /// This method is called by MetalKit to render each frame. It advances the state machine
    /// based on elapsed time and renders the artboard using the current fit and alignment settings.
    ///
    /// - Parameter view: The Metal view to render into
    public func draw(in view: MTKView) {
        guard let controller else {
            return
        }
        guard let mtkView, view === mtkView else {
            RiveLog.error(tag: .view, "[RiveUIView] Draw failed: unexpected Metal view")
            return
        }
        let view = mtkView

        // Setup can request a draw before layout sizes the Metal view. Wait for
        // a valid drawable size without consuming the controller's first draw.
        guard view.drawableSize.width > 0, view.drawableSize.height > 0 else {
            RiveLog.trace(tag: .view, "[RiveUIView] Skipping draw: drawable size is empty")
            return
        }

        let now = displayLink?.timestamp ?? CACurrentMediaTime()
        #if TESTING
        let isOnscreenValue = isOnscreenForTesting ?? isOnscreen()
        #else
        let isOnscreenValue = isOnscreen()
        #endif
        // Prefer fresh work; only reuse a pending configuration while onscreen.
        let configuration = controller.advance(
            now: now,
            isOnscreen: isOnscreenValue,
            drawableSize: view.drawableSize,
            scaleProvider: self
        ) ?? (isOnscreenValue ? pendingConfiguration : nil)

        guard let configuration else {
            return
        }

        // Bind main-actor-side MetalKit and drawable temporaries to this
        // submission. The asynchronous command-server callback has its own
        // autorelease pool in `_RiveUIRendererCore`.
        autoreleasepool {
            guard let device = view.device else {
                RiveLog.error(tag: .view, "[RiveUIView] Draw failed: missing device")
                delegate?.view(self, didReceiveError: .noDevice)
                return
            }

            guard let renderer else {
                RiveLog.error(tag: .view, "[RiveUIView] Draw failed: missing renderer")
                delegate?.view(self, didReceiveError: .noRenderer)
                return
            }

            guard let frame = view.drawableCoordinator?.beginFrame({
                guard let drawable = view.currentDrawable else {
                    RiveLog.error(tag: .view, "[RiveUIView] Draw failed: missing drawable")
                    delegate?.view(self, didReceiveError: .noDrawable)
                    return nil
                }
                return drawable
            }) else {
                // Error handling may have replaced the graphic during acquisition.
                if self.controller === controller {
                    requestRedraw(configuration)
                }
                return
            }
            guard let currentDrawable = frame.drawable else {
                RiveLog.error(tag: .view, "[RiveUIView] Draw failed: acquired frame has no drawable")
                delegate?.view(self, didReceiveError: .noDrawable)
                return
            }

            // This submission replaces any pending redraw.
            pendingConfiguration = nil
            renderer.draw(
                configuration,
                to: currentDrawable.texture,
                from: device,
                onDraw: { commandBuffer in
                    frame.present(on: commandBuffer)
                },
                onSkipped: nil,
                onError: { [weak self] error in
                    self?.notifyDelegateOfRendererError(error)
                }
            )

        }
    }

    private nonisolated func notifyDelegateOfRendererError(_ error: Error) {
        RiveLog.error(tag: .view, error: error, "[RiveUIView] Error rendering")
        let description = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self else { return }
            delegate?.view(self, didReceiveError: .renderer(description))
        }
    }

    #if TESTING
    var isOnscreenForTesting: Bool?

    func configureDrawingForTesting(
        controller: RiveController,
        metalView: PlatformMetalView,
        renderer: any RiveUIRendererProtocol
    ) async {
        await configureMetalViewForTesting(metalView)
        self.controller = controller
        self.renderer = renderer
        controller.isPaused = isPaused
    }

    func configureMetalViewForTesting(_ metalView: PlatformMetalView) async {
        // Let normal setup finish before installing the controlled rendering view.
        await setupTask?.value
        mtkView?.removeFromSuperview()
        mtkView = metalView
    }

    nonisolated func notifyDelegateOfRendererErrorForTesting(_ error: Error) {
        notifyDelegateOfRendererError(error)
    }
    #endif

    // MARK: - DisplayLink
    func invalidate() {
        mtkView?.isPaused = true
    }

    // MARK: - Input
#if canImport(UIKit) || RIVE_MAC_CATALYST
    /// Handles touch events when touches begin.
    ///
    /// This method converts touch events into pointer down events for the state machine.
    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        handlePointerEvent(from: touches, with: { .pointerDown($0) })
    }

    /// Handles touch events when touches end.
    ///
    /// This method converts touch events into pointer up events for the state machine.
    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        handlePointerEvent(from: touches, with: { .pointerUp($0) })
    }

    /// Handles touch events when touches move.
    ///
    /// This method converts touch events into pointer move events for the state machine.
    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        handlePointerEvent(from: touches, with: { .pointerMove($0) })
    }

    /// Handles touch events when touches are cancelled.
    ///
    /// This method converts touch events into pointer exit events for the state machine.
    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        handlePointerEvent(from: touches, with: { .pointerExit($0) })
    }

    private func handlePointerEvent(
        from touches: Set<UITouch>,
        with inputType: (PointerEvent) -> Input
    ) {
        guard let rive,
              let controller,
              let mtkView
        else { return }

        let drawableSize = mtkView.drawableSize
        let scale = CGFloat(mtkView.contentScaleFactor)

        for touch in touches {
            let fitBridge = rive.fit.bridged(from: self)
            let location = touch.location(in: self)

            let event = PointerEvent(
                id: AnyHashable(touch),
                position: CGPoint(x: location.x * scale, y: location.y * scale),
                bounds: drawableSize,
                fit: fitBridge.fit,
                alignment: fitBridge.alignment,
                scaleFactor: Float(fitBridge.scaleFactor)
            )
            controller.handleInput(inputType(event))
        }
    }
#else
    public override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        handlePointerEvent(from: event, with: { .pointerDown($0) })
    }

    public override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        handlePointerEvent(from: event, with: { .pointerUp($0) })
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        handlePointerEvent(from: event, with: { .pointerMove($0) })
    }

    public override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        handlePointerEvent(from: event, with: { .pointerMove($0) })
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        handlePointerEvent(from: event, with: { .pointerExit($0) })
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()

        // AppKit only delivers mouseMoved / mouseEntered / mouseExited events
        // to views that own a tracking area configured for them. `.inVisibleRect`
        // keeps the tracked rect in sync with the view's bounds automatically,
        // so we only need to install the tracking area once.
        let alreadyInstalled = trackingAreas.contains { area in
            area.owner as? RiveUIView === self
                && area.options.contains(.inVisibleRect)
        }
        guard !alreadyInstalled else { return }

        let area = NSTrackingArea(
            rect: .zero, // ignored when .inVisibleRect is set
            options: [.inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    private func handlePointerEvent(
        from event: NSEvent,
        button: Int? = nil,
        with inputType: (PointerEvent) -> Input
    ) {
        guard let rive,
              let controller,
              let mtkView
        else { return }

        let fitBridge = rive.fit.bridged(from: self)
        let drawableSize = mtkView.drawableSize
        let scale = mtkView.layer?.contentsScale ?? 1

        // AppKit's default NSView coordinate system is bottom-left origin,
        // but the state machine / renderer expect top-left (matching UIKit),
        // so flip Y to match the `RiveView` behavior.
        let location = convert(event.locationInWindow, from: nil)
        let position = CGPoint(
            x: location.x * scale,
            y: (bounds.height - location.y) * scale
        )

        let event = PointerEvent(
            id: AnyHashable(button ?? event.buttonNumber),
            position: position,
            bounds: drawableSize,
            fit: fitBridge.fit,
            alignment: fitBridge.alignment,
            scaleFactor: Float(fitBridge.scaleFactor)
        )
        controller.handleInput(inputType(event))
    }

    // MARK: Pointer lock

    /// Hides and frees the cursor when the state machine's drag or script asks, and gives it back when they let go.
    private func pointerLockWanted(_ wanted: Bool) {
        guard wanted, let stateMachine = rive?.stateMachine else {
            pointerLock.unlock()
            return
        }
        guard !pointerLock.isLocked else { return }
        let locked = !isPaused && pointerLock.lock(
            for: self,
            moved: { [weak self] in self?.movePointerLocked($0) },
            lost: { [weak self] in self?.rive?.stateMachine.pointerLockChanged(false) }
        )
        stateMachine.pointerLockChanged(locked)
    }

    /// Frees the cursor and tells the state machine it lost the pointer.
    private func releasePointerLock(of rive: Rive?) {
        guard pointerLock.isLocked else { return }
        pointerLock.unlock()
        rive?.stateMachine.pointerLockChanged(false)
    }

    private func movePointerLocked(_ event: NSEvent) {
        let scale = mtkView?.layer?.contentsScale ?? 1
        let movement = CGPoint(x: event.deltaX * scale, y: event.deltaY * scale)
        // The lock is the left button's pointer, though another button drags.
        handlePointerEvent(from: event, button: 0, with: { .pointerMoveRelative($0, by: movement) })
    }
#endif

    // MARK: - Private

    private func requestRedraw(_ configuration: RiveUIRendererConfiguration) {
        pendingConfiguration = configuration
        // Invalidate after MetalKit finishes the current draw. A successful
        // intervening submission clears pending work and makes this a no-op.
        DispatchQueue.main.async { [weak self] in
            if let _ = self?.pendingConfiguration {
                self?.tick()
            }
        }
    }

    private func updateDisplayLink() {
        guard window != nil else {
            RiveLog.debug(tag: .view, "[RiveUIView] Clearing display link; view is off-window")
            displayLink = nil
            return
        }

        // Prefer a real CADisplayLink-backed implementation when available.
        // On older macOS, fall back to this view as the display-link adapter.
        let displayLink: DisplayLink
        // All versions of !macOS or Catalyst have a CADisplayLink-backed display link.
        #if !os(macOS) || RIVE_MAC_CATALYST
        RiveLog.debug(tag: .view, "[RiveUIView] Configuring CADisplayLink-backed display link")
        displayLink = DefaultDisplayLink(host: self) { [weak self] in
            self?.tick()
        }
        #else
        // On macOS 14+, use the DefaultDisplayLink implementation (as CADisplayLink is available).
        if #available(macOS 14, *) {
            RiveLog.debug(tag: .view, "[RiveUIView] Configuring CADisplayLink-backed display link")
            displayLink = DefaultDisplayLink(host: self) { [weak self] in
                self?.tick()
            }
        } else {
            RiveLog.debug(tag: .view, "[RiveUIView] Configuring MTKView-backed display link fallback")
            // On macOS 13 or older, fall back to mtkView as the display-link adapter.
            displayLink = self
            // The pause setter selects timed updates while playing and native
            // invalidation while paused, including pending redraws.
        }
        #endif

        // Re-apply current configuration whenever the display-link instance changes.
        self.displayLink = displayLink
        displayLink.frameRate = frameRate
        displayLink.isPaused = isPaused
        if pendingConfiguration != nil {
            tick()
        }
    }

    private func tick() {
        #if !os(macOS) || RIVE_MAC_CATALYST
        mtkView?.setNeedsDisplay()
        #else
        mtkView?.needsDisplay = true
        #endif
    }

}

/// Remembers the Rive recipient and native ownership until a held press ends.
/// The weak reference does not keep replaced content alive.
private struct KeyPress {
    weak var controller: RiveController?
    let wasForwarded: Bool
}

#if !os(macOS) || RIVE_MAC_CATALYST
/// The native focus item representing a Rive view in UIKit's focus tree.
///
/// Also receives keys as a first responder, including through standard SwiftUI
/// focus, before native focus is active. ``UIKitFocusSystem`` manages ownership;
/// ``RiveController`` coordinates authored key handling and navigation fallback.
@MainActor
class UIKitMetalView: RiveUIView.MetalView {
    weak var focusSystem: UIKitFocusSystem?
    weak var controller: RiveController? {
        didSet {
            guard controller !== oldValue else { return }
            resetKeyPresses()
        }
    }

    /// Whether UIKit currently focuses this rendering view, independently of
    /// the controller attached to it.
    var hasNativeFocus: Bool { isFocused }

    private var keyPresses: [UIKeyboardHIDUsage: WeakReference<UIPress>] = [:]

    /// Keeps consumed presses out of UIKit after a Rive reset, without retaining
    /// presses whose release never arrives.
    private let handledPresses = NSHashTable<UIPress>(options: [.weakMemory, .objectPointerPersonality])

    /// Discards Rive's active presses without changing each press's native routing.
    private func resetKeyPresses() {
        keyPresses.removeAll()
        #if os(tvOS)
        selectPresses.removeAllObjects()
        #endif
    }

    /// Whether Rive has made its rendering view eligible for native focus.
    override var canBecomeFocused: Bool {
        focusSystem?.isFocusable ?? false
    }

    /// Allows UIKit to route keyboard events to the focused rendering view.
    override var canBecomeFirstResponder: Bool { canBecomeFocused }

    /// Reports confirmed native acquisition so standard SwiftUI focus can supply
    /// keyboard input without activating UIKit's navigation focus. Like a direct
    /// responder change on other platforms, this selects no authored node.
    override func becomeFirstResponder() -> Bool {
        let focusSystem = focusSystem
        let wasFirstResponder = isFirstResponder
        guard super.becomeFirstResponder() else { return false }
        focusSystem?.didBecomeFirstResponder(in: self, wasFirstResponder: wasFirstResponder)
        return isFirstResponder
    }

    /// Ends keyboard ownership after UIKit accepts responder transfer.
    /// Native navigation focus can keep the session active for held-key releases.
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        if !isFocused { resetKeyPresses() }
        focusSystem?.didResignKeyboardFocus(in: self)
        return true
    }

    #if os(tvOS)
    /// Balances remote Select events separately from physical Enter keys.
    private let selectPresses = NSHashTable<UIPress>(options: [.weakMemory, .objectPointerPersonality])

    /// Treats the remote's Select button as Enter for the focused Rive node.
    private func handleSelect(isPressed: Bool) -> Bool {
        controller?.handleKeyInput(
            .enter,
            modifiers: [],
            isPressed: isPressed,
            isRepeat: false,
            hasNativeFocus: isFocused
        ) ?? false
    }

    /// Observes destination-less remote movement only while attached to a window.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: UIFocusSystem.movementDidFailNotification, object: nil)
        if window != nil {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(focusMovementDidFail(_:)),
                name: UIFocusSystem.movementDidFailNotification,
                object: nil
            )
        }
    }

    @objc private func focusMovementDidFail(_ notification: Notification) {
        guard isFocused,
              let context = notification.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext else { return }
        focusSystem?.didFailToMoveFocus(in: context)
    }
    #endif

    /// Offers physical key presses to Rive and forwards unhandled presses.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            #if os(tvOS)
            if press.key == nil, press.type == .select {
                selectPresses.add(press)
                let handled = handleSelect(isPressed: true)
                if handled { handledPresses.add(press) } else { unhandled.insert(press) }
                continue
            }
            #endif
            guard let nativeKey = press.key else {
                unhandled.insert(press)
                continue
            }
            // Each began event starts a fresh press, even if we missed the previous release.
            keyPresses[nativeKey.keyCode] = WeakReference(press)
            let handled = handleKey(nativeKey, isPressed: true)
            if handled { handledPresses.add(press) } else { unhandled.insert(press) }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    /// Forwards analog changes for presses owned by UIKit, without treating
    /// pressure changes as repeated keyboard input.
    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = Set(presses.filter { !handledPresses.contains($0) })
        if !unhandled.isEmpty { super.pressesChanged(unhandled, with: event) }
    }

    /// Delivers key releases to Rive and completes presses forwarded to UIKit.
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = finishPresses(presses)
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    /// Releases cancelled Rive keys without attempting directional traversal.
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = finishPresses(presses)
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    private func finishPresses(_ presses: Set<UIPress>) -> Set<UIPress> {
        var unhandled = Set<UIPress>()
        for press in presses {
            if !handledPresses.contains(press) { unhandled.insert(press) }
            handledPresses.remove(press)
            #if os(tvOS)
            if press.key == nil, press.type == .select {
                if selectPresses.contains(press) {
                    selectPresses.remove(press)
                    _ = handleSelect(isPressed: false)
                }
                continue
            }
            #endif
            guard let nativeKey = press.key,
                  keyPresses[nativeKey.keyCode]?.value === press else { continue }
            keyPresses.removeValue(forKey: nativeKey.keyCode)
            _ = handleKey(nativeKey, isPressed: false)
        }
        return unhandled
    }

    /// Translates a physical key and offers it to Rive without changing press tracking.
    private func handleKey(_ nativeKey: UIKey, isPressed: Bool) -> Bool {
        guard let key = StateMachine.Key(keyCode: nativeKey.keyCode) else { return false }
        return controller?.handleKeyInput(
            key,
            modifiers: .init(modifierFlags: nativeKey.modifierFlags),
            isPressed: isPressed,
            isRepeat: false,
            hasNativeFocus: isFocused,
            hasExplicitKeyboardFocus: focusSystem?.ownsKeyboardInput(in: self) == true
        ) ?? false
    }
}
#else
/// The native first responder representing a Rive view in AppKit's key-view
/// loop.
@MainActor
class AppKitMetalView: RiveUIView.MetalView {
    /// The adapter that translates responder changes into Rive focus behavior.
    weak var focusSystem: AppKitFocusSystem?

    weak var controller: RiveController?

    private var keyPresses: [UInt16: KeyPress] = [:]

    /// Whether this rendering view currently owns AppKit keyboard focus.
    var hasNativeFocus: Bool {
        window?.firstResponder === self
    }

    /// Offers physical keys to Rive, then forwards unhandled input to AppKit.
    override func keyDown(with event: NSEvent) {
        // A release may reach another responder. Only repeats continue the old press.
        let previous = event.isARepeat ? keyPresses[event.keyCode] : nil
        if let previous, previous.controller == nil || previous.controller !== controller {
            if previous.wasForwarded { forwardKeyDown(event) }
            return
        }
        let recipient = controller
        let handled = handleKey(event, isPressed: true)
        keyPresses[event.keyCode] = KeyPress(
            controller: recipient, wasForwarded: previous?.wasForwarded == true || !handled
        )
        if !handled { forwardKeyDown(event) }
    }

    /// Preserves native Tab interpretation while forwarding other unhandled
    /// key-down events to the responder chain, matching their key-up routing.
    private func forwardKeyDown(_ event: NSEvent) {
        let modifiers = StateMachine.KeyModifiers(modifierFlags: event.modifierFlags)
        if StateMachine.Key(keyCode: event.keyCode) == .tab,
           modifiers.subtracting(.shift).isEmpty {
            interpretKeyEvents([event])
        } else {
            super.keyDown(with: event)
        }
    }

    /// Delivers releases and balances key-down events forwarded to AppKit.
    override func keyUp(with event: NSEvent) {
        let recorded = keyPresses.removeValue(forKey: event.keyCode)
        if let recipient = recorded?.controller, recipient === controller {
            _ = handleKey(event, isPressed: false)
        }
        if recorded?.wasForwarded != false { super.keyUp(with: event) }
    }

    /// Offers modifier transitions to Rive and balances events forwarded to AppKit.
    override func flagsChanged(with event: NSEvent) {
        if StateMachine.Key(keyCode: event.keyCode) == .capsLock {
            // Caps Lock reports toggles, not held-key transitions. Each toggle
            // delivers a complete press without entering held-key tracking.
            let handledPress = handleKey(event, isPressed: true)
            let handledRelease = handleKey(event, isPressed: false)
            if !handledPress && !handledRelease { super.flagsChanged(with: event) }
            return
        }
        guard let isPressed = event.riveModifierIsPressed else {
            super.flagsChanged(with: event)
            return
        }
        if isPressed {
            // Modifier-down transitions start new presses, even if we missed a release.
            let recipient = controller
            let handled = handleKey(event, isPressed: true)
            keyPresses[event.keyCode] = KeyPress(
                controller: recipient, wasForwarded: !handled
            )
            if !handled { super.flagsChanged(with: event) }
        } else {
            let recorded = keyPresses.removeValue(forKey: event.keyCode)
            if let recipient = recorded?.controller, recipient === controller {
                _ = handleKey(event, isPressed: false)
            }
            if recorded?.wasForwarded != false { super.flagsChanged(with: event) }
        }
    }

    /// Continues through the native key-view loop after Rive declines Tab.
    override func insertTab(_ sender: Any?) {
        guard hasNativeFocus else { return }
        window?.selectNextKeyView(self)
    }

    /// Continues backward after Rive declines Shift-Tab.
    override func insertBacktab(_ sender: Any?) {
        guard hasNativeFocus else { return }
        window?.selectPreviousKeyView(self)
    }

    /// Translates a physical key and offers it to Rive without changing press tracking.
    private func handleKey(_ event: NSEvent, isPressed: Bool) -> Bool {
        guard let key = StateMachine.Key(keyCode: event.keyCode) else { return false }
        return controller?.handleKeyInput(
            key,
            modifiers: .init(modifierFlags: event.modifierFlags),
            isPressed: isPressed,
            isRepeat: event.type == .keyDown && event.isARepeat,
            hasNativeFocus: hasNativeFocus
        ) ?? false
    }

    /// Whether Rive has made its rendering view eligible to become a key view.
    override var acceptsFirstResponder: Bool {
        focusSystem?.isFocusable ?? false
    }

    /// Forwards the selection direction after becoming first responder so Rive
    /// can enter its authored focus nodes during sequential navigation.
    ///
    /// - Returns: `true` when AppKit makes the view first responder; otherwise,
    ///   `false`.
    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        focusSystem?.didBecomeFirstResponder(
            in: self,
            selectionDirection: window?.keyViewSelectionDirection ?? .directSelection
        )
        return true
    }

    /// Reports successful resignation without performing another traversal.
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        focusSystem?.didResignFirstResponder()
        return true
    }
}
#endif

extension RiveUIView {
    /// Coordinates drawable ownership separately from permission to submit a frame.
    ///
    /// `beginFrame` drains queued main-thread releases, then takes a permit
    /// without waiting. Without a permit, it never calls the drawable provider.
    /// A provider returning nil immediately returns its permit.
    ///
    /// Rendering and GPU completion callbacks keep the frame alive. Its final
    /// owner queues `endFrame`; `drain` releases our drawable reference on main
    /// and returns the permit. Skipped, failed, and discarded submissions use
    /// the same path.
    ///
    /// Presentation does not hold a permit. Waiting for presented handlers held
    /// each permit for several refresh intervals, which skipped frames on
    /// 120 Hz displays, and Core Animation can omit those handlers entirely.
    final class DrawableCoordinator: @unchecked Sendable {
        /// The maximum number of frames that may hold a permit at once.
        private let capacity: Int
        /// Frames holding a permit. Permits are only taken and returned on main,
        /// so main-actor isolation replaces a lock. Unlike a `DispatchSemaphore`,
        /// deallocating with permits outstanding cannot trap.
        @MainActor private var inFlight = 0
        /// Protects `pendingReleases`, which rendering and GPU threads append to.
        private let lock = NSLock()
        private var pendingReleases: [DrawableFrame.Storage] = []

        @MainActor
        init(layer: CAMetalLayer) {
            // Each slot stays occupied until GPU completion and main-thread
            // release. This is submission accounting, not a guarantee that
            // Metal's next drawable is immediately available (especially
            // during resizing).
            capacity = layer.maximumDrawableCount
        }

        /// Drains pending releases before reserving capacity. A failed provider
        /// returns its permit immediately.
        @MainActor
        func beginFrame(_ acquireDrawable: () -> CAMetalDrawable?) -> DrawableFrame? {
            drain()
            guard inFlight < capacity else {
                RiveLog.debug(tag: .view, "[RiveUIView] Skipping draw: drawable budget exhausted")
                return nil
            }
            inFlight += 1
            guard let drawable = acquireDrawable() else {
                returnPermits(1)
                return nil
            }
            return DrawableFrame(drawable, coordinator: self)
        }

        /// Returns permits without underflowing. A mismatch is a bookkeeping bug:
        /// report it in debug builds, but never crash a release build over it.
        @MainActor
        private func returnPermits(_ count: Int) {
            guard count <= inFlight else {
                assertionFailure("Returned \(count) drawable permits with only \(inFlight) in flight")
                RiveLog.error(tag: .view, "[RiveUIView] Drawable permit accounting underflowed")
                inFlight = 0
                return
            }
            inFlight -= count
        }

        /// Ends the frame by queuing drawable release on main, which also
        /// returns its permit.
        fileprivate func endFrame(_ storage: DrawableFrame.Storage) {
            let needsDrain = lock.withLock {
                pendingReleases.append(storage)
                return pendingReleases.count == 1
            }
            if needsDrain {
                DispatchQueue.main.async { self.drain() }
            }
        }

        /// Releases each drawable on main, then returns its permit.
        @MainActor
        func drain() {
            let retirements = lock.withLock {
                let retirements = pendingReleases
                pendingReleases.removeAll()
                return retirements
            }
            for storage in retirements {
                storage.drawable = nil
            }
            // Each frame enqueues retirement exactly once, in deinit.
            returnPermits(retirements.count)
        }
    }

    /// Keeps a drawable alive through its rendering and GPU completion callbacks,
    /// then hands it back to its coordinator for main-thread retirement.
    final class DrawableFrame: @unchecked Sendable {
        // A shared slot lets main release the drawable even while the worker
        // finishes releasing its reference to this storage.
        fileprivate final class Storage: @unchecked Sendable {
            var drawable: CAMetalDrawable?

            init(_ drawable: CAMetalDrawable) {
                self.drawable = drawable
            }

            deinit {
                // Storage can be released off main; by then drain must have
                // released the drawable on main. Debug-only check.
                assert(drawable == nil, "Drawable must be released on main before its storage")
            }
        }

        private let storage: Storage
        private let coordinator: DrawableCoordinator

        fileprivate init(_ drawable: CAMetalDrawable, coordinator: DrawableCoordinator) {
            storage = Storage(drawable)
            self.coordinator = coordinator
        }

        var drawable: CAMetalDrawable? {
            storage.drawable
        }

        /// Wires retirement and schedules presentation. The renderer owns commit.
        func present(on commandBuffer: MTLCommandBuffer) {
            guard let drawable else {
                assertionFailure("Drawable must remain alive while its callback executes")
                return
            }
            commandBuffer.addCompletedHandler { [self] _ in
                // Keep the frame alive through GPU completion, including errors.
                // The renderer commits the buffer after its onDraw callback returns.
                withExtendedLifetime(self) {}
            }
            commandBuffer.present(drawable)
        }

        deinit {
            coordinator.endFrame(storage)
        }
    }
}
