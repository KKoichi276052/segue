import AppKit
import ApplicationServices
import SegueCore

/// Stashed windows: an edge's hotkey stashes the focused
/// window on that edge of its display (the launcher stashes its selected row), then shows and
/// hides it, sliding in from the edge and back out. A hidden window hides its app when that
/// app shows no other window or panel (keeping it out of Mission Control), and otherwise waits
/// almost wholly off screen in a bottom corner. When another app comes forward, a showing
/// window slides away.
///
/// Edges are saved to a file, like workspaces: with no window on it (after a launch, or once
/// it's closed) an edge's key finds the app's window, or opens the app, and slides it in. The
/// edges' windows are kept in a second file, so after a relaunch the same windows go back on
/// their edges (`reattachLast`).
///
/// The slide is an image of the window animated in an overlay (`slide`), so the real window
/// moves only once, before or after it. Without Screen Recording, or with Reduce Motion, the
/// window just moves. Accessibility calls run on the inventory's thread.
@MainActor
public final class WindowStasher {
    /// The windows' Accessibility elements and app-hidden edges; touched only on the
    /// Accessibility thread.
    private final class Elements: @unchecked Sendable {
        var byEdge: [StashEdge: AXUIElement] = [:]
        var appHidden: Set<StashEdge> = []
    }

    public typealias Slide = (_ image: CGImage, _ from: CGRect, _ to: CGRect, _ display: CGRect, _ duration: Double,
                              _ easeIn: Bool, _ done: @escaping @MainActor () -> Void) -> Void

    private let inventory: WindowInventory
    private let focuser: WindowFocuser
    private let elements = Elements()
    public private(set) var board = StashBoard() {
        didSet {
            guard board != oldValue else { return }
            if board.saved != oldValue.saved { persist() }
            if board.windows != oldValue.windows, !keepsWindowsFile { persistWindows() }
            onBoardChange?()
        }
    }
    /// Where the saved edges are kept; nil keeps them in memory only.
    private let storeURL: URL?
    /// Where the edges' windows are kept, beside the edges.
    private var windowsURL: URL? { storeURL?.deletingLastPathComponent().appendingPathComponent("stash-windows.json") }
    /// Set while quitting: the windows go back on screen and off their edges, but the file keeps
    /// them for the next launch.
    private var keepsWindowsFile = false
    private var images: [StashEdge: CGImage] = [:]
    /// Edges with a stash, show or hide under way; more presses wait for it.
    private var busy: Set<StashEdge> = []
    /// In-flight async tasks by edge, cancelled on `releaseAll`.
    private var tasks: [StashEdge: Task<Void, Never>] = [:]
    /// Bumped on `releaseAll` so in-flight callbacks and timers from before a release are ignored.
    private var generation = 0
    /// Hidden edges whose app is hidden (`kAXHiddenAttribute`) rather than parked off screen.
    private var appHidden: Set<StashEdge> = []
    private var observer: NSObjectProtocol?
    private var unhideObserver: NSObjectProtocol?
    private var screensObserver: NSObjectProtocol?
    /// The displays hidden windows were last parked among; when they change, they park again.
    private var parkedAmong: [CGRect] = []
    /// Slide times: in and out alike, fast, so the window is there to type into and gone.
    /// 0.22 s in and 0.18 s out felt slow.
    private let showDuration = 0.15
    private let hideDuration = 0.15
    /// How long before the slide in ends the real window starts moving, so it lands about
    /// when the image does (an Accessibility move takes a few tens of milliseconds).
    private let placeLead = 0.05

    public var onNote: ((String) -> Void)?
    /// A window was stashed, shown, hidden or let go.
    public var onBoardChange: (() -> Void)?
    /// Captures a window's image now, for the slide.
    public var capture: (@MainActor (WindowID, CGSize) async -> CGImage?)?
    public var slide: Slide?
    public var finishSlide: (() -> Void)?
    public var reduceMotion: () -> Bool = { false }

