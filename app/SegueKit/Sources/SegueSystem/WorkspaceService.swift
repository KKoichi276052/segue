import AppKit
import os
import SegueCore

/// Saves the windows you can see on one display and the current Space as a workspace, and
/// brings one back onto a display: launches apps that aren't
/// running, waits for their windows, matches windows to slots, unminimizes, sets the saved
/// frames, then focuses in saved order, frontmost last. A workspace is one screen.
@MainActor
public final class WorkspaceService {
    private let inventory: WindowInventory
    private let focuser: WindowFocuser
    /// The restore under way.
    private struct Active {
        var run: RestoreRun
        let token = Token()
        let screen: NSScreen
        let fittedFrom: String?
        let completion: @MainActor (RestoreOutcome) -> Void
        var launched: [String] = []
        /// Until then a question about an app opened for this waits: its windows can get their
        /// titles a moment after they open, and make it clear.
        var titlesDue = ContinuousClock.now
        /// What became of the windows sent to their places so far, and where they are.
        var results: [Int: RestoreOutcome.Result] = [:]
        var landed: [Int: (id: WindowID, frame: CGRect)] = [:]
        /// A question is waiting for its answer.
        var isAsking = false
        /// Windows are being sent to their places, or the apps around them hidden; `placed` or
        /// `finish` comes next.
        var isPlacing = false
        /// Undoes this restore, once the windows on their way have been recorded.
        var undo: (@MainActor () -> Void)?
    }

    /// Tells one restore from the next, so what's left of a stopped one does nothing.
    private final class Token: Sendable {
        private let stopped = OSAllocatedUnfairLock(initialState: false)
        var isStopped: Bool { stopped.withLock { $0 } }
        func stop() { stopped.withLock { $0 = true } }
    }

    private var active: Active?
    private var last = LastSwitch()
    /// The workspace being brought back; another isn't started until it's done.
    public var restoring: Int? { active?.run.workspace.number }
    /// Reachable window counts the active restore is waiting for, by bundle ID.
    private var restoreNeeded: [String: Int] = [:]
    /// What a restore is waiting for, for a status line.
    public var onProgress: ((String) -> Void)?
    /// A window is about to be focused, which brings its app forward.
    public var onFocusWillChange: (() -> Void)?
    /// Several windows could fill a slot, and the ones that are clear are back in place: the
    /// owner asks, then calls `choose`, `skip` or `skipAll`. Also called when the question or
    /// its windows change. Nil when there's no question any more.
    public var onQuestion: ((RestoreRun?, NSScreen) -> Void)?
    /// The window to remember for a slot of a workspace: it was chosen, or has the slot's title.
    public var onRecognized: ((LiveWindow, Workspace.Slot, Int) -> Void)?
    /// The one app a workspace switch may hide (`OtherApps`), so a test never hides yours.
    public var hidesOnly: String?
    /// Apps with a window in a drawer.
    public var appsInDrawers: () -> Set<pid_t> = { [] }
    /// The apps hidden around a workspace that nothing has shown since.
    private var hiddenApps: Set<pid_t> = []
    private var observers: [NSObjectProtocol] = []

