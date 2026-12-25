import CoreGraphics

/// Which window gets focus after the focused window closes and leaves its app frontmost with
/// no window. macOS leaves the app active, so keys go nowhere while the
/// window in front belongs to another app. Segue steps in only when nothing else did, and
/// otherwise does nothing.
/// It takes the frontmost window, not the most recently used one, which can be buried.
public enum FocusAfterClose {
    /// The focused window that closed, as it was while focused.
    public struct Closed: Equatable, Sendable {
        public var id: WindowID
        public var pid: Int32
        public var wasFullScreen: Bool

        public init(id: WindowID, pid: Int32, wasFullScreen: Bool) {
            self.id = id
            self.pid = pid
            self.wasFullScreen = wasFullScreen
        }
    }

    /// How things are once the close has settled.
    public struct State: Equatable, Sendable {
        public var frontmostPID: Int32?
        public var appRunning = true
        public var appHidden = false
        /// The frontmost app focused one of its own windows (another, or a dialog, or the window
        /// a sheet is on). Finder reports a focused window with its last window closed that
        /// isn't one of them; it doesn't count.
        public var frontmostHasFocusedWindow = false
        /// Windows the closed window's app still has on screen, on any display's current Space,
        /// not minimized: a replacement window, or one it already had.
        public var appUsableWindows = 0
        /// A key or click since the close.
        public var inputSinceClose = false
        public var spaceChanged = false
        /// User windows on screen on every display's current Space, front to back.
        public var inFront: [WindowInfo] = []
        /// Windows never chosen: stashed ones.
        public var excluded: Set<WindowID> = []

        public init(frontmostPID: Int32?) {
            self.frontmostPID = frontmostPID
        }
    }

    public enum Reason: String, Equatable, Sendable {
        case fullScreen = "it was in full screen"
        case input = "a key or click came first"
        case spaceChanged = "the Space changed"
        case appQuit = "its app quit"
        case appHidden = "its app is hidden"
        case otherAppActive = "another app is active"
        case appFocusedWindow = "its app focused a window"
        case appHasWindows = "its app has a window on screen"
        case nothingBehind = "no other window is on screen"
    }

    public enum Outcome: Equatable, Sendable {
        case focus(WindowID)
        case leave(Reason)
    }

    public static func decide(_ closed: Closed, _ state: State) -> Outcome {
        if closed.wasFullScreen { return .leave(.fullScreen) }
        if state.inputSinceClose { return .leave(.input) }
        if state.spaceChanged { return .leave(.spaceChanged) }
        if !state.appRunning { return .leave(.appQuit) }
        if state.appHidden { return .leave(.appHidden) }
        // macOS goes first: another app came forward, or the app focused something itself.
        if state.frontmostPID != closed.pid { return .leave(.otherAppActive) }
        if state.frontmostHasFocusedWindow { return .leave(.appFocusedWindow) }
        if state.appUsableWindows > 0 { return .leave(.appHasWindows) }
        // The frontmost window on any display: the Window Server keeps one order across them,
        // so it's the window raised last, the one you were in before (owner 2026-12-06).
        let target = state.inFront.first { window in
            window.pid != closed.pid && window.kind == .onScreen && window.hasAccessibilityElement
                && !state.excluded.contains(window.id)
        }
        return target.map { .focus($0.id) } ?? .leave(.nothingBehind)
    }
}
