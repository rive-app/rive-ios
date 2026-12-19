//
//  RiveView.swift
//  RiveRuntime
//
//  Created by Zachary Duncan on 3/23/22.
//  Copyright © 2022 Rive. All rights reserved.
//

import Foundation

@available(*, deprecated, message: "The legacy API is deprecated. Use the concurrency runtime instead. See https://rive.app/docs/runtimes/apple/migrating-from-legacy#creating-a-rive-view")
open class RiveView: RiveRendererView {
    struct Constants {
        static let layoutScaleFactorAutomatic: Double = -1
    }

    public enum OffscreenBehavior {
        case playAndDraw
        case playAndNoDraw
    }

    public enum DrawOptimization {
        case alwaysDraw
        case drawOnChanged
    }

    // MARK: Configuration
    internal weak var riveModel: RiveModel?
    internal var fit: RiveFit = .contain { didSet { needsDisplay() } }
    internal var alignment: RiveAlignment = .center { didSet { needsDisplay() } }
    /// The scale factor to apply when using the `layout` fit. By default, this value is -1, where Rive will determine
    /// the correct scale for your device.To override this default behavior, set this value to a value greater than 0. This value should
    /// only be set at the view model level and passed into this view.
    /// - Note: If the scale factor <= 0, nothing will be drawn.
    internal var layoutScaleFactor: Double = RiveView.Constants.layoutScaleFactorAutomatic { didSet { needsDisplay() } }
    /// The internally calculated layout scale to use if a scale is not set by the developer (i.e layoutScaleFactor == -1)
    /// Defaults to the "legacy" methods, which will be overridden
    /// by window handlers in this view when the window changes.
    private lazy var _layoutScaleFactor: Double = {
        #if os(iOS) || os(visionOS) || os(tvOS)
        return self.traitCollection.displayScale
        #else
        guard let scale = NSScreen.main?.backingScaleFactor else { return 1 }
        return scale
        #endif
    }() {
        didSet { needsDisplay() }
    }
    /// Sets whether or not the Rive view should forward Rive listener touch / click events to any next responders.
    /// When true, touch / click events will be forwarded to any next responder(s).
    /// When false, only the Rive view will handle touch / click events, and will not forward
    /// to any next responder(s). Defaults to `false`, as to preserve pre-existing runtime functionality.
    /// - Note: On iOS, this is handled separately from `isExclusiveTouch`.
    internal var forwardsListenerEvents: Bool = false

    /// Sets whether the view should continue drawing while offscreen.
    public var offscreenBehavior: OffscreenBehavior = .playAndNoDraw

    /// Sets whether the view should always draw, or skip drawing
    /// if the artboard is unchanged.
    public var drawOptimization: DrawOptimization = .drawOnChanged
    private var forceDraw: Bool = false
    private var wasOnscreen: Bool = false
    private var lastDrawnDrawableSize: CGSize?
    #if os(macOS) && !RIVE_MAC_CATALYST
    private var contentsScaleObservation: NSKeyValueObservation?
    #endif

    // MARK: Render Loop
    internal private(set) var isPlaying: Bool = false
    private var lastTime: CFTimeInterval = 0
    private var displaySync: RiveDisplayLink?
    private var eventQueue = EventQueue()

    // MARK: FPS
    private var userFPS: Any?
    private var userPreferredFramesPerSecond: Int? {
        return userFPS as? Int
    }
    @available(iOS 15, tvOS 15, visionOS 1, *)
    private var userPreferredFrameRateRange: CAFrameRateRange? {
        return userFPS as? CAFrameRateRange
    }

    // MARK: Delegates
    @objc public weak var playerDelegate: RivePlayerDelegate?
    public weak var stateMachineDelegate: RiveStateMachineDelegate?
    
    // MARK: Debug
    private var fpsCounter: FPSCounterView? = nil
    /// Shows or hides the FPS counter on this RiveView
    public var showFPS: Bool = RiveView.showFPSCounters { didSet { setFPSCounterVisibility() } }
    /// Shows or hides the FPS counters on all RiveViews
    public static var showFPSCounters = false

    open override var bounds: CGRect {
        didSet {
            redrawIfNecessary()
        }
    }

    open override var frame: CGRect {
        didSet {
            if oldValue != frame {
                forceDraw = true
            }
            redrawIfNecessary()
        }
    }

    private var orientationObserver: (any NSObjectProtocol)?
    private var screenObserver: (any NSObjectProtocol)?