    public init(inventory: WindowInventory, focuser: WindowFocuser) {
        self.inventory = inventory
        self.focuser = focuser
        observers = [NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didTerminateApplicationNotification].map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
                MainActor.assumeIsolated { _ = self?.hiddenApps.remove(pid) }
            }
        }
    }

    isolated deinit {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    // MARK: Saving

    /// The standard windows on `screen` and the current Space, front to back as the Window
    /// Server stacks them, split into the ones you can see (at least half uncovered) and the
    /// covered ones. A window is on the display that holds its center. Frames come from the
    /// Window Server: the inventory isn't refreshed when a window only moves or resizes, so
    /// its frames can be stale.
    public func screenWindows(on screen: NSScreen) -> (visible: [(window: WindowInfo, frame: CGRect)], covered: [WindowInfo]) {
        let own = ProcessInfo.processInfo.processIdentifier
        let candidates = Dictionary(
            inventory.snapshot.windows.filter { $0.kind == .onScreen && $0.pid != own && $0.bundleID != nil }.map { ($0.id, $0) },
            uniquingKeysWith: { a, _ in a })
        let displays = NSScreen.screens.map(DisplayArea.frameInAX)
        let here = displays.firstIndex(of: DisplayArea.frameInAX(screen))
        let stacked = WindowServer.list(onScreenOnly: true)
            .filter { here != nil && DisplayPick.display(of: $0.bounds, among: displays) == here }
            .compactMap { s in candidates[s.id].map { (window: $0, frame: s.bounds) } }
        let visible = Visibility.visible(stacked.map(\.frame))
        return (zip(stacked, visible).filter(\.1).map(\.0), zip(stacked, visible).filter { !$0.1 }.map(\.0.window))
    }

    /// The windows you can see on `screen` and the current Space, front to back, as workspace N.
    public func capture(number: Int, on screen: NSScreen) -> Workspace {
        let slots: [Workspace.Slot] = screenWindows(on: screen).visible.compactMap { w, frame in
            guard let bundleID = w.bundleID, let app = NSRunningApplication(processIdentifier: w.pid), let url = app.bundleURL
            else { return nil }
            return Workspace.Slot(bundleID: bundleID, appPath: url.path, appName: w.appName, title: w.title,
                                  unitFrame: UnitFrame.fraction(of: frame, in: DisplayArea.visibleArea(screen)),
                                  display: screen.localizedName, window: LiveWindow(id: w.id, pid: w.pid))
        }
        return Workspace(number: number, slots: slots, savedAt: Date(), display: Self.displayKey(screen))
    }

    /// How workspaces tell this display apart from others.
    public static func displayKey(_ screen: NSScreen) -> DisplayKey {
        DisplayKey(name: screen.localizedName, size: screen.frame.size)
    }

    // MARK: Bringing back

    /// Brings the workspace back onto `screen`: the layout saved on that display, or, when it
    /// has none, the most recently saved one fitted to it. Returns false when it didn't start:
    /// another is still being brought back, or this one has no windows. `completion` gets what
    /// became of its windows once they're placed and focused.
    public func restore(_ saved: Workspace, on screen: NSScreen, completion: @escaping @MainActor (RestoreOutcome) -> Void) -> Bool {
        let (workspace, exact) = saved.narrowed(to: Self.displayKey(screen))
        guard restoring == nil, !workspace.slots.isEmpty else { return false }
        let fittedFrom = exact ? nil : workspace.layouts[0].display.name
        let started = Active(run: RestoreRun(workspace), screen: screen, fittedFrom: fittedFrom, completion: completion)
        let token = started.token
        active = started
        last.start(focused: LiveWindow(inventory.snapshot.focusedID, in: inventory.snapshot.windows), displays: DisplayArea.all.map(\.frame))
        var launched: [String] = []
        /// Reopened apps, topped up with New Window once their first window is back.
        var reopened: [String: pid_t] = [:]
        // Every window, including other desktops: an app with windows elsewhere isn't reopened
        // and gets no new windows (one desktop is assumed; those slots are left alone).
        let present = inventory.snapshot.windows
        let slotCounts = Dictionary(grouping: workspace.slots, by: \.bundleID).mapValues(\.count)
        let otherSpaceCounts = Dictionary(grouping: present.filter { $0.kind == .otherSpace }, by: { $0.bundleID ?? "" }).mapValues(\.count)
        // Reachable window counts we're waiting for, excluding slots occupied on another desktop.
        restoreNeeded = [:]
        for slot in uniqueApps(workspace.slots) {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: slot.bundleID)
            let have = present.filter { $0.bundleID == slot.bundleID }.count
            let missing = slotCounts[slot.bundleID, default: 0] - have
            let expectedReachable = max(0, slotCounts[slot.bundleID, default: 0] - otherSpaceCounts[slot.bundleID, default: 0])
            if running.isEmpty {
                open(slot, activates: false)
                if expectedReachable > 0 { restoreNeeded[slot.bundleID] = expectedReachable }
            } else if have == 0 {
                // Running with no windows (closed, not quit): what a Dock click does.
                open(slot, activates: true)
                reopened[slot.bundleID] = running.first?.processIdentifier
                if expectedReachable > 0 { restoreNeeded[slot.bundleID] = expectedReachable }
            } else if missing > 0, let pid = running.first?.processIdentifier {
                let bundleID = slot.bundleID
                if expectedReachable > 0 { restoreNeeded[bundleID] = expectedReachable }
                inventory.onAccessibilityThread { [weak self] in
                    let pressed = Self.pressNewWindow(pid: pid, count: missing)
                    if !pressed { self?.stopWaiting(for: bundleID, token) }
                }
            } else {
                continue
            }
            launched.append(slot.bundleID)
        }
        let deadline = ContinuousClock.now + .seconds(restoreNeeded.isEmpty ? 0 : 10)
        let names = Dictionary(workspace.slots.map { ($0.bundleID, $0.appName) }, uniquingKeysWith: { a, _ in a })
        func poll() {
            guard active?.token === token else { return }
            let windows = self.reachable()
            for (id, pid) in reopened {
                let have = windows.filter { $0.bundleID == id }.count
                guard have > 0 else { continue }
                reopened[id] = nil
                if let count = self.restoreNeeded[id], have < count {
                    let extra = count - have
                    self.inventory.onAccessibilityThread { [weak self] in
                        let pressed = Self.pressNewWindow(pid: pid, count: extra)
                        if !pressed { self?.stopWaiting(for: id, token) }
                    }
                }
            }
            let waiting = self.restoreNeeded.filter { id, count in windows.filter { $0.bundleID == id }.count < count }.keys
            if waiting.isEmpty || ContinuousClock.now >= deadline {
                self.restoreNeeded = [:]
                active?.launched = launched
                active?.titlesDue = .now + .seconds(2)
                settle()
                return
            }
            let waitingNames = waiting.compactMap { names[$0] }.sorted().joined(separator: localizedNameSeparator)
            onProgress?(L("Workspace \(workspace.number): waiting for \(waitingNames)…"))
            inventory.refreshSoon(reason: "workspace launch")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { MainActor.assumeIsolated { poll() } }
        }
        poll()
        return true
    }

    /// The app has no New Window to press, so no more of its windows are coming.
    nonisolated private func stopWaiting(for bundleID: String, _ token: Token) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if self.active?.token === token { self.restoreNeeded[bundleID] = nil }
            }
        }
    }

    /// Launches the app, or reopens it when it's running (most apps then open a window).
    private func open(_ slot: Workspace.Slot, activates: Bool) {
        AppLaunch.open(appPath: slot.appPath, bundleID: slot.bundleID, appName: slot.appName,
                       activates: activates, context: "workspace")
    }

    /// Presses the app's ⌘N item `count` times when it makes a window; false when there's none.
    /// On the Accessibility thread.
    nonisolated private static func pressNewWindow(pid: pid_t, count: Int) -> Bool {
        guard count > 0, let item = newWindowMenuItem(pid: pid) else { return false }
        for _ in 0..<count { _ = AX.perform(item, kAXPressAction) }
        return true
    }

    nonisolated(unsafe) private static let menuItemAttributes = [
        kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute, kAXTitleAttribute, kAXEnabledAttribute,
    ] as [CFString]

    /// The app's ⌘N menu item when it makes a window ("New Window"; not Zed's "New" file or
    /// ChatGPT's "New Chat"), found by its shortcut and checked by its title. Stricter than the
    /// launcher's New Window (`AppMenu`): a restore only fills in windows ⌘N would have made, so
    /// an app whose ⌘N isn't a window (VS Code, Terminal's profiles) gets none.
    nonisolated private static func newWindowMenuItem(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        guard let bar: AXUIElement = AX.attribute(app, kAXMenuBarAttribute),
              let tops: [AXUIElement] = AX.attribute(bar, kAXChildrenAttribute) else { return nil }
        for top in tops.dropFirst() {
            guard let menu = (AX.attribute(top, kAXChildrenAttribute) as [AXUIElement]?)?.first,
                  let items: [AXUIElement] = AX.attribute(menu, kAXChildrenAttribute) else { continue }
            for item in items {
                var values: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(item, menuItemAttributes as CFArray,
                                                             AXCopyMultipleAttributeOptions(), &values) == .success,
                      let list = values as? [Any], list.count >= 4
                else { continue }
                let char = list[0] as? String
                let modifiers = list[1] as? Int
                let title = (list[2] as? String)?.lowercased() ?? ""
                let enabled = (list[3] as? Bool) == true
                if char == "N", modifiers == 0, enabled,
                   ["window", "ウインドウ", "ウィンドウ"].contains(where: title.contains) { return item }
            }
        }
        return nil
    }

    /// Windows Accessibility can move: on this Space, minimized, or in a hidden app, with a known element.
    private func reachable() -> [WindowInfo] {
        inventory.snapshot.windows.filter { $0.kind != .otherSpace && $0.hasAccessibilityElement }
    }

    private func uniqueApps(_ slots: [Workspace.Slot]) -> [Workspace.Slot] {
        var seen = Set<String>()
        return slots.filter { seen.insert($0.bundleID).inserted }
    }

    /// Places the windows that are clear, then asks about the next slot that isn't, or finishes.
    private func settle() {
        guard active != nil else { return }
        active?.isAsking = false
        let windows = inventory.snapshot.windows
        let matches = active?.run.settle(windows) ?? [:]
        if let workspace = active?.run.workspace {
            for (i, window) in workspace.recognized(matches, in: windows) { onRecognized?(window, workspace.slots[i], workspace.number) }
        }
        if matches.isEmpty { askOrFinish() } else { place(matches, windows: windows) }
    }

    private func askOrFinish() {
        // Windows can close or open while the clear ones are sent to their places.
        if active?.run.question != nil, active?.run.refresh(inventory.snapshot.windows) == false { return settle() }
        guard let active else { return }
        if let question = active.run.question, let onQuestion {
            if ContinuousClock.now < active.titlesDue, active.launched.contains(active.run.workspace.slots[question.slot].bundleID) {
                inventory.refreshSoon(reason: "workspace titles")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    if self?.active?.token === active.token { self?.settle() }
                }
                return
            }
            self.active?.isAsking = true
            onQuestion(active.run, active.screen)
            return
        }
        hideOtherApps()
    }

    private func finish() {
        guard let active else { return }
        self.active = nil
        var results = active.results
        for i in active.run.elsewhere { results[i] = .elsewhere }
        for i in active.run.notChosen { results[i] = .notChosen }
        let outcome = RestoreOutcome(active.run.workspace, results: results, fittedFrom: active.fittedFrom)
        let unresolved = outcome.slots.filter { $0.result != .placed }.map { "\($0.appName) \($0.result)" }.joined(separator: ", ")
        Log.app.notice("""
            workspace \(outcome.number): \(outcome.slots.filter { $0.result == .placed }.count)/\(outcome.slots.count) windows placed\
            \(active.launched.isEmpty ? "" : ", opened windows in \(active.launched.count) app(s)", privacy: .public)\
            \(unresolved.isEmpty ? "" : "; not placed: \(unresolved)", privacy: .public)
            """)
        active.completion(outcome)
    }

    // MARK: Hiding other apps

    /// Hides the apps that show around the workspace, then finishes.
    private func hideOtherApps() {
        guard let active else { return }
        self.active?.isPlacing = true
        let token = active.token, workspace = active.run.workspace, only = hidesOnly
        let placed = Set(active.results.filter { $0.value == .placed }.compactMap { active.landed[$0.key]?.id })
        let display = DisplayArea.frameInAX(active.screen), displays = DisplayArea.all.map(\.frame)
        let windows = inventory.snapshot.windows, inDrawers = appsInDrawers()
        // After the windows' focusing, queued there before this.
        inventory.onAccessibilityThread { [weak self] in
            let apps = OtherApps.toHide(around: workspace, placed: placed, windows: windows, onScreen: WindowServer.list(onScreenOnly: true),
                                        inDrawers: inDrawers, display: display, among: displays, only: only)
            let hidden = apps.filter { pid in
                let app = AXUIElementCreateApplication(pid)
                guard !token.isStopped, let open: [AXUIElement] = AX.attribute(app, kAXWindowsAttribute),
                      !open.contains(where: Self.keepsAppShown) else { return false }
                return AX.setBool(app, kAXHiddenAttribute, true) == .success
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.hid(hidden) } }
        }
    }

    /// A dialog would be out of sight while its app waits for an answer (and one attached to a
    /// window stays on screen without it, checked on macOS 27.3.1).
    nonisolated private static func keepsAppShown(_ window: AXUIElement) -> Bool {
        AX.isFullScreen(window) || AX.attribute(window, kAXSubroleAttribute) == kAXDialogSubrole
    }

    private func hid(_ apps: Set<pid_t>) {
        active?.isPlacing = false
        hiddenApps.formUnion(apps)
        last.undo?.recordHidden(apps)
        if !apps.isEmpty { Log.app.notice("workspace: hid \(apps.count) other app(s)") }
        if let undo = active?.undo {
            active = nil
            return undo()
        }
        finish()
    }

    /// Shows the apps hidden around a workspace that are still hidden, for quitting: returns
    /// once they've been asked to.
    public func showHiddenApps() {
        guard !hiddenApps.isEmpty else { return }
        let apps = hiddenApps
        hiddenApps = []
        inventory.onAccessibilityThreadAndWait {
            for pid in apps { AX.setBool(AXUIElementCreateApplication(pid), kAXHiddenAttribute, false) }
        }
    }

    // MARK: Answering

    /// The window for the slot asked about.
    public func choose(_ id: WindowID) {
        guard var active, active.isAsking, let slot = active.run.question?.slot,
              let window = LiveWindow(id, in: inventory.snapshot.windows), active.run.choose(id) else { return }
        self.active = active
        onRecognized?(window, active.run.workspace.slots[slot], active.run.workspace.number)
        settle()
    }

    /// Leaves the slot asked about, and its windows, alone.
    public func skip() {
        guard active?.isAsking == true else { return }
        active?.run.skip()
        settle()
    }

    public func skipAll() {
        guard active?.isAsking == true else { return }
        active?.run.skipAll()
        settle()
    }

    /// The windows changed while a question waits: a closed one can't be chosen any more.
    public func refreshQuestion() {
        guard active?.isAsking == true, let screen = active?.screen else { return }
        if active?.run.refresh(inventory.snapshot.windows) == true {
            onQuestion?(active?.run, screen)
        } else {
            onQuestion?(nil, screen)
            settle()
        }
    }

    // MARK: Placing

    /// Sends the windows in `matches` (by slot) to their places, fitted around the ones already
    /// there, and focuses every one that's back.
    private func place(_ matches: [Int: WindowID], windows: [WindowInfo]) {
        guard let active else { return }
        let workspace = active.run.workspace
        // The display may have gone while apps launched.
        guard let target = NSScreen.screens.first(where: { DisplayArea.frameInAX($0) == DisplayArea.frameInAX(active.screen) })
            ?? NSScreen.screens.first
        else {
            for i in matches.keys { self.active?.results[i] = .failed }
            self.active?.run.skipAll()
            return askOrFinish()
        }
        let byID = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let area = DisplayArea.visibleArea(target)
        // The ones placed before a question, unless they were closed, put away or taken to
        // another desktop meanwhile.
        let before = active.landed.filter { byID[$0.value.id]?.kind == .onScreen }
        let slots = (Array(matches.keys) + before.keys).sorted()
        let ids = slots.compactMap { matches[$0] ?? before[$0]?.id }
        let pids = ids.map { byID[$0]?.pid }
        let wanted = slots.map { UnitFrame.frame(workspace.slots[$0].unitFrame, in: area) }
        for id in ids where byID[id]?.isAppHidden == true {
            if let pid = byID[id]?.pid {
                last.undo?.recordUnhidden(pid)
                inventory.unhideApp(pid)
            }
        }
        self.active?.isPlacing = true
        let token = active.token
        let names = ids.map { byID[$0].map(Self.name) ?? "" }
        let number = workspace.number
        let earlier = slots.map { before[$0]?.frame }
        let start = ContinuousClock.now
        let report: @Sendable (WindowBatch, [CGRect]) -> Void = { [weak self] batch, targets in
            let results = ids.indices.map { i -> RestoreOutcome.Result? in
                // An earlier window that was left alone keeps what it had.
                if earlier[i] != nil, batch.frames[i] == nil { return nil }
                return batch.isFullScreen[i] ? .fullScreen : .landing(batch.frames[i], at: targets[i])
            }
            let frames = Array(batch.frames)
            let moved = ids.indices.compactMap { i -> SwitchUndo.Window? in
                guard let before = batch.before[i], let pid = pids[i] else { return nil }
                return .init(window: LiveWindow(id: ids[i], pid: pid), name: names[i], frame: before.frame,
                             wasMinimized: before.isMinimized, target: targets[i], landed: frames[i])
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.placed(slots, ids, results, frames, moved) } }
        }
        inventory.withElements(ids) { [inventory] known in
            let batch = WindowBatch(ids: ids, pids: pids, elements: known, isStopped: { token.isStopped })
            batch.place(wanted, earlier: earlier)
            // A window that wouldn't shrink to its frame (an app's minimum size, on a smaller
            // display than it was saved on) keeps its edge and its neighbors give way. One that
            // wasn't moved (full screen, or not answering) says nothing about its least size.
            let fitted = LayoutFit.adjust(wanted: wanted, actual: batch.frames(or: wanted), area: area)
            let refitted = batch.move(from: wanted, to: fitted)
            if refitted > 0 { Log.app.notice("workspace \(number): \(refitted) window(s) refitted around a minimum size") }
            Log.app.notice("workspace \(number): sent \(matches.count) window(s) to their places in \(fmt((ContinuousClock.now - start).milliseconds, 0), privacy: .public) ms")

            // Giving way can show a neighbor's own minimum size: corrected once, when that
            // clears the overlap or brings a window back onto the display.
            let correction: @Sendable () -> [CGRect]? = {
                refitted == 0 ? nil : LayoutFit.correction(wanted: wanted, fitted: fitted, actual: batch.frames(or: fitted), area: area)
            }
            let missed = ids.indices.contains { i in batch.frames[i].map { RestoreOutcome.Result.landing($0, at: fitted[i]) } == .failed }
            guard missed || correction() != nil else { return report(batch, fitted) }
            batch.readAgain(inventory) {
                guard let corrected = correction(), batch.move(from: fitted, to: corrected) > 0 else { return report(batch, fitted) }
                Log.app.notice("workspace \(number): corrected once around another minimum size")
                batch.readAgain(inventory) { report(batch, corrected) }
            }
        }
    }

    /// Records where windows landed and focuses the ones in place, back to front, so the
    /// frontmost saved window ends up in front.
    private func placed(_ slots: [Int], _ ids: [WindowID], _ results: [RestoreOutcome.Result?], _ frames: [CGRect?],
                        _ moved: [SwitchUndo.Window]) {
        guard let token = active?.token else { return }
        active?.isPlacing = false
        for window in moved { last.undo?.record(window) }
        if let undo = active?.undo {
            active = nil
            return undo()
        }
        for (i, slot) in slots.enumerated() {
            if let result = results[i] { active?.results[slot] = result }
            active?.landed[slot] = frames[i].map { (ids[i], $0) }
        }
        let byID = Dictionary(inventory.snapshot.windows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let order = zip(ids, results).filter { $0.1 == .placed }.reversed().compactMap { byID[$0.0] }
        if let front = order.last { last.undo?.front = front.id }
        for (i, window) in order.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(i + 1)) { [weak self] in
                guard let self, active?.token === token else { return }
                onFocusWillChange?()
                focuser.focus(window)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(order.count + 1)) { [weak self] in
            if self?.active?.token === token { self?.askOrFinish() }
        }
    }

    // MARK: Undoing

    /// The last switch can be undone, or one still under way stopped.
    public var canUndo: Bool { active.map { !$0.token.isStopped } ?? last.canUndo }

    public func displaysChanged() {
        last.displaysChanged(to: DisplayArea.all.map(\.frame))
    }

    /// Puts the windows the last switch moved back where they were, stopping the switch first if
    /// it's still under way. `completion` gets the window that had the keyboard, if it's still
    /// open, and what to say about windows that couldn't go back.
    public func undo(completion: @escaping @MainActor (_ focused: WindowID?, _ note: String?) -> Void) {
        guard canUndo else { return }
        if let active {
            Log.app.notice("workspace \(active.run.workspace.number): stopped by undo")
            active.token.stop()
            if active.isAsking { onQuestion?(nil, active.screen) }
            if active.isPlacing {
                self.active?.undo = { [weak self] in self?.putBack(completion) }
                return
            }
            self.active = nil
        }
        putBack(completion)
    }

    private func putBack(_ completion: @escaping @MainActor (WindowID?, String?) -> Void) {
        // Nil when the displays changed during the switch.
        guard let undo = last.take() else { return completion(nil, nil) }
        for pid in undo.hidden.intersection(hiddenApps) { inventory.unhideApp(pid) }
        let windows = Dictionary(inventory.snapshot.windows.map { (LiveWindow(id: $0.id, pid: $0.pid), $0) }, uniquingKeysWith: { a, _ in a })
        // A title can have changed since.
        let changed = undo.changed.map { moved in
            var moved = moved
            if let open = windows[moved.window] { moved.name = Self.name(open) }
            return moved
        }
        let unreachable = changed.map { moved -> SwitchUndo.Now? in
            guard let open = windows[moved.window] else { return .closed }
            return open.kind == .otherSpace ? .elsewhere : nil
        }
        let ids = changed.map(\.window.id)
        let pids = changed.map { Optional($0.window.pid) }
        inventory.withElements(ids) { [weak self, inventory] known in
            let batch = WindowBatch(ids: ids, pids: pids, elements: known)
            let fates = batch.putBack(changed, unreachable: unreachable)
            let report: @Sendable () -> Void = {
                let results = changed.indices.map { i -> SwitchUndo.Fate in
                    guard fates[i] == .goesBack else { return fates[i] }
                    let result = RestoreOutcome.Result.landing(batch.frames[i], at: changed[i].frame)
                    return result == .placed ? .goesBack : .cant(result)
                }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.wentBack(undo, changed, results, completion) } }
            }
            let missed = changed.indices.contains { i in
                fates[i] == .goesBack && RestoreOutcome.Result.landing(batch.frames[i], at: changed[i].frame) != .placed
            }
            if missed { batch.readAgain(inventory, report) } else { report() }
        }
    }

    private func wentBack(_ undo: SwitchUndo, _ windows: [SwitchUndo.Window], _ fates: [SwitchUndo.Fate],
                          _ completion: @MainActor (WindowID?, String?) -> Void) {
        let staying = zip(windows, fates).filter { $0.1 == .stays }.map(\.0.window)
        let failed = zip(windows, fates).compactMap { window, fate -> (name: String, result: RestoreOutcome.Result)? in
            if case .cant(let result) = fate { (window.name, result) } else { nil }
        }
        Log.app.notice("undo: \(windows.count - staying.count - failed.count)/\(windows.count) windows put back, \(staying.count) moved since")
        let note = SwitchUndo.text(failed)
        // Another switch started meanwhile: the apps it shows and the keyboard are its own.
        guard active == nil else { return completion(nil, note) }
        for pid in undo.appsToHide(staying: staying) { _ = NSRunningApplication(processIdentifier: pid)?.hide() }
        completion(LiveWindow(undo.focused?.id, in: inventory.snapshot.windows) == undo.focused ? undo.focused?.id : nil, note)
    }

    private static func name(_ window: WindowInfo) -> String {
        window.title.isEmpty ? window.appName : window.title
    }

    // MARK: Displays

    /// A display's visible area (below the menu bar, beside the Dock) in Accessibility
    /// coordinates: origin at the top left of the primary display, y down.
    public static func visibleArea(_ screen: NSScreen) -> CGRect {
        DisplayArea.visibleArea(screen)
    }

    /// A display's whole frame in Accessibility coordinates.
    static func frameInAX(_ screen: NSScreen) -> CGRect {
        DisplayArea.frameInAX(screen)
    }
}