    public init(inventory: WindowInventory, focuser: WindowFocuser? = nil, storeURL: URL? = nil) {
        self.inventory = inventory
        self.focuser = focuser ?? WindowFocuser(inventory: inventory)
        self.storeURL = storeURL
        if let storeURL { board = StashBoard(saved: StashStore.load(storeURL)) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let pid else { return }
                for edge in self.board.shownEdges(notOwnedBy: pid) where !self.busy.contains(edge) { self.hide(edge) }
            }
        }
        unhideObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didUnhideApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let pid else { return }
                self.appUnhid(pid: pid)
            }
        }
        inventory.onWillUnhideApp = { [weak self] pid in self?.willUnhide(pid: pid) }
        screensObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fitToDisplays() }
        }
    }

    isolated deinit {
        for task in tasks.values { task.cancel() }
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        if let unhideObserver { NSWorkspace.shared.notificationCenter.removeObserver(unhideObserver) }
        if let screensObserver { NotificationCenter.default.removeObserver(screensObserver) }
    }

    private static var needsPermission: String {
        let pane = PermissionKind.control.paneName(macOSMajor: PermissionsCoordinator.macOSMajor)
        return L("Drawers need \(pane)")
    }

    private static func edgeName(_ edge: StashEdge) -> String {
        switch edge {
        case .left: L("left")
        case .right: L("right")
        case .top: L("top")
        case .bottom: L("bottom")
        }
    }

    /// An edge's hotkey, or its row in the launcher: stashes the window in front on an empty
    /// edge, shows or hides its window, or brings one when it has none.
    public func use(_ edge: StashEdge) {
        guard !busy.contains(edge) else { return }
        fitToDisplays()
        switch board.command(for: edge) {
        case .stash: stash(edge)
        case .summon: summon(edge)
        case .show: show(edge)
        case .hide: hide(edge)
        }
    }

    /// The edge of a stashed window that's hidden, so choosing it elsewhere can show it.
    public func hiddenEdge(of id: WindowID) -> StashEdge? {
        board.edge(of: id).flatMap { board.entries[$0]?.isShown == false ? $0 : nil }
    }

    /// Stashed windows waiting off screen, which the window switcher leaves out.
    public var hiddenWindowIDs: Set<WindowID> {
        Set(board.entries.values.filter { !$0.isShown }.compactMap(\.windowID))
    }

    private func persist() {
        guard let storeURL else { return }
        do {
            try StashStore.save(board.saved.filter { !$0.value.bundleID.isEmpty }, to: storeURL)
        } catch {
            Log.app.error("stash: couldn't save edges: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func persistWindows() {
        guard let windowsURL else { return }
        do {
            try StashStore.saveWindows(board.windows, to: windowsURL)
        } catch {
            Log.app.error("stash: couldn't save the edges' windows: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The display you're working on: the one with the focused window, else the one with the
    /// pointer, as for the switchers. An edge's window shows there.
    private func workingDisplay(among displays: [DisplayArea]) -> DisplayArea? {
        let snapshot = inventory.snapshot
        let hidden = hiddenWindowIDs
        if let id = snapshot.focusedID, !hidden.contains(id),
           let window = snapshot.windows.first(where: { $0.id == id }), window.isOnScreen,
           let i = DisplayPick.display(of: window.frame, among: displays.map(\.frame)) {
            return displays[i]
        }
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
           let display = displays.first(where: { $0.frame == DisplayArea.frameInAX(screen) }) {
            return display
        }
        return displays.first
    }

    /// A display plugged in, unplugged or rearranged: an edge whose display is gone moves to the
    /// main one, and every hidden window waits again in its display's corner, clear of the
    /// displays there now. Otherwise it would park past a display that's gone, or under one just
    /// plugged in, and partly show.
    private func fitToDisplays() {
        let displays = DisplayArea.all
        let frames = displays.map(\.frame)
        let moved = board.fit(to: displays.map { ($0.frame, $0.visible) })
        for edge in moved {
            if let entry = board.entries[edge] {
                Log.app.notice("stash: \(entry.appName, privacy: .public) on the \(edge.rawValue, privacy: .public) edge moved to another display")
            }
        }
        guard frames != parkedAmong else { return }
        parkedAmong = frames
        let elements = self.elements
        for (edge, entry) in board.entries where entry.windowID != nil && !entry.isShown && !busy.contains(edge) && !appHidden.contains(edge) {
            let others = frames.filter { $0 != entry.display }
            inventory.onAccessibilityThread {
                guard !elements.appHidden.contains(edge), let window = elements.byEdge[edge], let frame = AX.frame(window) else { return }
                AX.move(window, to: StashGeometry.parkedOrigin(size: frame.size, display: entry.display, others: others))
            }
        }
    }

    // MARK: Stash, hide, show

    /// What a stash saves of the window's app.
    private struct Owner: Sendable {
        var pid: pid_t
        var name: String
        var bundleID: String
        var appPath: String
    }

    /// A window read for stashing, on the Accessibility thread.
    private final class Taken: @unchecked Sendable {
        let element: AXUIElement
        let id: WindowID?
        let frame: CGRect
        let title: String

        init(element: AXUIElement, id: WindowID?, frame: CGRect, title: String) {
            self.element = element
            self.id = id
            self.frame = frame
            self.title = title
        }
    }

    /// Stashes the focused window of the app in front on an empty edge.
    private func stash(_ edge: StashEdge) {
        guard AXIsProcessTrusted() else {
            onNote?(Self.needsPermission)
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else {
            onNote?(L("No window to put in the drawer"))
            return
        }
        let owner = Owner(pid: app.processIdentifier, name: app.localizedName ?? L("the app"),
                          bundleID: app.bundleIdentifier ?? "", appPath: app.bundleURL?.path ?? "")
        busy.insert(edge)
        let gen = generation
        inventory.onAccessibilityThread { [weak self] in
            let window: AXUIElement? = AX.attribute(AXUIElementCreateApplication(owner.pid), kAXFocusedWindowAttribute)
            let taken = Self.readForStash(window)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == gen else { return }
                    self.place(taken, of: owner, on: edge, replaceExisting: false)
                }
            }
        }
    }

    /// Stashes a window chosen in the launcher on `edge`, as the edge's key stashes the
    /// one in front. A window already on that edge slides in or out instead. Another window
    /// there comes back where it showed, and the edge is this one's.
    public func stash(_ info: WindowInfo, on edge: StashEdge) {
        guard !busy.contains(edge) else { return }
        fitToDisplays()
        if board.edge(of: info.id) == edge {
            use(edge)
            return
        }
        guard AXIsProcessTrusted() else {
            onNote?(Self.needsPermission)
            return
        }
        guard info.pid != getpid() else { return }
        guard info.kind != .otherSpace else {
            onNote?(L("\(info.appName)'s window is on another desktop; put it in the drawer from there"))
            return
        }
        let app = NSRunningApplication(processIdentifier: info.pid)
        let owner = Owner(pid: info.pid, name: info.appName, bundleID: info.bundleID ?? app?.bundleIdentifier ?? "",
                          appPath: app?.bundleURL?.path ?? "")
        if info.isAppHidden { inventory.unhideApp(info.pid) }
        busy.insert(edge)
        let gen = generation
        let id = info.id, pid = info.pid
        inventory.withElement(id) { [weak self] known in
            let element = known ?? AX.windowElement(id: id, pid: pid)
            if let element, AX.attribute(element, kAXMinimizedAttribute) == true { AX.setBool(element, kAXMinimizedAttribute, false) }
            let taken = Self.readForStash(element)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == gen else { return }
                    self.place(taken, of: owner, on: edge, replaceExisting: true)
                }
            }
        }
    }

    /// Saves an app chosen in the launcher on `edge` when it has no window: another
    /// window there comes back where it showed, then the app opens and its window slides in,
    /// as the key of an edge with no window does.
    public func stash(app slot: Workspace.Slot, on edge: StashEdge) {
        guard !busy.contains(edge) else { return }
        fitToDisplays()
        guard !slot.bundleID.isEmpty else {
            onNote?(L("\(slot.appName) can't go in a drawer"))
            return
        }
        putBack(edge)
        images[edge] = nil
        board.save(slot, on: edge)
        Log.app.notice("stash: \(slot.appName, privacy: .public) saved on the \(edge.rawValue, privacy: .public) edge")
        summon(edge)
    }

    /// Moves an edge's window, or the app it saves, to `edge` (a stash key on its row in the
    /// launcher): anything there comes back where it showed. A hidden window stays
    /// hidden, now on `edge`; a showing one is stashed there as the window in front is. On
    /// its own edge, it slides in or out, as the key does.
    public func move(_ from: StashEdge, to edge: StashEdge) {
        guard from != edge else { return use(edge) }
        guard let entry = board.entries[from], !busy.contains(from), !busy.contains(edge) else { return }
        if entry.isShown, let id = entry.windowID, let info = inventory.snapshot.windows.first(where: { $0.id == id }) {
            return stash(info, on: edge)
        }
        fitToDisplays()
        let replaced = putBack(edge).flatMap { $0.windowID != nil ? $0.appName : nil }
        board.move(from, to: edge)
        images[edge] = images.removeValue(forKey: from)
        if appHidden.remove(from) != nil { appHidden.insert(edge) } else { appHidden.remove(edge) }
        let movedTarget = board.entries[edge]?.shownFrame
        let elements = self.elements
        inventory.onAccessibilityThread {
            elements.byEdge[edge] = elements.byEdge.removeValue(forKey: from)
            if elements.appHidden.remove(from) != nil {
                elements.appHidden.insert(edge)
                if let window = elements.byEdge[edge], let movedTarget { AX.setFrame(window, movedTarget) }
            } else {
                elements.appHidden.remove(edge)
            }
        }
        Log.app.notice("stash: \(entry.appName, privacy: .public) moved from the \(from.rawValue, privacy: .public) edge to the \(edge.rawValue, privacy: .public)")
        if let replaced {
            onNote?(L("\(entry.appName) is in the \(edge.arrow) drawer; \(replaced) is back"))
        } else {
            onNote?(L("\(entry.appName) is in the \(edge.arrow) drawer"))
        }
        // If a shown window wasn't in the latest snapshot yet, slide it away onto its new edge.
        if entry.isShown, entry.windowID != nil { hide(edge) }
    }

    /// On the Accessibility thread: reads the window to stash without mutating `elements`.
    /// Nil when there's no window, it's in full screen, or its frame can't be read.
    private nonisolated static func readForStash(_ window: AXUIElement?) -> Taken? {
        guard let window, !AX.isFullScreen(window), let frame = AX.frame(window) else { return nil }
        let id = PrivateAPI.windowID(of: window)
        let title: String = AX.attribute(window, kAXTitleAttribute) ?? ""
        return Taken(element: window, id: id, frame: frame, title: title)
    }

    /// Puts the window just read on the edge and slides it out. Only evicts an existing window
    /// on `edge` once `taken` is verified, so a failed stash never disturbs the old occupant.
    private func place(_ taken: Taken?, of owner: Owner, on edge: StashEdge, replaceExisting: Bool) {
        let displays = DisplayArea.all
        guard let taken, !displays.isEmpty else {
            busy.remove(edge)
            onNote?(L("No window in \(owner.name) to put in the drawer"))
            return
        }
        let replacing = replaceExisting ? putBack(edge).flatMap { $0.windowID != nil ? $0.appName : nil } : nil
        let elements = self.elements
        inventory.onAccessibilityThread {
            for (other, element) in Array(elements.byEdge) where CFEqual(element, taken.element) {
                elements.byEdge[other] = nil
                elements.appHidden.remove(other)
            }
            elements.byEdge[edge] = taken.element
            elements.appHidden.remove(edge)
        }
        let display = displays[DisplayPick.display(of: taken.frame, among: displays.map(\.frame)) ?? 0]
        let shown = StashGeometry.shownFrame(taken.frame, edge: edge, in: display.visible)
        let saved = Workspace.Slot(bundleID: owner.bundleID, appPath: owner.appPath, appName: owner.name, title: taken.title,
                                   unitFrame: UnitFrame.fraction(of: shown, in: display.visible), display: display.name)
        let entry = StashBoard.Entry(saved: saved, windowID: taken.id, pid: owner.pid, shownFrame: shown,
                                     display: display.frame, area: display.visible, isShown: true)
        if let moved = board.stash(entry, on: edge) {
            images[moved] = nil
            appHidden.remove(moved)
        }
        appHidden.remove(edge)
        Log.app.notice("stash: \(owner.name, privacy: .public) on the \(edge.rawValue, privacy: .public) edge")
        if let replacing { onNote?(L("\(owner.name) is in the \(edge.arrow) drawer; \(replacing) is back")) }
        hide(edge, from: taken.frame)
    }

    /// Slides the edge's window out and hides it (by hiding its app when it has no other open
    /// window, else parking it off screen). `known` is its frame when just read.
    private func hide(_ edge: StashEdge, from known: CGRect? = nil) {
        guard let entry = board.entries[edge] else { return }
        busy.insert(edge)
        let gen = generation
        let elements = self.elements
        inventory.onAccessibilityThread { [weak self] in
            let window = elements.byEdge[edge]
            let frame = known ?? window.flatMap { AX.frame($0) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == gen else { return }
                    guard window != nil, let frame else { self.lost(edge); return }
                    // Where it showed, so moving or resizing it there sticks; not where a new
                    // stash came from.
                    let onDisplay = DisplayPick.display(of: frame, among: [entry.display]) != nil
                    self.board.setShown(edge, false, frame: known == nil && onDisplay ? frame : nil)
                    let updated = self.board.entries[edge] ?? entry
                    let alignFrame = (known != nil || !onDisplay) ? updated.shownFrame : nil
                    let others = DisplayArea.all.map(\.frame).filter { $0 != entry.display }
                    let parked = StashGeometry.parkedOrigin(size: frame.size, display: entry.display, others: others)
                    self.tasks[edge]?.cancel()
                    self.tasks[edge] = Task { @MainActor [weak self] in
                        guard let self, self.generation == gen else { return }
                        defer { if self.generation == gen { self.tasks[edge] = nil } }
                        let image: CGImage? = if let id = entry.windowID, let capture = self.capture { await capture(id, frame.size) } else { nil }
                        guard !Task.isCancelled, self.generation == gen else { return }
                        if let image { self.images[edge] = image }
                        guard let image, let slide = self.slide, !self.reduceMotion() else {
                            self.hideWindow(edge, entry: updated, parked: parked, alignFrame: alignFrame, gen: gen) { [weak self] in
                                guard let self, self.generation == gen else { return }
                                self.busy.remove(edge)
                            }
                            self.focusNext(after: updated)
                            return
                        }
                        let start = ContinuousClock.now
                        slide(image, frame, StashGeometry.offEdgeFrame(frame, edge: edge, display: entry.display), entry.display, self.hideDuration, true) { [weak self] in
                            guard let self, self.generation == gen else { return }
                            self.finishSlide?()
                            self.busy.remove(edge)
                            Log.app.info("stash: hid \(edge.rawValue, privacy: .public) in \(fmt((ContinuousClock.now - start).milliseconds), privacy: .public) ms")
                        }
                        // The image covers the window now; hide or park the window underneath.
                        self.hideWindow(edge, entry: updated, parked: parked, alignFrame: alignFrame, gen: gen)
                        self.focusNext(after: updated)
                    }
                }
            }
        }
    }

    /// Shows the edge's window on the display you're working on, as the same part of it. When
    /// that needs another size, a parked window is resized where it waits and captured again
    /// so the slide isn't stretched; an app-hidden window can't be captured while hidden, so
    /// it resizes while hidden and appears directly.
    private func show(_ edge: StashEdge) {
        let displays = DisplayArea.all
        guard let before = board.entries[edge] else { return }
        guard let working = workingDisplay(among: displays), board.move(edge, to: working.frame, area: working.visible),
              let entry = board.entries[edge] else { slideIn(edge); return }
        Log.app.notice("stash: \(edge.rawValue, privacy: .public) edge shows on \(working.name, privacy: .public)")
        let size = entry.shownFrame.size
        guard abs(size.width - before.shownFrame.width) >= 1 || abs(size.height - before.shownFrame.height) >= 1 else { slideIn(edge); return }
        if isAppHidden(edge, pid: entry.pid) {
            images[edge] = nil
            slideIn(edge)
            return
        }
        busy.insert(edge)
        let gen = generation
        let parked = StashGeometry.parkedOrigin(size: size, display: entry.display, others: displays.map(\.frame).filter { $0 != entry.display })
        let elements = self.elements, inventory = self.inventory
        tasks[edge]?.cancel()
        tasks[edge] = Task { @MainActor [weak self] in
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                inventory.onAccessibilityThread {
                    if let window = elements.byEdge[edge] { AX.setFrame(window, CGRect(origin: parked, size: size)) }
                    done.resume()
                }
            }
            guard let self, !Task.isCancelled, self.generation == gen else { return }
            defer { if self.generation == gen { self.tasks[edge] = nil } }
            // The app redraws at the new size in a few frames; an image of the old size would
            // be stretched, so with none the window just moves.
            self.images[edge] = nil
            if let id = entry.windowID, let capture = self.capture, !self.reduceMotion() {
                for attempt in 0..<4 {
                    try? await Task.sleep(for: .milliseconds(attempt == 0 ? 60 : 50))
                    guard !Task.isCancelled, self.generation == gen else { return }
                    if let image = await capture(id, size), Self.fits(image, size) { self.images[edge] = image; break }
                }
            }
            guard !Task.isCancelled, self.generation == gen else { return }
            self.busy.remove(edge)
            self.slideIn(edge)
        }
    }

    /// Whether an image has the shape of `size`, so it isn't stretched to it.
    private static func fits(_ image: CGImage, _ size: CGSize) -> Bool {
        guard image.height > 0, size.height > 0 else { return false }
        return abs(Double(image.width) / Double(image.height) - size.width / size.height) < 0.02
    }

    /// Slides the edge's window in, then puts the real window there and focuses it.
    private func slideIn(_ edge: StashEdge) {
        guard let entry = board.entries[edge] else { return }
        busy.insert(edge)
        let gen = generation
        let wasAppHidden = isAppHidden(edge, pid: entry.pid)
        appHidden.remove(edge)
        board.setShown(edge, true)
        let target = entry.shownFrame
        let elements = self.elements
        let start = ContinuousClock.now
        let image = images[edge]
        let animates = image != nil && slide != nil && !reduceMotion()
        if wasAppHidden {
            let handleLost: @Sendable () -> Void = { [weak self] in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.generation == gen, self.board.entries[edge]?.windowID == entry.windowID else { return }
                        self.finishSlide?()
                        self.lost(edge)
                    }
                }
            }
            let positionWhileHidden: @Sendable () -> Bool = {
                guard let window = elements.byEdge[edge], let current = AX.frame(window) else {
                    handleLost()
                    return false
                }
                if !current.isClose(to: target, tolerance: 1) {
                    if abs(current.width - target.width) < 1, abs(current.height - target.height) < 1 {
                        AX.move(window, to: target.origin)
                    } else {
                        AX.setFrame(window, target, currentFrame: current)
                    }
                }
                return true
            }
            let reveal: @Sendable () -> Void = { [inventory, weak self] in
                guard let window = elements.byEdge[edge], AX.frame(window) != nil else {
                    handleLost()
                    return
                }
                elements.appHidden.remove(edge)
                Self.unhideApp(pid: entry.pid)
                if let landed = AX.frame(window), !landed.isClose(to: target, tolerance: 2) {
                    AX.setFrame(window, target, currentFrame: landed)
                }
                Self.focusWindow(window, id: entry.windowID, pid: entry.pid, inventory: inventory)
                let finish: @Sendable () -> Void = {
                    MainActor.assumeIsolated {
                        guard let self, self.generation == gen else { return }
                        self.finishSlide?()
                        self.busy.remove(edge)
                        Log.app.info("stash: showed \(edge.rawValue, privacy: .public) in \(fmt((ContinuousClock.now - start).milliseconds), privacy: .public) ms")
                    }
                }
                if animates {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: finish)
                } else {
                    DispatchQueue.main.async(execute: finish)
                }
            }
            if animates, let image, let slide {
                slide(image, StashGeometry.offEdgeFrame(target, edge: edge, display: entry.display), target, entry.display, showDuration, false) {}
                // Position while hidden during the slide; unhide once the image covers `target`,
                // so the real window never pops in ahead of the sliding image.
                inventory.onAccessibilityThread { _ = positionWhileHidden() }
                DispatchQueue.main.asyncAfter(deadline: .now() + showDuration) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.generation == gen,
                              self.board.entries[edge]?.windowID == entry.windowID,
                              self.board.entries[edge]?.isShown == true else { return }
                        self.inventory.onAccessibilityThread { reveal() }
                    }
                }
            } else {
                inventory.onAccessibilityThread {
                    guard positionWhileHidden() else { return }
                    reveal()
                }
            }
            return
        }
        let slideEnd = DispatchTime.now() + (animates ? showDuration : 0)
        let place = { [inventory, weak self] in
            inventory.onAccessibilityThread {
                guard let window = elements.byEdge[edge], let parked = AX.frame(window) else {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard let self, self.generation == gen else { return }
                            self.finishSlide?()
                            self.lost(edge)
                        }
                    }
                    return
                }
                // A parked window keeps its size, so usually one move is enough.
                if abs(parked.width - target.width) < 1, abs(parked.height - target.height) < 1 {
                    AX.move(window, to: target.origin)
                } else {
                    AX.setFrame(window, target)
                }
                Self.focusWindow(window, id: entry.windowID, pid: entry.pid, inventory: inventory)
                // Keep the image until the slide has ended and the real window has drawn there.
                DispatchQueue.main.asyncAfter(deadline: max(slideEnd, .now()) + 0.03) {
                    MainActor.assumeIsolated {
                        guard let self, self.generation == gen else { return }
                        self.finishSlide?()
                        self.busy.remove(edge)
                        Log.app.info("stash: showed \(edge.rawValue, privacy: .public) in \(fmt((ContinuousClock.now - start).milliseconds), privacy: .public) ms")
                    }
                }
            }
        }
        if animates, let image, let slide {
            slide(image, StashGeometry.offEdgeFrame(target, edge: edge, display: entry.display), target, entry.display, showDuration, false) {}
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, showDuration - placeLead)) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == gen else { return }
                    place()
                }
            }
        } else {
            place()
        }
    }

    /// The keyboard mustn't stay with a window that's now off screen: when its app is still in
    /// front, focus the most recently used window you can see that isn't stashed.
    private func focusNext(after entry: StashBoard.Entry) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == entry.pid else { return }
        let stashed = Set(board.entries.values.compactMap(\.windowID))
        guard let next = inventory.snapshot.windows.first(where: {
            $0.kind == .onScreen && !stashed.contains($0.id) && $0.pid != getpid()
        }) else { return }
        focuser.focus(next)
    }

    /// The stashed window was closed. The edge stays saved: its key opens another window.
    private func lost(_ edge: StashEdge) {
        let name = board.entries[edge]?.appName ?? L("The app")
        appHidden.remove(edge)
        board.detach(edge)
        images[edge] = nil
        busy.remove(edge)
        let elements = self.elements
        inventory.onAccessibilityThread {
            elements.byEdge[edge] = nil
            elements.appHidden.remove(edge)
        }
        onNote?(L("\(name)'s window in the drawer was closed; press again to open one"))
    }

    // MARK: App hiding helpers

    private func isAppHidden(_ edge: StashEdge, pid: pid_t) -> Bool {
        appHidden.contains(edge) || (NSRunningApplication(processIdentifier: pid)?.isHidden == true)
    }

    /// Hides `edge`'s window on the AX thread: hides its app when it is the app's only open
    /// window and no panel of it shows (keeping it out of Mission Control), otherwise parks it
    /// in the corner.
    ///
    /// Tried, and not possible with SIP on: changing another app's window tags, order, alpha or
    /// level (the Window Server ignores or refuses it), and moving the window to a private Space
    /// (worked on macOS 27.2.1, rejected on 27.3.1). Minimizing is slow and adds a Dock tile.
    private func hideWindow(_ edge: StashEdge, entry: StashBoard.Entry, parked: CGPoint, alignFrame: CGRect?,
                            gen: Int, done: (@MainActor () -> Void)? = nil) {
        let canHideApp = board.canHideApp(pid: entry.pid, hiding: edge, among: inventory.snapshot.windows)
        let elements = self.elements
        inventory.onAccessibilityThread { [weak self] in
            guard let window = elements.byEdge[edge] else {
                if let done { DispatchQueue.main.async { MainActor.assumeIsolated { done() } } }
                return
            }
            // Read now, not from the inventory: it leaves panels out, and a window may have
            // opened since its last snapshot.
            let hidApp = canHideApp
                && !StashBoard.showsAnotherWindow(pid: entry.pid, besides: entry.windowID, among: WindowServer.list(onScreenOnly: true))
                && AX.setBool(AXUIElementCreateApplication(entry.pid), kAXHiddenAttribute, true) == .success
            if hidApp {
                elements.appHidden.insert(edge)
                if let alignFrame { AX.setFrame(window, alignFrame) }
            } else {
                elements.appHidden.remove(edge)
                AX.move(window, to: parked)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let self, self.generation == gen, self.board.entries[edge]?.isShown == false {
                        if hidApp { self.appHidden.insert(edge) } else { self.appHidden.remove(edge) }
                    }
                    done?()
                }
            }
        }
    }

    /// An app holding a hidden drawer window unhid outside Segue (Dock click, notification,
    /// new window). If its active window is that drawer (or none is active), mark it shown; if
    /// another window of the app came forward (e.g. a newly opened window), park the drawer so
    /// it stays hidden.
    private func appUnhid(pid: pid_t) {
        let edges = board.hiddenEdges(ownedBy: pid).filter { appHidden.contains($0) && !busy.contains($0) }
        guard !edges.isEmpty else { return }
        let displays = DisplayArea.all.map(\.frame)
        let info: [(edge: StashEdge, windowID: WindowID?, display: CGRect, others: [CGRect])] = edges.compactMap { edge in
            guard let entry = board.entries[edge] else { return nil }
            return (edge, entry.windowID, entry.display, displays.filter { $0 != entry.display })
        }
        let elements = self.elements
        let gen = generation
        inventory.onAccessibilityThread { [weak self] in
            let appAX = AXUIElementCreateApplication(pid)
            let active: AXUIElement? = AX.attribute(appAX, kAXFocusedWindowAttribute) ?? AX.attribute(appAX, kAXMainWindowAttribute)
            let activeID = active.flatMap(PrivateAPI.windowID(of:))
            let matchedEdge: StashEdge?
            if let active {
                matchedEdge = info.first { item in
                    if let activeID, item.windowID == activeID { return true }
                    return elements.byEdge[item.edge].map { CFEqual($0, active) } ?? false
                }?.edge
            } else {
                matchedEdge = info.count == 1 ? info[0].edge : nil
            }
            for item in info {
                elements.appHidden.remove(item.edge)
                if item.edge != matchedEdge, let window = elements.byEdge[item.edge], let frame = AX.frame(window) {
                    AX.move(window, to: StashGeometry.parkedOrigin(size: frame.size, display: item.display, others: item.others))
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == gen else { return }
                    for item in info { self.appHidden.remove(item.edge) }
                    if let matchedEdge, self.board.entries[matchedEdge]?.isShown == false, !self.busy.contains(matchedEdge) {
                        self.board.setShown(matchedEdge, true)
                    }
                }
            }
        }
    }

    /// Segue is unhiding `pid`'s app itself, to place or focus a window (a workspace brought
    /// back, a snap): its drawers stay as they are, so the window isn't slid away again when
    /// the next app comes forward.
    private func willUnhide(pid: pid_t) {
        let edges = board.hiddenEdges(ownedBy: pid).filter { appHidden.contains($0) }
        guard !edges.isEmpty else { return }
        appHidden.subtract(edges)
        let elements = self.elements
        inventory.onAccessibilityThread { elements.appHidden.subtract(edges) }
    }

    private nonisolated static func unhideApp(pid: pid_t) {
        if AX.setBool(AXUIElementCreateApplication(pid), kAXHiddenAttribute, false) != .success {
            DispatchQueue.main.async { _ = NSRunningApplication(processIdentifier: pid)?.unhide() }
        }
    }

    private nonisolated static func focusWindow(_ window: AXUIElement, id: WindowID?, pid: pid_t, inventory: WindowInventory) {
        if let id, PrivateAPI.focus(pid: pid, windowID: id) {
            AX.perform(window, kAXRaiseAction)
            inventory.touch(id)
        } else {
            AX.setBool(window, kAXMainAttribute, true)
            AX.perform(window, kAXRaiseAction)
            if let id { inventory.touch(id) }
            DispatchQueue.main.async { _ = NSRunningApplication(processIdentifier: pid)?.activate() }
        }
    }

    // MARK: Bringing a saved edge's window

    /// A saved edge with no window: takes the app's open window that best matches the saved
    /// one (as a workspace does) and slides it in; with none, opens the app and waits up to
    /// 10 s for a window.
    private func summon(_ edge: StashEdge) {
        guard let saved = board.entries[edge]?.saved else { return }
        guard AXIsProcessTrusted() else {
            onNote?(Self.needsPermission)
            return
        }
        busy.insert(edge)
        if attachOpenWindow(edge) { return }
        if inventory.snapshot.windows.contains(where: { $0.bundleID == saved.bundleID && $0.kind == .otherSpace }) {
            busy.remove(edge)
            onNote?(L("\(saved.appName)'s window is on another desktop"))
            return
        }
        guard !saved.appPath.isEmpty || !saved.bundleID.isEmpty else {
            busy.remove(edge)
            onNote?(L("No \(saved.appName) window to bring"))
            return
        }
        // Opening a running app with no windows is what a Dock click does: most open one.
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: saved.bundleID).isEmpty
        AppLaunch.open(appPath: saved.appPath, bundleID: saved.bundleID, appName: saved.appName,
                       activates: running, context: "stash")
        onNote?(L("Opening \(saved.appName)…"))
        let gen = generation
        let deadline = ContinuousClock.now + .seconds(10)
        func poll() {
            guard self.generation == gen else { return }
            guard board.entries[edge]?.windowID == nil, board.entries[edge]?.saved == saved else { busy.remove(edge); return }
            if attachOpenWindow(edge) { return }
            if ContinuousClock.now >= deadline {
                busy.remove(edge)
                onNote?(L("\(saved.appName) didn't open a window"))
                return
            }
            inventory.refreshSoon(reason: "stash open")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { MainActor.assumeIsolated { poll() } }
        }
        poll()
    }

    /// Finds the saved edge's window among the open ones on this desktop that aren't on another
    /// edge, and slides it in. False when there's none.
    private func attachOpenWindow(_ edge: StashEdge) -> Bool {
        guard let saved = board.entries[edge]?.saved else { return false }
        let taken = Set(board.entries.filter { $0.key != edge }.compactMap(\.value.windowID))
        let windows = inventory.snapshot.windows.filter { $0.pid != getpid() && $0.kind != .otherSpace && !taken.contains($0.id) }
        guard let id = SlotMatcher.match([saved], windows: windows)[0], let info = windows.first(where: { $0.id == id }) else { return false }
        let displays = DisplayArea.all
        guard !displays.isEmpty else { return false }
        let display = workingDisplay(among: displays) ?? displays[0]
        let shown = StashGeometry.shownFrame(UnitFrame.frame(saved.unitFrame, in: display.visible), edge: edge, in: display.visible)
        if info.isAppHidden { inventory.unhideApp(info.pid) }
        let gen = generation
        let elements = self.elements
        let pid = info.pid
        inventory.withElement(info.id) { [weak self] known in
            let element = known ?? AX.windowElement(id: info.id, pid: pid)
            let ok = element.map { !AX.isFullScreen($0) } ?? false
            if ok, let element {
                if AX.attribute(element, kAXMinimizedAttribute) == true { AX.setBool(element, kAXMinimizedAttribute, false) }
                for (other, e) in Array(elements.byEdge) where CFEqual(e, element) {
                    elements.byEdge[other] = nil
                    elements.appHidden.remove(other)
                }
                elements.byEdge[edge] = element
                elements.appHidden.remove(edge)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == gen else { return }
                    guard ok else {
                        self.busy.remove(edge)
                        self.onNote?(L("Couldn't move \(saved.appName)'s window"))
                        return
                    }
                    self.board.attach(edge, windowID: info.id, pid: info.pid, shownFrame: shown, display: display.frame, area: display.visible)
                    Log.app.notice("stash: \(saved.appName, privacy: .public) window found for the \(edge.rawValue, privacy: .public) edge")
                    self.tasks[edge]?.cancel()
                    self.tasks[edge] = Task { @MainActor [weak self] in
                        guard let self, self.generation == gen else { return }
                        defer { if self.generation == gen { self.tasks[edge] = nil } }
                        // An image for the slide while it's still where it is, then it moves off
                        // screen so it isn't seen in two places.
                        if let capture = self.capture, let image = await capture(info.id, info.frame.size) {
                            guard !Task.isCancelled, self.generation == gen else { return }
                            self.images[edge] = image
                        }
                        guard !Task.isCancelled, self.generation == gen else { return }
                        let others = DisplayArea.all.map(\.frame).filter { $0 != display.frame }
                        let parked = StashGeometry.parkedOrigin(size: info.frame.size, display: display.frame, others: others)
                        self.inventory.onAccessibilityThread { if let window = elements.byEdge[edge] { AX.move(window, to: parked) } }
                        self.busy.remove(edge)
                        self.show(edge)
                    }
                }
            }
        }
        return true
    }

    // MARK: Freeing an edge

    /// Lets the edge go: its window comes back where it shows, focused unless `focuses` is
    /// false, and the edge is forgotten, in the file too.
    public func free(_ edge: StashEdge, focuses: Bool = true) {
        guard board.entries[edge] != nil, !busy.contains(edge) else {
            if board.entries[edge] == nil { onNote?(L("The \(Self.edgeName(edge)) drawer is empty")) }
            return
        }
        guard let entry = putBack(edge, focuses: focuses) else { return }
        Log.app.notice("stash: freed the \(edge.rawValue, privacy: .public) edge (\(entry.appName, privacy: .public))")
        onNote?(L("\(entry.appName) is out of the \(Self.edgeName(edge)) drawer"))
    }

    /// Forgets the edge, putting a hidden window back where it shows (focused when `focuses`),
    /// and returns what was there.
    @discardableResult
    private func putBack(_ edge: StashEdge, focuses: Bool = false) -> StashBoard.Entry? {
        guard let entry = board.entries[edge] else { return nil }
        let hidden = entry.windowID != nil && !entry.isShown
        let wasAppHidden = hidden && isAppHidden(edge, pid: entry.pid)
        appHidden.remove(edge)
        board.remove(edge)
        images[edge] = nil
        let elements = self.elements
        let target = entry.shownFrame
        inventory.onAccessibilityThread {
            let axAppHidden = elements.appHidden.remove(edge) != nil || wasAppHidden
            if hidden, let window = elements.byEdge[edge] {
                if !axAppHidden || AX.frame(window).map({ !$0.isClose(to: target, tolerance: 1) }) ?? true {
                    AX.setFrame(window, target)
                }
                if axAppHidden { Self.unhideApp(pid: entry.pid) }
                AX.perform(window, kAXRaiseAction)
            }
            elements.byEdge[edge] = nil
        }
        if focuses, hidden, let id = entry.windowID, let info = inventory.snapshot.windows.first(where: { $0.id == id }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [focuser] in focuser.focus(info) }
        }
        return entry
    }

    // MARK: Releasing

    /// Puts every hidden stashed window back where it shows. `forget` also forgets the edges
    /// (the menu's Release Stashed Windows); quitting keeps them saved for next time. `wait`
    /// blocks until they've moved, for quitting.
    public func releaseAll(wait: Bool = false, forget: Bool = true) {
        generation += 1
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        busy.removeAll()
        finishSlide?()
        guard !board.isEmpty else { return }
        let entries = board.entries.filter { $0.value.windowID != nil && !$0.value.isShown }
        let appHiddenNow = appHidden
        appHidden.removeAll()
        let elements = self.elements
        let work: @Sendable () -> Void = {
            var pidsToUnhide: Set<pid_t> = []
            for (edge, entry) in entries {
                let wasAppHidden = elements.appHidden.contains(edge) || appHiddenNow.contains(edge)
                if let window = elements.byEdge[edge] {
                    if !wasAppHidden || AX.frame(window).map({ !$0.isClose(to: entry.shownFrame, tolerance: 1) }) ?? true {
                        AX.setFrame(window, entry.shownFrame)
                    }
                }
                if wasAppHidden { pidsToUnhide.insert(entry.pid) }
            }
            for pid in pidsToUnhide { Self.unhideApp(pid: pid) }
            elements.byEdge = [:]
            elements.appHidden = []
        }
        var moved = true
        if wait { moved = inventory.onAccessibilityThreadAndWait(work) } else { inventory.onAccessibilityThread(work) }
        if !moved {
            // Quitting before they moved: they stay parked, and the kept file puts them back
            // on their edges (or `rescueParked` on screen) next launch.
            Log.app.error("stash: \(entries.count) window(s) not back on screen before quitting")
        }
        // Quitting: the file keeps the windows, so they go back on their edges next launch.
        if !forget { keepsWindowsFile = true }
        defer { keepsWindowsFile = false }
        if forget { board = StashBoard() } else { board.detachAll() }
        images = [:]
        if moved { Log.app.notice("stash: released \(entries.count) window(s)\(forget ? "" : ", edges kept", privacy: .public)") }
    }

    /// After Segue starts (owner 2026-11-10): each saved edge's window from last time that's
    /// still open, unminimized, on this desktop goes back on its edge. One that was hidden hides
    /// again, out of the window switcher; one that was showing stays where it is.
    /// Quitting still puts hidden windows back on screen, so none is stranded if Segue doesn't
    /// start again. A window a crash left parked or app-hidden is taken back too, before `rescueParked`.
    public func reattachLast() {
        guard let windowsURL, AXIsProcessTrusted() else { return }
        let last = StashStore.loadWindows(windowsURL)
        let found = board.reattachable(last, among: inventory.snapshot.windows)
        let displays = DisplayArea.all
        guard !found.isEmpty, let working = workingDisplay(among: displays) else { return }
        let frames = displays.map(\.frame)
        let elements = self.elements
        let gen = generation
        for (edge, info) in found.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            // Put back on screen by quitting: it shows where it is. Left parked: where the edge
            // says, on the display you're working on, as the edge's key would.
            let parkedNow = StashGeometry.isParked(info.frame, displays: frames)
            let display = parkedNow ? working : displays[DisplayPick.display(of: info.frame, among: frames) ?? 0]
            let shown = parkedNow
                ? StashGeometry.shownFrame(UnitFrame.frame(board.entries[edge]?.saved.unitFrame ?? .zero, in: display.visible), edge: edge, in: display.visible)
                : StashGeometry.shownFrame(info.frame, edge: edge, in: display.visible)
            let showing = last[edge]?.shown == true && !parkedNow && !info.isAppHidden
            board.attach(edge, windowID: info.id, pid: info.pid, shownFrame: shown, display: display.frame, area: display.visible, isShown: showing)
            busy.insert(edge)
            let pid = info.pid
            inventory.withElement(info.id) { [weak self] known in
                let element = known ?? AX.windowElement(id: info.id, pid: pid)
                let ok = element.map { !AX.isFullScreen($0) } ?? false
                if ok, let element {
                    for (other, e) in Array(elements.byEdge) where CFEqual(e, element) {
                        elements.byEdge[other] = nil
                        elements.appHidden.remove(other)
                    }
                    elements.byEdge[edge] = element
                    if !showing && info.isAppHidden {
                        elements.appHidden.insert(edge)
                        if parkedNow { AX.setFrame(element, shown) }
                    } else {
                        elements.appHidden.remove(edge)
                    }
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.generation == gen else { return }
                        guard ok else {
                            self.busy.remove(edge)
                            self.board.detach(edge)
                            return
                        }
                        Log.app.notice("stash: \(info.appName, privacy: .public) window back on the \(edge.rawValue, privacy: .public) edge\(showing ? ", showing" : "", privacy: .public)")
                        guard !showing else { self.busy.remove(edge); return }
                        if info.isAppHidden {
                            self.appHidden.insert(edge)
                            self.busy.remove(edge)
                            return
                        }
                        self.tasks[edge]?.cancel()
                        self.tasks[edge] = Task { @MainActor [weak self] in
                            guard let self, self.generation == gen else { return }
                            defer { if self.generation == gen { self.tasks[edge] = nil } }
                            // An image for the first slide in, while it still shows.
                            if !parkedNow, let capture = self.capture, let image = await capture(info.id, info.frame.size) {
                                guard !Task.isCancelled, self.generation == gen else { return }
                                self.images[edge] = image
                            }
                            guard !Task.isCancelled, self.generation == gen else { return }
                            guard let entry = self.board.entries[edge] else { self.busy.remove(edge); return }
                            let others = frames.filter { $0 != display.frame }
                            let parked = StashGeometry.parkedOrigin(size: info.frame.size, display: display.frame, others: others)
                            let alignFrame = (parkedNow || !info.frame.isClose(to: shown, tolerance: 1)) ? shown : nil
                            self.hideWindow(edge, entry: entry, parked: parked, alignFrame: alignFrame, gen: gen) { [weak self] in
                                guard let self, self.generation == gen else { return }
                                self.busy.remove(edge)
                            }
                            self.focusNext(after: entry)
                        }
                    }
                }
            }
        }
    }

    /// Brings back windows left parked when Segue last stopped without releasing them (a
    /// crash): any window waiting exactly where a hidden stash waits, and not back on its edge,
    /// is centered on the main display.
    public func rescueParked() {
        guard AXIsProcessTrusted() else { return }
        let displays = DisplayArea.all
        guard let main = displays.first else { return }
        let ours = Set(board.entries.values.compactMap(\.windowID))
        let parked = WindowServer.list(onScreenOnly: true).filter {
            $0.layer == 0 && $0.pid != getpid() && !ours.contains($0.id) && StashGeometry.isParked($0.bounds, displays: displays.map(\.frame))
        }
        guard !parked.isEmpty else { return }
        let plan: [(id: WindowID, pid: pid_t, target: CGRect)] = parked.map { window in
            let size = CGSize(width: min(window.bounds.width, main.visible.width), height: min(window.bounds.height, main.visible.height))
            let target = CGRect(x: (main.visible.midX - size.width / 2).rounded(), y: (main.visible.midY - size.height / 2).rounded(),
                                width: size.width, height: size.height)
            return (window.id, window.pid, target)
        }
        inventory.withElements(plan.map(\.id)) { [weak self] known in
            var rescued = 0
            for (item, element) in zip(plan, known) {
                guard let window = element ?? AX.windowElement(id: item.id, pid: item.pid), !AX.isFullScreen(window) else { continue }
                AX.setFrame(window, item.target)
                rescued += 1
            }
            guard rescued > 0 else { return }
            let count = rescued
            Log.app.notice("stash: brought back \(count) window(s) left off screen")
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.onNote?(count == 1
                        ? L("Brought back 1 window left off screen")
                        : L("Brought back \(count) windows left off screen"))
                }
            }
        }
    }
}