    #if !os(macOS)
    private var touchPool = IDPool<UITouch>(range: 0..<10)
    #endif

    /// Minimalist constructor, call `.configure` to customize the `RiveView` later.
    public init() {
        super.init(frame: .zero)
        commonInit()
    }
    
    public convenience init(model: RiveModel, autoPlay: Bool = true) {
        self.init()
        commonInit()
        try! setModel(model, autoPlay: autoPlay)
    }


    required public init(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        commonInit()
    }

    private func commonInit() {
        #if os(macOS) && !RIVE_MAC_CATALYST
        contentsScaleObservation = observe(\.layer?.contentsScale, options: [.old, .new]) { view, change in
            guard view.autoResizeDrawable, change.oldValue != change.newValue else { return }
            // Layer scale changes do not invalidate MetalKit's drawable size.
            // Reapply the point size to refresh its automatic pixel sizing.
            view.setFrameSize(view.frame.size)
            // A scale change also needs a frame when the artboard is unchanged.
            view.forceDraw = true
            view.needsDisplay = true
        }
        #endif
        #if os(iOS) || os(visionOS) || os(tvOS)
        if #available(iOS 17, tvOS 17, visionOS 1, *) {
            registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { [weak self] (_: UITraitEnvironment, traitCollection: UITraitCollection) in
                guard let self else { return }
                self.redrawIfNecessary()
            }
        }

        if #available(iOS 17, tvOS 17, visionOS 1, *) {
            registerForTraitChanges([UITraitDisplayScale.self]) { [weak self] (_: UITraitEnvironment, previousTraitCollection: UITraitCollection) in
                guard let self else { return }
                if previousTraitCollection.displayScale != traitCollection.displayScale {
                    updateLayoutScaleFactor()
                }
            }
        }
        #endif

        #if os(iOS)
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        orientationObserver = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.redrawIfNecessary()
        }
        #endif

        #if os(macOS)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeScreenNotification,
            object: nil,
            queue: nil) { [weak self] _ in
                self?.updateLayoutScaleFactor()
            }
        #endif
    }

    deinit {
        stopTimer()
        
        #if os(iOS)
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        if let observer = orientationObserver {
            NotificationCenter.default.removeObserver(observer as Any)
        }
        #endif

        #if os(macOS)
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer as Any)
        }
        #endif
        
        orientationObserver = nil
        screenObserver = nil
    }

    private func needsDisplay() {
        #if os(iOS) || os(visionOS) || os(tvOS)
        setNeedsDisplay()
        #else
        needsDisplay = true
        #endif
    }

    #if os(macOS)
    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateLayoutScaleFactor()
        if window == nil {
            releasePointerLock()
        }
    }
    #else
    open override func didMoveToWindow() {
        super.didMoveToWindow()
        updateLayoutScaleFactor()
    }
    #endif

    /// This resets the view with the new model. Useful when the `RiveView` was initialized without one.
    @objc open func setModel(_ model: RiveModel, autoPlay: Bool = true) throws {
        stopTimer()
        isPlaying = false
        #if os(macOS)
        releasePointerLock()
        #endif
        riveModel = model
        #if os(iOS) || os(visionOS) || os(tvOS)
            isOpaque = false
        #else
            layer?.isOpaque=false
        #endif
        
        
        if autoPlay {
            play()
        } else {
            advance(delta: 0)
        }
        
        setFPSCounterVisibility()
    }

    /// Hints to underlying CADisplayLink the preferred FPS to run at
    /// - Parameters:
    ///   - preferredFramesPerSecond: Integer number of seconds to set preferred FPS at
    @objc(setPreferredFPS:)
    open func setPreferredFramesPerSecond(preferredFramesPerSecond: Int) {
        userFPS = preferredFramesPerSecond
        displaySync?.set(preferredFramesPerSecond: preferredFramesPerSecond)
    }
    
    /// Hints to underlying CADisplayLink the preferred frame rate range
    /// - Parameters:
    ///   - preferredFrameRateRange: Frame rate range to set
    @available(iOS 15, macOS 14, tvOS 15, visionOS 1, *)
#if !os(macOS) // The automatic Swift bridging header doesn't like bridging CAFrameRateRange automatically
    @objc(setPreferredFrameRateRange:)