/// The windows of one placement, used on the Accessibility thread. Distinct apps move side by
/// side, each writing only its own windows' entries; windows of one app go one after another.
private final class WindowBatch: @unchecked Sendable {
    private let ids: [WindowID]
    private let pids: [pid_t?]
    /// Indices by app.
    private let groups: [[Int]]
    private let elements: UnsafeMutableBufferPointer<AXUIElement?>
    /// Where each window is; nil when it wasn't moved or can't be read.
    let frames: UnsafeMutableBufferPointer<CGRect?>
    let isFullScreen: UnsafeMutableBufferPointer<Bool>
    /// What each window sent to its place was like just before; nil when it wasn't sent.
    let before: UnsafeMutableBufferPointer<(frame: CGRect, isMinimized: Bool)?>
    /// Once true, the windows that haven't been moved yet are left alone.
    private let isStopped: @Sendable () -> Bool

    init(ids: [WindowID], pids: [pid_t?], elements known: [AXUIElement?], isStopped: @escaping @Sendable () -> Bool = { false }) {
        self.ids = ids
        self.pids = pids
        self.isStopped = isStopped
        groups = Array(Dictionary(grouping: ids.indices, by: { pids[$0] }).values)
        elements = .allocate(capacity: ids.count)
        _ = elements.initialize(from: known)
        frames = .allocate(capacity: ids.count)
        frames.initialize(repeating: nil)
        isFullScreen = .allocate(capacity: ids.count)
        isFullScreen.initialize(repeating: false)
        before = .allocate(capacity: ids.count)
        before.initialize(repeating: nil)
    }

