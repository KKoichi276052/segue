import AppKit
import ApplicationServices
import SegueCore

/// After the focused window closes and leaves its app frontmost with no window, focuses the
/// frontmost window on any display. The inventory notices the close;
/// this waits for things to settle, looks again from fresh state, and lets
/// `FocusAfterClose.decide` choose. Off unless turned on.
@MainActor
public final class FocusBehindOnClose {
    /// How long a close settles before Segue looks again, so the app's own focus, a save sheet
    /// or a replacement window come first. 50 ms already felt slow.
    public static let settleDelay: TimeInterval = 0.025
    /// How long a close made while one of Segue's panels is open waits for it to close.
    static let busyWait: TimeInterval = 30

    public var isEnabled = false
    /// One of Segue's panels is open (a ⌘ Tab hold, the launcher, snap assist): the check
    /// waits until it closes, and keys pressed in it don't count.
    public var isBusy: () -> Bool = { false }
    /// Windows never chosen: stashed ones.
    public var excludedIDs: () -> Set<WindowID> = { [] }

    private let inventory: WindowInventory
    private let focuser: WindowFocuser
    private var spaceChanges = 0
    /// Bumped by each close, so an earlier one still waiting gives way.
    private var generation = 0
    private var token: NSObjectProtocol?

    public init(inventory: WindowInventory, focuser: WindowFocuser) {
        self.inventory = inventory
        self.focuser = focuser
    }

    public func start() {
        guard token == nil else { return }
        inventory.onFocusedWindowClosed = { [weak self] closed in self?.closed(closed) }
        token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceChanges += 1 }
        }
    }

    private func closed(_ closed: FocusAfterClose.Closed) {
        guard isEnabled else { return }
        generation += 1
        waitForPanels(closed, generation: generation, since: Date())
    }

    private func waitForPanels(_ closed: FocusAfterClose.Closed, generation: Int, since: Date) {
        guard generation == self.generation else { return }
        if isBusy() {
            guard Date().timeIntervalSince(since) < Self.busyWait else {
                return Log.focus.info("after closing \(closed.id): left alone, a Segue panel stayed open")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.waitForPanels(closed, generation: generation, since: since)
            }
            return
        }
        let start = Date()
        let spaces = spaceChanges
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay) { [weak self] in
            self?.settle(closed, generation: generation, start: start, spaces: spaces)
        }
    }

    private func settle(_ closed: FocusAfterClose.Closed, generation: Int, start: Date, spaces: Int) {
        guard generation == self.generation, isEnabled else { return }
        let app = NSRunningApplication(processIdentifier: closed.pid)
        var state = FocusAfterClose.State(frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        state.appRunning = app.map { !$0.isTerminated } ?? false
        state.appHidden = app?.isHidden ?? false
        state.inputSinceClose = Self.input(within: Date().timeIntervalSince(start))
        state.spaceChanged = spaceChanges != spaces
        state.excluded = excludedIDs()
        let partial = state
        inventory.withWindowsFrontToBack { [weak self] inFront in
            var state = partial
            state.inFront = inFront
            let usable = Self.usableWindows(pid: closed.pid)
            // Unreadable: leave it, rather than guess.
            state.appUsableWindows = usable?.count ?? 1
            var focusedNote = "none"
            if let pid = state.frontmostPID,
               let focused: AXUIElement = AX.attribute(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute) {
                let subrole: String? = AX.attribute(focused, kAXSubroleAttribute)
                focusedNote = subrole ?? "?"
                // Only one of its own windows counts: Finder reports a focused window with its
                // last window closed (checked 2026-12-06), one its window list doesn't have.
                state.frontmostHasFocusedWindow = pid != closed.pid
                    || usable?.contains { CFEqual($0.element, focused) } ?? true
            }
            let note = "app windows: \(usable.map { $0.map(\.record.subrole).map { $0 ?? "?" }.joined(separator: ", ") } ?? "unreadable"); focused: \(focusedNote)"
            let decided = state
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.act(closed, decided, note: note) }
            }
        }
    }

    private func act(_ closed: FocusAfterClose.Closed, _ state: FocusAfterClose.State, note: String) {
        switch FocusAfterClose.decide(closed, state) {
        case .leave(let reason):
            Log.focus.info("after closing \(closed.id) of pid \(closed.pid): left alone, \(reason.rawValue, privacy: .public) (\(note, privacy: .public))")
        case .focus(let id):
            guard let window = state.inFront.first(where: { $0.id == id }) else { return }
            Log.focus.info("after closing \(closed.id) of pid \(closed.pid): focusing \(id) of \(window.appName, privacy: .public)")
            focuser.focusVisible(window)
        }
    }

    /// A key press or click in the last `seconds`.
    static func input(within seconds: TimeInterval) -> Bool {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        return types.contains { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < seconds }
    }

    /// The app's windows on screen on any display's current Space, not minimized; nil when
    /// Accessibility couldn't read them. Call on the Accessibility thread.
    nonisolated static func usableWindows(pid: Int32) -> [(record: AXWindowRecord, element: AXUIElement)]? {
        guard let windows = WindowInventory.readWindows(pid: pid) else { return nil }
        let side = WindowMerger.minimumSide
        return windows.filter { window in
            let record = window.record
            return !record.isMinimized && (record.role ?? "AXWindow") == "AXWindow"
                && record.subrole.map(WindowMerger.userSubroles.contains) ?? true
                && record.frame.map { $0.width >= side && $0.height >= side } ?? false
        }
    }
}