#endif
    open func setPreferredFrameRateRange(preferredFrameRateRange: CAFrameRateRange) {
        userFPS = preferredFrameRateRange
        displaySync?.set(preferredFrameRateRange: preferredFrameRateRange)
    }
    
    // MARK: - Controls
    
    /// Starts the render loop
    internal func play() {
        RiveLogger.log(view: self, event: .play)

        eventQueue.add {
            self.playerDelegate?.player(playedWithModel: self.riveModel)
        }
        
        isPlaying = true
        startTimer()
    }
    
    /// Asks the render loop to stop on the next cycle
    internal func pause() {
        RiveLogger.log(view: self, event: .pause)

        if isPlaying {
            eventQueue.add {
                self.playerDelegate?.player(pausedWithModel: self.riveModel)
            }
            isPlaying = false
        }
        #if os(macOS)
        releasePointerLock()
        #endif
    }
    
    /// Asks the render loop to stop on the next cycle
    internal func stop() {
        RiveLogger.log(view: self, event: .stop)

        playerDelegate?.player(stoppedWithModel: riveModel)
        isPlaying = false
        #if os(macOS)
        releasePointerLock()
        #endif
        
        reset()
    }
    
    internal func reset() {
        RiveLogger.log(view: self, event: .reset)

        lastTime = 0

        if !isPlaying {
            advance(delta: 0)
        }
    }
    
    // MARK: - Render Loop
    
    private func startTimer() {
        #if os(macOS)
        if #available(macOS 14, *) {
            guard displaySync == nil else { return }
            displaySync = RiveCADisplayLink(view: self) { [weak self] in
                self?.tick()
            }
        } else {
            guard displaySync == nil else { return }
            displaySync = RiveCVDisplaySync { [weak self] in
                self?.tick()
            }
        }
        #else
        guard displaySync == nil else { return }
        displaySync = RiveCADisplayLink(windowScene: window?.windowScene) { [weak self] in
            self?.tick()
        }
        if let fps = userPreferredFramesPerSecond {
            setPreferredFramesPerSecond(preferredFramesPerSecond: fps)
        } else if #available(iOS 15, tvOS 15, visionOS 1, *), let range = userPreferredFrameRateRange {
            setPreferredFrameRateRange(preferredFrameRateRange: range)
        }
        #endif
        displaySync?.start()
    }
    
    private func stopTimer() {
        displaySync?.stop()
        displaySync = nil
        lastTime = 0
        fpsCounter?.stopped()
    }
    
    private func timestamp() -> CFTimeInterval {
        return displaySync?.targetTimestamp ?? Date().timeIntervalSince1970
    }

    /// Start a redraw:
    /// - determine the elapsed time
    /// - advance the artbaord, which will invalidate the display.
    /// - if the artboard has come to a stop, stop.
    @objc fileprivate func tick() {
        guard displaySync != nil else {
            stopTimer()
            return
        }
        
        let timestamp = timestamp()
        // last time needs to be set on the first tick
        if lastTime == 0 {
            lastTime = timestamp
        }
        
        // Calculate the time elapsed between ticks
        let elapsedTime = timestamp - lastTime
        
        #if os(iOS) || os(visionOS) || os(tvOS)
            fpsCounter?.didDrawFrame(timestamp: timestamp)
        #else
            fpsCounter?.elapsed(time: elapsedTime)
        #endif
            
        
        lastTime = timestamp
        advance(delta: elapsedTime)
        if !isPlaying {
            stopTimer()
        }
    }
    
    /// Advances the Artboard and either a StateMachine or an Animation.
    /// Also fires any remaining events in the queue.
    ///
    /// - Parameter delta: elapsed seconds since the last advance
    @objc open func advance(delta: Double) {
        let wasPlaying = isPlaying
        eventQueue.fireAll()
        
        if let stateMachine = riveModel?.stateMachine {
            let firedEventCount = stateMachine.reportedEventCount()
            if (firedEventCount > 0) {
                for i in 0..<firedEventCount {
                    let event = stateMachine.reportedEvent(at: i)
                    RiveLogger.log(view: self, event: .eventReceived(event.name()))
                    stateMachineDelegate?.onRiveEventReceived?(onRiveEvent: event)
                }
            }
            var shouldAdvance = stateMachine.advance(by: delta)
            if delta == 0 {
                shouldAdvance = true
            }
            isPlaying = shouldAdvance && wasPlaying

            if let delegate = stateMachineDelegate {
                stateMachine.stateChanges().forEach { delegate.stateMachine?(stateMachine, didChangeState: $0) }
            }

            stateMachine.viewModelInstance?.updateListeners()
            #if os(macOS)
            syncPointerLock()
            #endif
        } else if let animation = riveModel?.animation {
            isPlaying = animation.advance(by: delta) && wasPlaying

            if isPlaying {
                if animation.didLoop() {
                    playerDelegate?.player(loopedWithModel: riveModel, type: Int(animation.loop()))
                }
            }
        }
        
        if !isPlaying {
            stopTimer()
            
            // This will be true when coming to a hault automatically
            if wasPlaying {
                RiveLogger.log(view: self, event: .pause)
                playerDelegate?.player(pausedWithModel: riveModel)
            }
        }
        
        RiveLogger.log(view: self, event: .advance(delta))
        playerDelegate?.player(didAdvanceby: delta, riveModel: riveModel)

        // If the animation stopped playing, but we are offscreen,
        // force a draw so that the animation is in the correct state
        // when it appears onscreen again
        if (isPlaying == false && isOnscreen() == false) {
            forceDraw = true
        }

        // Trigger a redraw
        needsDisplay()
    }
    /// This is called in the middle of drawRect. Override this method to implement
    /// custom draw logic.
    ///
    /// Overrides must call `super`. Besides drawing the artboard, it records the drawable
    /// size it drew at, which is how the view knows a resize needs a redraw. Without it,
    /// `.drawOnChanged` can't skip unchanged frames and redraws on every display request.
    override open func drawRive(_ rect: CGRect, size: CGSize) {
        // This prevents breaking when loading RiveFile async
        guard let artboard = riveModel?.artboard else { return }

        let scale = layoutScaleFactor == RiveView.Constants.layoutScaleFactorAutomatic ? _layoutScaleFactor : layoutScaleFactor

        RiveLogger.log(view: self, event: .drawing(size))
        let newFrame = CGRect(origin: rect.origin, size: size)
        if (fit == RiveFit.layout) {
            if scale <= 0 {
                RiveLogger.log(view: self, event: .error("Cannot draw with a scale factor of \(scale)"))
                return
            }
            artboard.setWidth(Double(newFrame.width) / scale);
            artboard.setHeight(Double(newFrame.height) / scale);
        } else {
            artboard.resetArtboardSize();
        }
        align(with: newFrame, contentRect: artboard.bounds(), alignment: alignment, fit: fit, scaleFactor: scale)
        draw(with: artboard)
        lastDrawnDrawableSize = size
    }

    open override func draw(_ rect: CGRect) {
        let isOnscreen = isOnscreen()
        // If we were previously offscreen and we just moved onscreen
        // make sure we force a draw. In the case where a data binding
        // property, for example, was set while offscreen, this will
        // force the view to draw the latest state.
        if wasOnscreen == false && isOnscreen {
            forceDraw = true
        }

        // First check whether we should draw and we're on-screen
        if offscreenBehavior == .playAndDraw || isOnscreen || forceDraw {
            // Then check our optimization. Draw if:
            // 1. We always draw, or
            // 2. If we don't, if the artboard changed
            // 3. foceDraw == true; e.g our frame has changed, but we want to maintain the rendering transform
            // 4. The drawable was resized; otherwise Metal stretches the last frame to the new size
            guard let artboard = riveModel?.artboard,
            (drawOptimization == .alwaysDraw || artboard.didChange || forceDraw || drawableSize != lastDrawnDrawableSize)
            else { return }

            super.draw(rect)
            forceDraw = false
        }
        wasOnscreen = isOnscreen
    }

    open override func drawableSizeDidChange(_ drawableSize: CGSize) {
        super.drawableSizeDidChange(drawableSize)
        if fit == .layout, let artboard = riveModel?.artboard {
            let currentSize = drawableSize
            let artboardSize = artboard.bounds().size
            if currentSize != artboardSize {
                // We can use currentSize; we are mirroring setting
                // the updated layout size (if needed) as in drawRive,
                // which uses the same rect as drawRect (assuming 'self')
                let scale = layoutScaleFactor == RiveView.Constants.layoutScaleFactorAutomatic ? _layoutScaleFactor : layoutScaleFactor
                artboard.setWidth(Double(currentSize.width) / scale)
                artboard.setHeight(Double(currentSize.height) / scale)
                advance(delta: 0)
            }
        }

        // Auto Layout resizes through bounds, not frame, so a settled view
        // would not otherwise redraw at the new size. Force the draw: an
        // offscreen view skips it otherwise, and nothing requests another
        // when the view comes back onscreen.
        if drawableSize != lastDrawnDrawableSize {
            forceDraw = true
            needsDisplay()
        }
    }

    #if canImport(UIKit) || RIVE_MAC_CATALYST
    open override func layoutSubviews() {
        super.layoutSubviews()
        drawableSizeDidChange(drawableSize)
    }
    #endif

    #if canImport(AppKit) && !RIVE_MAC_CATALYST
    open override func layout() {
        super.layout()
        drawableSizeDidChange(drawableSize)
    }
    #endif

    // MARK: - UITraitCollection
    #if os(iOS)
    open override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)

        if #unavailable(iOS 17) {
            if traitCollection.horizontalSizeClass != previousTraitCollection?.horizontalSizeClass
                || traitCollection.verticalSizeClass != previousTraitCollection?.verticalSizeClass {
                redrawIfNecessary()
            }

            if traitCollection.displayScale != previousTraitCollection?.displayScale {
                updateLayoutScaleFactor()
            }
        }
    }
    #endif

    // MARK: - UIResponder
    #if os(iOS) || os(visionOS) || os(tvOS)
        open override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                guard let id = touchPool.add(touch) else {
                    return
                }
                handleTouch(touch, delegate: stateMachineDelegate?.touchBegan, advanceImmediately: true) { stateMachine, location in
                    let result = stateMachine.touchBegan(atLocation: location, touchID: id)
                    RiveLogger.log(view: self, event: .touchBegan(location, id))

                    if let stateMachine = riveModel?.stateMachine {
                        stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .began)
                    }
                }
            }

            if forwardsListenerEvents == true {
                super.touchesBegan(touches, with: event)
            }
        }
        
        open override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                guard let id = touchPool.add(touch) else {
                    return
                }
                handleTouch(touch, delegate: stateMachineDelegate?.touchMoved) { stateMachine, location in
                    RiveLogger.log(view: self, event: .touchMoved(location, id))

                    let result = stateMachine.touchMoved(atLocation: location, touchID: id)
                    if let stateMachine = riveModel?.stateMachine {
                        stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .moved)
                    }
                }
            }

            if forwardsListenerEvents == true {
                super.touchesMoved(touches, with: event)
            }
        }
        
        open override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                guard let id = touchPool.id(for: touch) else {
                    return
                }
                touchPool.remove(touch)

                handleTouch(touch, delegate: stateMachineDelegate?.touchEnded, advanceImmediately: true) { stateMachine, location in
                    RiveLogger.log(view: self, event: .touchEnded(location, id))

                    var result = stateMachine.touchEnded(atLocation: location, touchID: id)
                    if let stateMachine = riveModel?.stateMachine {
                        stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .ended)
                    }

                    RiveLogger.log(view: self, event: .touchExited(location, id))
                    result = stateMachine.touchExited(atLocation: location, touchID: id)
                    if let stateMachine = riveModel?.stateMachine {
                        stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .exited)
                    }
                }
            }

            if forwardsListenerEvents == true {
                super.touchesEnded(touches, with: event)
            }
        }
        
        open override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                guard let id = touchPool.id(for: touch) else {
                    return
                }
                touchPool.remove(touch)

                handleTouch(touch, delegate: stateMachineDelegate?.touchCancelled, advanceImmediately: true) { stateMachine, location in
                    RiveLogger.log(view: self, event: .touchCancelled(location, id))

                    var result = stateMachine.touchCancelled(atLocation: location, touchID: id)
                    if let stateMachine = riveModel?.stateMachine {
                        stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .cancelled)
                    }

                    RiveLogger.log(view: self, event: .touchExited(location, id))
                    result = stateMachine.touchExited(atLocation: location, touchID: id)
                    if let stateMachine = riveModel?.stateMachine {
                        stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .exited)
                    }
                }
            }

            if forwardsListenerEvents == true {
                super.touchesCancelled(touches, with: event)
            }
        }
        
        /// Sends incoming touch event to all playing `RiveStateMachineInstance`'s
        /// - Parameters:
        ///   - touch: The `CGPoint` where the touch occurred in `RiveView` coordinate space
        ///   - delegateAction: The delegate callback that should be triggered by this touch event
        ///   - stateMachineAction: Param1: A playing `RiveStateMachineInstance`, Param2: `CGPoint`
        ///   location where touch occurred in `artboard` coordinate space
        private func handleTouch(
            _ touch: UITouch,
            delegate delegateAction: ((RiveArtboard?, CGPoint)->Void)?,
            advanceImmediately: Bool = false,
            stateMachineAction: (RiveStateMachineInstance, CGPoint)->Void
        ) {
            guard let artboard = riveModel?.artboard else { return }
            guard let stateMachine = riveModel?.stateMachine else { return }
            let location = touch.location(in: self)

            let artboardLocation = artboardLocation(
                fromTouchLocation: location,
                inArtboard: artboard.bounds(),
                fit: fit,
                alignment: alignment
            )

            stateMachineAction(stateMachine, artboardLocation)
            if advanceImmediately {
                advanceStateMachine(by: 0)
            }
            play()

            // We send back the touch location in UIView coordinates because
            // users cannot query or manually control the coordinates of elements
            // in the Artboard. So that information would be of no use.
            delegateAction?(artboard, location)
        }
    #else
        open override func mouseDown(with event: NSEvent) {
            handleTouch(event, delegate: stateMachineDelegate?.touchBegan, advanceImmediately: true) { stateMachine, location in
                RiveLogger.log(view: self, event: .touchBegan(location, 0))

                let result = stateMachine.touchBegan(atLocation: location)
                if let stateMachine = riveModel?.stateMachine {
                    stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .began)
                }
            }

            if forwardsListenerEvents == true {
                super.mouseDown(with: event)
            }
        }
        
        open override func mouseMoved(with event: NSEvent) {
            handleTouch(event, delegate: stateMachineDelegate?.touchMoved) { stateMachine, location in
                RiveLogger.log(view: self, event: .touchMoved(location, 0))

                let result = stateMachine.touchMoved(atLocation: location)
                if let stateMachine = riveModel?.stateMachine {
                    stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .moved)
                }
            }

            if forwardsListenerEvents == true {
                super.mouseMoved(with: event)
            }
        }
        
        open override func mouseDragged(with event: NSEvent) {
            handleTouch(event, delegate: stateMachineDelegate?.touchMoved) { stateMachine, location in
                RiveLogger.log(view: self, event: .touchMoved(location, 0))

                let result = stateMachine.touchMoved(atLocation: location)
                if let stateMachine = riveModel?.stateMachine {
                    stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .moved)
                }
            }

            if forwardsListenerEvents == true {
                super.mouseDragged(with: event)
            }
        }
        
        open override func mouseUp(with event: NSEvent) {
            handleTouch(event, delegate: stateMachineDelegate?.touchEnded, advanceImmediately: true) { stateMachine, location in
                RiveLogger.log(view: self, event: .touchEnded(location, 0))

                let result = stateMachine.touchEnded(atLocation: location)
                if let stateMachine = riveModel?.stateMachine {
                    stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .ended)
                }
            }

            if forwardsListenerEvents == true {
                super.mouseUp(with: event)
            }
        }
        
        open override func mouseExited(with event: NSEvent) {
            handleTouch(event, delegate: stateMachineDelegate?.touchCancelled, advanceImmediately: true) { stateMachine, location in
                RiveLogger.log(view: self, event: .touchCancelled(location, 0))

                let result = stateMachine.touchCancelled(atLocation: location)
                if let stateMachine = riveModel?.stateMachine {
                    stateMachineDelegate?.stateMachine?(stateMachine, didReceiveHitResult: result, from: .cancelled)
                }
            }

            if forwardsListenerEvents == true {
                super.mouseExited(with: event)
            }
        }
        
        open override func updateTrackingAreas() {
            addTrackingArea(
                NSTrackingArea(
                    rect: self.bounds,
                    options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow],
                    owner: self,
                    userInfo: nil
                )
            )
        }
        
        /// Sends incoming touch event to all playing `RiveStateMachineInstance`'s
        /// - Parameters:
        ///   - touch: The `CGPoint` where the touch occurred in `RiveView` coordinate space
        ///   - delegateAction: The delegate callback that should be triggered by this touch event
        ///   - stateMachineAction: Param1: A playing `RiveStateMachineInstance`, Param2: `CGPoint`
        ///   location where touch occurred in `artboard` coordinate space
        private func handleTouch(
            _ event: NSEvent,
            delegate delegateAction: ((RiveArtboard?, CGPoint)->Void)?,
            advanceImmediately: Bool = false,
            stateMachineAction: (RiveStateMachineInstance, CGPoint)->Void
        ) {
            guard let artboard = riveModel?.artboard else { return }
            guard let stateMachine = riveModel?.stateMachine else { return }
            let location = convert(event.locationInWindow, from: nil)

            // This is conforms the point to UIView coordinates which the
            // RiveRendererView expects in its artboardLocation method
            let locationFlippedY = CGPoint(x: location.x, y: frame.height - location.y)

            let artboardLocation = artboardLocation(
                fromTouchLocation: locationFlippedY,
                inArtboard: artboard.bounds(),
                fit: fit,
                alignment: alignment
            )

            stateMachine.setCanLockPointer(true)
            let perPoint = artboardUnitsPerPoint(artboard)
            if perPoint.x > 0 && perPoint.y > 0 {
                let pixelsPerPoint = window?.backingScaleFactor ?? 1
                stateMachine.setDeviceScale(CGPoint(x: pixelsPerPoint / perPoint.x, y: pixelsPerPoint / perPoint.y))
            }
            stateMachineAction(stateMachine, artboardLocation)
            if advanceImmediately {
                advanceStateMachine(by: 0)
            }
            play()
            syncPointerLock()

            // We send back the touch location in NSView coordinates because
            // users cannot query or manually control the coordinates of elements
            // in the Artboard. So that information would be of no use.
            delegateAction?(artboard, location)
        }

        // MARK: Pointer lock

        private let pointerLock = PointerLock()

        private func artboardUnitsPerPoint(_ artboard: RiveArtboard) -> CGPoint {
            let bounds = artboard.bounds()
            let origin = artboardLocation(fromTouchLocation: .zero, inArtboard: bounds, fit: fit, alignment: alignment)
            let unit = artboardLocation(
                fromTouchLocation: CGPoint(x: 1, y: 1),
                inArtboard: bounds,
                fit: fit,
                alignment: alignment
            )
            return CGPoint(x: unit.x - origin.x, y: unit.y - origin.y)
        }

        /// Hides and frees the cursor to match what the state machine's drags and scripts want.
        private func syncPointerLock() {
            guard let stateMachine = riveModel?.stateMachine, stateMachine.pointerLockWanted() >= 0 else {
                pointerLock.unlock()
                return
            }
            guard !pointerLock.isLocked else { return }
            let locked = pointerLock.lock(
                for: self,
                moved: { [weak self] in self?.movePointerLocked($0) },
                lost: { [weak self] in
                    self?.riveModel?.stateMachine?.pointerLockChanged(false)
                    // A stopped view would not draw the drag it just lost.
                    self?.play()
                }
            )
            stateMachine.pointerLockChanged(locked)
        }

        /// Frees the cursor and tells the state machine it lost the pointer.
        private func releasePointerLock() {
            guard pointerLock.isLocked else { return }
            pointerLock.unlock()
            riveModel?.stateMachine?.pointerLockChanged(false)
        }

        private func movePointerLocked(_ event: NSEvent) {
            guard let artboard = riveModel?.artboard,
                  let stateMachine = riveModel?.stateMachine,
                  stateMachine.pointerLockWanted() >= 0
            else {
                pointerLock.unlock()
                return
            }
            let perPoint = artboardUnitsPerPoint(artboard)
            _ = stateMachine.touchMoved(
                by: CGPoint(x: event.deltaX * perPoint.x, y: event.deltaY * perPoint.y),
                touchID: Int32(stateMachine.pointerLockWanted())
            )
            play()
        }
    #endif
    
    // MARK: - Debug
    
    private func setFPSCounterVisibility() {
        // Create a new counter view
        if showFPS && fpsCounter == nil {
            fpsCounter = FPSCounterView()
            addSubview(fpsCounter!)
        }
        
        if !showFPS {
            fpsCounter?.removeFromSuperview()
            fpsCounter = nil
        }
    }

    // MARK: - Private

    private func advanceStateMachine(by delta: Double) {
        guard let stateMachine = riveModel?.stateMachine else { return }

        let firedEventCount = stateMachine.reportedEventCount()
        if firedEventCount > 0 {
            for i in 0..<firedEventCount {
                let event = stateMachine.reportedEvent(at: i)
                RiveLogger.log(view: self, event: .eventReceived(event.name()))
                stateMachineDelegate?.onRiveEventReceived?(onRiveEvent: event)
            }
        }

        stateMachine.advance(by: delta)

        if let delegate = stateMachineDelegate {
            stateMachine.stateChanges().forEach {
                delegate.stateMachine?(stateMachine, didChangeState: $0)
            }
        }

        stateMachine.viewModelInstance?.updateListeners()
    }

    private func redrawIfNecessary() {
        if isPlaying == false {
            needsDisplay()
        }
    }

    private func updateLayoutScaleFactor() {
        #if os(macOS)
        guard let scale = window?.screen?.backingScaleFactor else { return }
        _layoutScaleFactor = scale
        #elseif os(visionOS)
        _layoutScaleFactor = traitCollection.displayScale
        #else
        guard let nativeScale = window?.screen.nativeScale else {
            _layoutScaleFactor = traitCollection.displayScale
            return
        }
        _layoutScaleFactor = nativeScale
        #endif
    }
}