    deinit {
        elements.deinitialize().deallocate()
        frames.deinitialize().deallocate()
        isFullScreen.deinitialize().deallocate()
        before.deinitialize().deallocate()
    }

    func frames(or other: [CGRect]) -> [CGRect] {
        zip(frames, other).map { $0 ?? $1 }
    }

    /// Sends every window to its frame, except the ones placed `earlier`: those are only read,
    /// and one moved since stays where the user put it.
    func place(_ wanted: [CGRect], earlier: [CGRect?]) {
        side(by: groups) { [self] i in
            guard let element = element(i) else { return }
            if let frame = earlier[i] {
                frames[i] = AX.frame(element).flatMap { $0.isClose(to: frame, tolerance: 2) ? $0 : nil }
                before[i] = frames[i].map { ($0, false) }
                return
            }
            let info = AX.frameAndFullScreen(element)
            if info?.isFullScreen == true || (info == nil && AX.isFullScreen(element)) {
                isFullScreen[i] = true
                return
            }
            let isMinimized = AX.attribute(element, kAXMinimizedAttribute) == true
            if isMinimized,
               AX.setBool(element, kAXMinimizedAttribute, false) != .success,
               AX.attribute(element, kAXMinimizedAttribute) == true { return }
            before[i] = info.map { ($0.frame, isMinimized) }
            AX.setFrame(element, wanted[i], currentFrame: info?.frame)
            frames[i] = AX.frame(element)
        }
    }

