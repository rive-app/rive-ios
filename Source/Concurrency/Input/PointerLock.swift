//
//  PointerLock.swift
//  RiveRuntime
//
//  Copyright © 2026 Rive. All rights reserved.
//

#if os(macOS)
import AppKit

/// Hides and frees the mouse cursor for a view whose state machine locked the pointer.
final class PointerLock {
    private static let escapeKeyCode: UInt16 = 53

    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    var isLocked: Bool { monitor != nil }

    deinit {
        unlock()
    }

    /// Locks the pointer unless the view's window lacks the user's focus. Left presses still reach the view.
    /// - Parameters:
    ///   - moved: Takes each mouse move while locked
    ///   - lost: Escape or a loss of focus ended the lock
    /// - Returns: Whether the pointer is locked
    func lock(for view: NSView, moved: @escaping (NSEvent) -> Void, lost: @escaping () -> Void) -> Bool {
        if isLocked { return true }
        guard let window = view.window, window.isKeyWindow, NSApp.isActive else { return false }

        NSCursor.hide()
        CGAssociateMouseAndMouseCursorPosition(0)
        let end = { [weak self] in
            guard let self, self.isLocked else { return }
            self.unlock()
            lost()
        }
        // The frozen cursor may sit over another view, which must not take the lock's events.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp, .keyDown
        ]) { [weak view] event in
            switch event.type {
            case .keyDown:
                if event.keyCode == Self.escapeKeyCode {
                    end()
                }
                return event
            case .leftMouseDown:
                view?.mouseDown(with: event)
            case .leftMouseUp:
                view?.mouseUp(with: event)
            default:
                moved(event)
            }
            return nil
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: nil) { _ in
                end()
            },
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: nil) { _ in
                end()
            }
        ]
        return true
    }

    func unlock() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
    }
}
#endif