/// An enum of possible touch or mouse events when interacting with an animation.
@available(*, deprecated, message: "The legacy pointer event API is deprecated. Use the concurrency runtime instead. See https://rive.app/docs/runtimes/apple/migrating-from-legacy")
@objc public enum RiveTouchEvent: Int {
    /// The touch event that occurs when a touch or mouse button click occurs.
    case began
    /// The touch event that occurs when a touch or mouse is dragged.
    case moved
    /// The touch event that occurs when a touch or mouse button is lifted.
    case ended
    /// The touch event that occurs when a touch or mouse click is cancelled.
    case cancelled
    /// The touch event that occurs when a touch exits the artboard; specifically used when multitouch is enabled
    /// This event is triggered when a touch leaves the artboard area during multitouch interactions
    case exited
}

@available(*, deprecated, message: "The legacy state machine delegate API is deprecated. Use the concurrency runtime instead. See https://rive.app/docs/runtimes/apple/migrating-from-legacy")
@objc public protocol RiveStateMachineDelegate: AnyObject {
    @objc optional func touchBegan(onArtboard artboard: RiveArtboard?, atLocation location: CGPoint)
    @objc optional func touchMoved(onArtboard artboard: RiveArtboard?, atLocation location: CGPoint)
    @objc optional func touchEnded(onArtboard artboard: RiveArtboard?, atLocation location: CGPoint)
    @objc optional func touchCancelled(onArtboard artboard: RiveArtboard?, atLocation location: CGPoint)
    /// Called when a touch exits the artboard, typically used for multitouch scenarios
    /// @param artboard The artboard where the touch exited
    /// @param location The location where the touch exited in artboard coordinates
    @objc optional func touchExited(onArtboard artboard: RiveArtboard?, atLocation location: CGPoint)