    /// Puts back the windows of an undone switch that can go back and that the user hasn't moved
    /// since; returns what was decided for each. `unreachable` ones aren't looked at.
    func putBack(_ windows: [SwitchUndo.Window], unreachable: [SwitchUndo.Now?]) -> [SwitchUndo.Fate] {
        let fates = UnsafeMutableBufferPointer<SwitchUndo.Fate>.allocate(capacity: windows.count)
        fates.initialize(repeating: .stays)
        defer { fates.deinitialize().deallocate() }
        nonisolated(unsafe) let decided = fates
        side(by: groups) { [self] i in
            let element = unreachable[i] == nil ? element(i) : nil
            let info = element.flatMap(AX.frameAndFullScreen)
            let now: SwitchUndo.Now = unreachable[i] ?? info.map { info in
                info.isFullScreen ? .fullScreen
                    : .at(info.frame, isMinimized: element.flatMap { AX.attribute($0, kAXMinimizedAttribute) } == true)
            } ?? .unreadable
            decided[i] = windows[i].fate(now)
            guard decided[i] == .goesBack, let element else { return }
            AX.setFrame(element, windows[i].frame, currentFrame: info?.frame)
            frames[i] = AX.frame(element)
            if windows[i].wasMinimized { AX.setBool(element, kAXMinimizedAttribute, true) }
        }
        return Array(fates)
    }

