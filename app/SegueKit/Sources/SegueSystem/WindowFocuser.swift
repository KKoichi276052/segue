import AppKit
import ApplicationServices
import SegueCore

/// Focuses a specific window.
///
/// With SkyLight available, every window goes through it, as in AltTab: it brings the app
/// forward with that window, switching Space if needed, without depending on the
/// cooperative activation rules that can refuse `activate()` from a background app. The
/// window is then raised through Accessibility when it has an element. Without SkyLight,
/// windows on the current Space use Accessibility and others only activate their app.
///
/// All Accessibility calls run on the inventory's thread; unminimizing blocks there for
/// about 270 ms (the animation) but never on the main thread.
public final class WindowFocuser: Sendable {
    public enum Method: String, Sendable {
        case skyLight = "SkyLight"
        case accessibility = "Accessibility"
        case activateApp = "activate app only"
        case failed
    }

    public struct Outcome: Sendable {
        public var method: Method
        public var requestMs: Double
    }

    private let inventory: WindowInventory

    public init(inventory: WindowInventory) {
        self.inventory = inventory
    }

    public func focus(_ window: WindowInfo, completion: (@MainActor @Sendable (Outcome) -> Void)? = nil) {
        let id = window.id
        let pid = window.pid
        let wasHidden = window.isAppHidden
        let signpost = Log.signposter.beginInterval("focus", id: Log.signposter.makeSignpostID())
        // Unhide on the main thread before queueing Accessibility work, never via main.sync
        // from the Accessibility thread (which would deadlock against onAccessibilityThreadAndWait).
        if wasHidden {
            if Thread.isMainThread {
                MainActor.assumeIsolated { inventory.unhideApp(pid) }
            } else {
                DispatchQueue.main.async { [inventory] in MainActor.assumeIsolated { inventory.unhideApp(pid) } }
            }
        }
        inventory.withElement(id) { [inventory] element in
            let start = ContinuousClock.now
            if let element, AX.attribute(element, kAXMinimizedAttribute) == true {
                AX.setBool(element, kAXMinimizedAttribute, false)
            }
            var method: Method
            if PrivateAPI.focus(pid: pid, windowID: id) {
                method = .skyLight
                if let element { AX.perform(element, kAXRaiseAction) }
            } else if let element {
                method = .accessibility
                AX.setBool(element, kAXMainAttribute, true)
                AX.perform(element, kAXRaiseAction)
                DispatchQueue.main.async { _ = NSRunningApplication(processIdentifier: pid)?.activate() }
            } else if let app = NSRunningApplication(processIdentifier: pid) {
                method = .activateApp
                DispatchQueue.main.async { _ = app.activate() }
            } else {
                method = .failed
            }
            let ms = (ContinuousClock.now - start).milliseconds
            Log.signposter.endInterval("focus", signpost)
            Log.focus.info("focus \(id) via \(method.rawValue, privacy: .public) in \(fmt(ms, 1), privacy: .public) ms")
            if method != .failed { inventory.touch(id) }
            let outcome = Outcome(method: method, requestMs: ms)
            if let completion {
                DispatchQueue.main.async { MainActor.assumeIsolated { completion(outcome) } }
            }
        }
    }

    /// Focuses the window only when it's open and visible here, for focusing the window behind
    /// a close: it never unminimizes, unhides, switches Space or activates
    /// the app alone. The caller checks the app isn't hidden. True when it was focused.
    public func focusVisible(_ window: WindowInfo, completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        let id = window.id
        let pid = window.pid
        inventory.withElement(id) { [inventory] element in
            var method = Method.failed
            if let element, AX.attribute(element, kAXMinimizedAttribute) != true {
                if PrivateAPI.focus(pid: pid, windowID: id) {
                    method = .skyLight
                    AX.perform(element, kAXRaiseAction)
                } else {
                    method = .accessibility
                    AX.setBool(element, kAXMainAttribute, true)
                    AX.perform(element, kAXRaiseAction)
                    DispatchQueue.main.async { _ = NSRunningApplication(processIdentifier: pid)?.activate() }
                }
            }
            Log.focus.info("focus visible \(id) via \(method.rawValue, privacy: .public)")
            if method != .failed { inventory.touch(id) }
            if let completion {
                let focused = method != .failed
                DispatchQueue.main.async { MainActor.assumeIsolated { completion(focused) } }
            }
        }
    }

    public enum CloseResult: Sendable {
        case pressed
        /// No Accessibility element: the window is on another desktop.
        case noElement
        /// The window has no close button, or pressing it failed.
        case noButton
    }

    /// Presses the window's close button, as clicking it would, so an app with unsaved changes
    /// asks first.
    public func close(_ id: WindowID, completion: @escaping @MainActor @Sendable (CloseResult) -> Void) {
        inventory.withElement(id) { element in
            let result: CloseResult
            if let element {
                let button: AXUIElement? = AX.attribute(element, kAXCloseButtonAttribute)
                result = button.map { AX.perform($0, kAXPressAction) == .success } == true ? .pressed : .noButton
            } else {
                result = .noElement
            }
            Log.focus.info("close \(id): \(String(describing: result), privacy: .public)")
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    public enum MinimizeResult: Sendable {
        case minimized
        case alreadyMinimized
        /// No Accessibility element: the window is on another desktop.
        case noElement
        /// The window is in macOS full screen, where minimizing isn't possible.
        case fullScreen
        /// The window's minimize button is off (a sheet or panel), or the app refused.
        case refused
    }

    /// Minimizes the window into the Dock, as its minimize button or ⌘ M would.
    public func minimize(_ id: WindowID, completion: @escaping @MainActor @Sendable (MinimizeResult) -> Void) {
        inventory.withElement(id) { element in
            let result: MinimizeResult
            if let element {
                let button: AXUIElement? = AX.attribute(element, kAXMinimizeButtonAttribute)
                if AX.attribute(element, kAXMinimizedAttribute) == true {
                    result = .alreadyMinimized
                } else if AX.isFullScreen(element) {
                    result = .fullScreen
                } else if let button, AX.attribute(button, kAXEnabledAttribute) == false {
                    result = .refused
                } else {
                    result = AX.setBool(element, kAXMinimizedAttribute, true) == .success ? .minimized : .refused
                }
            } else {
                result = .noElement
            }
            Log.focus.info("minimize \(id): \(String(describing: result), privacy: .public)")
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    /// Waits until the window is the focused window of the frontmost app, or the timeout
    /// passes. Returns the time from now until it was confirmed. For checks, not normal use.
    public func confirmFocus(_ window: WindowInfo, timeout: TimeInterval = 1.5) -> Double? {
        let start = ContinuousClock.now
        let deadline = start + .seconds(timeout)
        while ContinuousClock.now < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid else { continue }
            let app = AXUIElementCreateApplication(window.pid)
            if let focused: AXUIElement = AX.attribute(app, kAXFocusedWindowAttribute), PrivateAPI.windowID(of: focused) == window.id {
                return (ContinuousClock.now - start).milliseconds
            }
        }
        return nil
    }
}