    @available(*, deprecated, message: "The legacy state machine input API is deprecated. Use Data Binding properties instead. See https://rive.app/docs/runtimes/apple/migrating-from-legacy#state-machine-inputs")
    @objc optional func stateMachine(_ stateMachine: RiveStateMachineInstance, receivedInput input: StateMachineInput)
    @available(*, deprecated, message: "The legacy state observation API is deprecated. Use Data Binding properties instead. See https://rive.app/docs/runtimes/apple/migrating-from-legacy#observing-state-machine-state")
    @objc optional func stateMachine(_ stateMachine: RiveStateMachineInstance, didChangeState stateName: String)
    @objc optional func stateMachine(_ stateMachine: RiveStateMachineInstance, didReceiveHitResult hitResult: RiveHitResult, from event: RiveTouchEvent)
    @available(*, deprecated, message: "The legacy Rive event API is deprecated. Use Data Binding instead. See https://rive.app/docs/runtimes/apple/migrating-from-legacy#events")
    @objc optional func onRiveEventReceived(onRiveEvent riveEvent: RiveEvent)
}

@available(*, deprecated, message: "The legacy playback delegate API is deprecated. Use the concurrency runtime instead. See https://rive.app/docs/runtimes/apple/migrating-from-legacy")
@objc public protocol RivePlayerDelegate: AnyObject {
    func player(playedWithModel riveModel: RiveModel?)
    func player(pausedWithModel riveModel: RiveModel?)
    func player(loopedWithModel riveModel: RiveModel?, type: Int)
    func player(stoppedWithModel riveModel: RiveModel?)
    func player(didAdvanceby seconds: Double, riveModel: RiveModel?)
}

/// Tracks a queue of events that haven't been fired yet. We do this so that we're not calling delegates and modifying state
/// while a view is updating (e.g. being initialized, as we autoplay and fire play events during the view's init otherwise
class EventQueue {
    var events: [() -> Void] = []

    func add(_ event: @escaping () -> Void) {
        events.append(event)
    }

    func fireAll() {
        events.forEach { $0() }
        events.removeAll()
    }
}
