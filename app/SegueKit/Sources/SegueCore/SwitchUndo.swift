import CoreGraphics

/// The last workspace switch, for Z in the workspace switcher: kept until the next switch, a
/// display change or the undo itself, and only in memory, so quitting Segue forgets it.
public struct LastSwitch: Sendable {
    public var undo: SwitchUndo?

    public init() {}

    public var canUndo: Bool { undo?.isEmpty == false }

    /// A switch starts: the one before it can't be undone any more.
    public mutating func start(focused: LiveWindow?, displays: [CGRect]) {
        undo = SwitchUndo(focused: focused, displays: displays)
    }

    /// The places saved are only right for the displays there were. macOS also says displays
    /// changed when only the Dock did.
    public mutating func displaysChanged(to displays: [CGRect]) {
        if undo?.displays != displays { undo = nil }
    }

    public mutating func take() -> SwitchUndo? {
        defer { undo = nil }
        return undo
    }
}

/// What bringing a workspace back changed, recorded as it happens, so a switch stopped halfway
/// can be undone too.
public struct SwitchUndo: Sendable {
    /// A window the switch sent to its place. Frames are in Accessibility coordinates.
    public struct Window: Equatable, Sendable {
        public var window: LiveWindow
        public var name: String
        /// Where it was before the switch.
        public var frame: CGRect
        public var wasMinimized: Bool
        /// Where the switch sent it, and where it was seen to land (nil when it couldn't be read).
        public var target: CGRect
        public var landed: CGRect?

        public init(window: LiveWindow, name: String, frame: CGRect, wasMinimized: Bool, target: CGRect, landed: CGRect?) {
            self.window = window
            self.name = name
            self.frame = frame
            self.wasMinimized = wasMinimized
            self.target = target
            self.landed = landed
        }

        /// The switch did something to it.
        var changed: Bool { wasMinimized || !(landed ?? target).isClose(to: frame, tolerance: SwitchUndo.tolerance) }

        public func fate(_ now: Now) -> Fate {
            switch now {
            case .closed: return .cant(.missing)
            case .elsewhere: return .cant(.elsewhere)
            case .fullScreen: return .cant(.fullScreen)
            case .unreadable: return .cant(.inaccessible)
            case .at(let current, let isMinimized):
                // Some apps report their old frame for a moment after a move, so `landed` can be
                // out of date: a window where the switch sent it wasn't moved since either.
                let untouched = [target, landed].contains { $0?.isClose(to: current, tolerance: SwitchUndo.tolerance) == true }
                return untouched && !isMinimized ? .goesBack : .stays
            }
        }
    }

    /// Where a window is when the switch is undone.
    public enum Now: Equatable, Sendable {
        case closed
        /// On another desktop, where Accessibility can't move it.
        case elsewhere
        case fullScreen
        case unreadable
        case at(CGRect, isMinimized: Bool)
    }

    public enum Fate: Equatable, Sendable {
        case goesBack
        /// The user moved or minimized it since the switch.
        case stays
        case cant(RestoreOutcome.Result)
    }

    static let tolerance: CGFloat = 2

    /// The window that had the keyboard.
    public let focused: LiveWindow?
    let displays: [CGRect]
    private var windows: [Window] = []
    /// The apps the switch unhid.
    private var unhidden: Set<Int32> = []
    /// The apps around the workspace that the switch hid.
    public private(set) var hidden: Set<Int32> = []
    /// The window the switch brought to the front.
    public var front: WindowID?

    init(focused: LiveWindow?, displays: [CGRect]) {
        self.focused = focused
        self.displays = displays
    }

    /// The windows to put back.
    public var changed: [Window] { windows.filter(\.changed) }

    var isEmpty: Bool {
        changed.isEmpty && unhidden.isEmpty && hidden.isEmpty && (focused == nil || front == nil || front == focused?.id)
    }

    /// Records a window sent to its place. One sent again, to make room for another, keeps where
    /// it was before the switch.
    public mutating func record(_ window: Window) {
        guard let i = windows.firstIndex(where: { $0.window == window.window }) else { return windows.append(window) }
        windows[i].target = window.target
        windows[i].landed = window.landed
    }

    public mutating func recordUnhidden(_ pid: Int32) {
        unhidden.insert(pid)
    }

    public mutating func recordHidden(_ pids: Set<Int32>) {
        hidden.formUnion(pids)
    }

    /// The apps to hide again: not one with a window the user has moved since, which stays.
    public func appsToHide(staying: [LiveWindow]) -> Set<Int32> {
        unhidden.subtracting(staying.map(\.pid))
    }

    /// Names the windows that couldn't go back and why; nil when there are none.
    public static func text(_ results: [(name: String, result: RestoreOutcome.Result)]) -> String? {
        func note(_ kinds: [RestoreOutcome.Result], _ text: (String) -> String) -> String? {
            let names = results.filter { kinds.contains($0.result) }.map(\.name)
            return names.isEmpty ? nil : text(names.joined(separator: localizedNameSeparator))
        }
        let notes = [
            note([.elsewhere]) { L("\($0) on another desktop") },
            note([.missing]) { L("\($0) closed") },
            note([.fullScreen]) { L("\($0) in full screen") },
            note([.inaccessible, .failed]) { L("couldn't place \($0)") },
        ].compactMap { $0 }
        return notes.isEmpty ? nil : L("Undo: \(notes.joined(separator: L("; ")))")
    }
}