    /// Moves the windows whose target changed and that aren't there yet; returns how many.
    /// One that couldn't be placed isn't touched.
    func move(from: [CGRect], to: [CGRect]) -> Int {
        let moving = groups.map { group in
            group.filter { i in
                frames[i].map { !to[i].isClose(to: from[i], tolerance: 1) && !to[i].isClose(to: $0, tolerance: 1) } ?? false
            }
        }.filter { !$0.isEmpty }
        side(by: moving) { [self] i in
            guard let element = elements[i] else { return }
            AX.setFrame(element, to[i], currentFrame: frames[i])
            frames[i] = AX.frame(element)
        }
        return moving.joined().count
    }

    func readFrames() {
        for i in ids.indices where frames[i] != nil { frames[i] = elements[i].flatMap { AX.frame($0) } }
    }

    /// Some apps report their old frame for a moment after a move: looks again shortly, without
    /// holding up the Accessibility thread meanwhile, then runs `body` there.
    func readAgain(_ inventory: WindowInventory, _ body: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.1) {
            inventory.onAccessibilityThread { [self] in
                readFrames()
                body()
            }
        }
    }

    private func element(_ i: Int) -> AXUIElement? {
        elements[i] = elements[i] ?? pids[i].flatMap { AX.windowElement(id: ids[i], pid: $0) }
        return elements[i]
    }

    private func side(by groups: [[Int]], _ body: @escaping @Sendable (Int) -> Void) {
        DispatchQueue.concurrentPerform(iterations: groups.count) { [isStopped] group in
            for i in groups[group] where !isStopped() { body(i) }
        }
    }
}
