import AppKit
import QuartzCore
import SegueCore
import SegueSystem
import SegueUI

/// Runs snap assist: outlines empty spaces beside a snapped/focused window, places
/// chosen windows or opens apps into them, and optionally saves the arrangement as a workspace.
@MainActor
final class SnapAssistCoordinator {
    private(set) var state = AssistState()
    let overlay = AssistOverlayController()
    private var screen: NSScreen?
    private var area = CGRect.zero
    /// Apps currently opening a window for this run, by token.
    private var opening: [Int: String] = [:]
    /// Whether the HUD is currently showing the "Opening …" pill after `.conclude`.
    private var showsOpeningPill = false
    /// Bumped on every run start/end so stale polling timers from previous runs stop immediately.
    private var runGeneration = 0

    private let inventory: WindowInventory
    private let focuser: WindowFocuser
    private let snapper: WindowSnapper
    private let catalog: LauncherSearchCatalog
    private let cache: IconAndPreviewCache
    private let workspaces: WorkspaceRepository
    private let hud: StatusHUD

    var tourRunning = false
    /// ⇧ with a snap key, for the hint after a snap.
    var fillKeyStatus: (SnapAction) -> HotkeyService.Status = { _ in .notRegistered }
    var isOtherOverlayActive: () -> Bool = { false }
    var onWillShow: (() -> Void)?
    var onActivity: ((TourActivity) -> Void)?
    var onFocusWillChange: (() -> Void)?

    init(inventory: WindowInventory, focuser: WindowFocuser, snapper: WindowSnapper,
         catalog: LauncherSearchCatalog, cache: IconAndPreviewCache,
         workspaces: WorkspaceRepository, hud: StatusHUD) {
        self.inventory = inventory
        self.focuser = focuser
        self.snapper = snapper
        self.catalog = catalog
        self.cache = cache
        self.workspaces = workspaces
        self.hud = hud
        overlay.onSearchTextChange = { [weak self] text in
            guard let self else { return }
            apply(state.queryChanged(text))
        }
        overlay.onSearchCommand = { [weak self] input in
            guard let self else { return }
            apply(state.handleSearch(input))
        }
        overlay.onChooseRow = { [weak self] index in
            guard let self else { return }
            apply(state.choose(index: index))
        }
        overlay.onClickOutside = { [weak self] in
            guard let self else { return }
            apply(state.dismiss())
        }
    }

    var isActive: Bool { state.isActive }

    /// Whether an activating app is one we're currently opening for snap assist; if so, keeps
    /// the run open and schedules taking keyboard focus back.
    func handlesActivation(of bundleID: String?) -> Bool {
        guard state.isActive, let bundleID, opening.values.contains(bundleID) else { return false }
        let gen = runGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.runGeneration == gen, self.state.isActive else { return }
            self.overlay.refocus()
        }
        return true
    }

    func dismiss() {
        apply(state.dismiss())
    }

    func refreshSearch() {
        guard state.isActive else { return }
        catalog.rebuildComposerIndex()
        apply(state.query.isEmpty ? [.suggest] : [.search(state.query)])
    }

    /// Starts a run beside the window just snapped with ⇧ and a snap key.
    func open(after memory: Snap.Memory) {
        let own = ProcessInfo.processInfo.processIdentifier
        let snapshot = inventory.snapshot
        guard let id = memory.windowID, let w = snapshot.windows.first(where: { $0.id == id }),
              w.pid != own, let bundleID = w.bundleID,
              let path = NSRunningApplication(processIdentifier: w.pid)?.bundleURL?.path else {
            hud.show(L("Bring a window to the front first"), busy: false, hideAfter: 2.5, tone: .failure)
            return
        }
        let frame = memory.landed
        guard let screen = Screens.screen(containingAXRect: frame) else { return }
        self.screen = screen
        area = DisplayArea.visibleArea(screen)
        Settings.assistUsed()
        catalog.appCatalog.refreshIfStale()
        inventory.refreshSoon(reason: "snap assist")
        catalog.rebuildComposerIndex()
        let pick = ComposerPick(source: .window(id), bundleID: bundleID, appPath: path, appName: w.appName, title: w.title)
        let unit = AssistGeometry.unitFrame(frame, in: area)
        runGeneration += 1
        let gen = runGeneration
        // After a panel that just closed has given the keyboard back.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.runGeneration == gen, !isOtherOverlayActive(), !state.isActive else { return }
            apply(state.open(from: pick, window: id, frame: unit))
        }
    }

    /// A window was snapped: during a run, update the spaces beside it; otherwise, if there's
    /// room beside it, say a few times that the same key with ⇧ fills it.
    func handleSnapped(_ memory: Snap.Memory) {
        guard let screen = Screens.screen(containingAXRect: memory.landed) else { return }
        let snapArea = DisplayArea.visibleArea(screen)
        if state.isActive {
            guard let id = memory.windowID, screen == self.screen else { return }
            apply(state.landed(WindowID(id), at: AssistGeometry.unitFrame(memory.landed, in: snapArea)))
            return
        }
        guard Settings.showsAssistHint, !tourRunning, case .registered(let spec) = fillKeyStatus(memory.action),
              !isOtherOverlayActive(),
              !AssistGeometry.regions(around: [AssistGeometry.unitFrame(memory.landed, in: snapArea)]).isEmpty else { return }
        Settings.assistHintShown()
        hud.show(L("\(spec.description) lets you choose the next window"), busy: false, hideAfter: 2.5)
    }

    func snapCurrentWindow(_ action: SnapAction) {
        guard let id = state.lastWindow else { return }
        snapper.snap(action, window: id) { _ in }
    }

    private func apply(_ effects: [AssistEffect]) {
        for effect in effects {
            switch effect {
            case .show:
                guard let screen else { break }
                overlay.show(model(), on: screen, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                let gen = runGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.runGeneration == gen, state.isActive else { return }
                    onWillShow?()
                }
                onActivity?(.assistOpened)
            case .hide:
                runGeneration += 1
                overlay.hide()
                opening = [:]
                if showsOpeningPill {
                    showsOpeningPill = false
                    hud.hide()
                }
            case .conclude:
                overlay.hide()
                let pending = state.members.filter(\.isOpening).map(\.pick.appName)
                if !pending.isEmpty {
                    showsOpeningPill = true
                    hud.show(L("Opening \(localizedList(pending))…"), busy: true, hideAfter: 10)
                }
            case .focus(let id):
                if let info = inventory.snapshot.windows.first(where: { $0.id == id }) {
                    onFocusWillChange?()
                    focuser.focus(info)
                }
            case .redraw:
                overlay.update(model())
            case .search(let query):
                apply(state.setResults(SearchGroup.arrange(catalog.composerIndex.search(query, limit: .max),
                                                          showsAllWindows: state.showsAllWindows, excluding: state.memberWindows)))
            case .suggest:
                catalog.rebuildComposerIndex()
                apply(state.setResults(suggestions()))
            case .clearSearch:
                overlay.clearSearchText()
            case .pick(let id):
                pickRow(id)
            case .move(let id, let unit):
                moveWindow(id, to: unit)
                onActivity?(.filledBeside)
            case .open(let pick, let token):
                openApp(pick, token: token)
                onActivity?(.filledBeside)
            case .stopOpening(let token):
                opening[token] = nil
            case .putBack(let id, let frame):
                let backArea = Screens.screen(containingAXRect: frame).map(DisplayArea.visibleArea) ?? area
                snapper.place(id, at: frame, in: backArea) { _, _ in }
            case .save(let members):
                save(members)
            case .noRoom:
                hud.show(L("No space available · snap the window to one side first"), busy: false, hideAfter: 2.5, tone: .failure)
            case .nothingToUndo:
                hud.show(L("Nothing to undo"), busy: false, hideAfter: 1.5)
            case .stillOpening(let names):
                hud.show(L("Waiting for \(localizedList(names)) to open a window…"), busy: true, hideAfter: 2)
            }
        }
    }

    private func suggestions() -> [WindowID] {
        let frames = Self.serverFrames()
        let region = state.region.map { AssistGeometry.frame($0, in: area) }
        func frame(_ w: WindowInfo) -> CGRect { frames[w.id] ?? w.frame }
        let windows = catalog.composerWindows
        let here = windows.filter { area.contains(CGPoint(x: frame($0).midX, y: frame($0).midY)) }
        let inSpace = region.map { r in here.filter { AssistGeometry.share(of: frame($0), in: r) > 0.6 } } ?? []
        let rest = here.filter { w in !inSpace.contains { $0.id == w.id } }
        let elsewhere = windows.filter { w in !here.contains { $0.id == w.id } }
        return (inSpace + rest + elsewhere).prefix(9).map(\.id)
    }

    private func pickRow(_ id: WindowID) {
        let frames = Self.serverFrames()
        let windows = catalog.composerWindows
        switch SearchItemID.kind(of: id) {
        case .window:
            guard let w = windows.first(where: { $0.id == id }), let bundleID = w.bundleID,
                  let path = NSRunningApplication(processIdentifier: w.pid)?.bundleURL?.path else { break }
            let pick = ComposerPick(source: .window(id), bundleID: bundleID, appPath: path, appName: w.appName, title: w.title)
            apply(state.place(pick, window: id, previous: frames[id] ?? w.frame))
            return
        case .app(let index):
            let apps = catalog.appCatalog.apps
            guard apps.indices.contains(index), let bundleID = apps[index].bundleID else { break }
            let app = apps[index]
            let placed = state.memberWindows
            if let w = windows.first(where: { $0.bundleID == bundleID && !placed.contains($0.id) }) {
                let pick = ComposerPick(source: .window(w.id), bundleID: bundleID, appPath: app.url.path, appName: w.appName, title: w.title)
                apply(state.place(pick, window: w.id, previous: frames[w.id] ?? w.frame))
                return
            }
            let pick = ComposerPick(source: .app, bundleID: bundleID, appPath: app.url.path, appName: app.name, title: "")
            apply(state.place(pick, window: nil, previous: nil))
            return
        case .tab, .settings, .edge, .newWorkspace, .quitWindowless, .moreWindows:
            break
        }
        hud.show(L("Choose a window or app"), busy: false, hideAfter: 2, tone: .failure)
    }

    private func moveWindow(_ id: WindowID, to unit: CGRect) {
        if let w = inventory.snapshot.windows.first(where: { $0.id == id }), w.isAppHidden {
            inventory.unhideApp(w.pid)
        }
        let targetArea = area
        let gen = runGeneration
        snapper.place(id, at: AssistGeometry.frame(unit, in: targetArea), in: targetArea) { [weak self] _, landed in
            guard let self, self.runGeneration == gen, state.isActive || state.isFinishing else { return }
            let name = state.members.first { $0.window == id }?.pick.appName ?? ""
            guard let landed else {
                showsOpeningPill = false
                hud.show(L("Couldn't move \(name)"), busy: false, hideAfter: 2.5, tone: .failure)
                apply(state.moved(id, landedAt: nil))
                return
            }
            let frame = AssistGeometry.unitFrame(landed, in: targetArea)
            if let other = state.members.first(where: { $0.window != id && AssistGeometry.overlaps($0.frame, frame) }) {
                // Keep the overlap notice visible even if `.hide` runs immediately after.
                showsOpeningPill = false
                hud.show(state.isActive ? L("\(name) can't be that small, so it covers part of \(other.pick.appName) · ⌘ Z puts it back")
                                        : L("\(name) can't be that small, so it covers part of \(other.pick.appName)"),
                         busy: false, hideAfter: 3.5)
            }
            apply(state.moved(id, landedAt: frame))
        }
    }

    private func openApp(_ pick: ComposerPick, token: Int) {
        opening[token] = pick.bundleID
        let gen = runGeneration
        let before = Set(inventory.snapshot.windows.filter { $0.bundleID == pick.bundleID }.map(\.id))
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: pick.bundleID).first
        let openBundle: @MainActor () -> Void = {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = running != nil
            let url = FileManager.default.fileExists(atPath: pick.appPath)
                ? URL(fileURLWithPath: pick.appPath)
                : NSWorkspace.shared.urlForApplication(withBundleIdentifier: pick.bundleID)
            guard let url else {
                Log.app.error("snap assist: couldn't locate \(pick.appName, privacy: .public)")
                return
            }
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
                if let error { Log.app.error("snap assist: couldn't open \(pick.appName, privacy: .public): \(error.localizedDescription, privacy: .public)") }
            }
        }
        if let running, !before.isEmpty {
            let pid = running.processIdentifier
            inventory.onAccessibilityThread {
                let pressed = AppMenu.pressNewWindow(pid: pid, isPrivate: false)
                if !pressed {
                    DispatchQueue.main.async { MainActor.assumeIsolated { openBundle() } }
                }
            }
        } else {
            openBundle()
        }
        let deadline = ContinuousClock.now + .seconds(10)
        pollOpened(pick: pick, token: token, before: before, deadline: deadline, generation: gen)
    }

    private func pollOpened(pick: ComposerPick, token: Int, before: Set<WindowID>, deadline: ContinuousClock.Instant, generation: Int) {
        guard runGeneration == generation, state.isActive || state.isFinishing, opening[token] != nil else { return }
        let placed = state.memberWindows
        if let w = inventory.snapshot.windows.first(where: {
            $0.bundleID == pick.bundleID && !before.contains($0.id) && !placed.contains($0.id) && $0.kind != .otherSpace
        }) {
            opening[token] = nil
            apply(state.opened(token: token, window: w.id))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.runGeneration == generation, self.state.isActive else { return }
                self.overlay.refocus()
            }
            return
        }
        guard ContinuousClock.now < deadline else {
            opening[token] = nil
            showsOpeningPill = false
            apply(state.openFailed(token: token))
            hud.show(L("\(pick.appName) didn't open a window"), busy: false, hideAfter: 2.5, tone: .failure)
            return
        }
        inventory.refreshSoon(reason: "snap assist launch")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.pollOpened(pick: pick, token: token, before: before, deadline: deadline, generation: generation)
        }
    }

    private func save(_ members: [AssistMember]) {
        guard let screen = screen.flatMap({ NSScreen.screens.contains($0) ? $0 : nil }) else { return }
        guard let n = workspaces.nextFreeNumber else {
            hud.show(L("All 9 workspaces are used: delete one first (⌥ Tab, then delete twice)"), busy: false, hideAfter: 4, tone: .failure)
            return
        }
        let frames = Self.serverFrames()
        let windows = inventory.snapshot.windows
        let titles = Dictionary(windows.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let screenArea = DisplayArea.visibleArea(screen)
        let slots = members.map { m -> Workspace.Slot in
            let unit = m.window.flatMap { frames[$0] }.map { AssistGeometry.unitFrame($0, in: screenArea) } ?? m.frame
            let title = m.window.flatMap { titles[$0] } ?? m.pick.title
            return Workspace.Slot(bundleID: m.pick.bundleID, appPath: m.pick.appPath, appName: m.pick.appName, title: title,
                                  unitFrame: unit, display: screen.localizedName, window: LiveWindow(m.window, in: windows))
        }
        let workspace = Workspace(number: n, slots: slots, savedAt: Date(), display: WorkspaceService.displayKey(screen))
        guard let apps = workspaces.saveNew(workspace, hud: hud) else { return }
        Log.app.notice("snap assist saved workspace \(n): \(slots.map { "\($0.appName) \(ComposerGeometry.sizeLabel($0.unitFrame))" }.joined(separator: ", "), privacy: .public)")
        showsOpeningPill = false
        hud.show(L("Saved as \(n) · \(apps)"), busy: false, hideAfter: 3, tone: .success)
        onActivity?(.workspaceSaved(n))
    }

    private func model() -> AssistOverlayModel {
        var model = AssistOverlayModel()
        model.regions = state.regions
        model.selectedRegion = state.region == nil ? nil : state.regionIndex
        model.opening = state.members.filter(\.isOpening).map { .init(unitFrame: $0.frame, text: L("Opening \($0.pick.appName)…")) }
        var search = SwitcherModel()
        search.mode = .assist
        let n = workspaces.nextFreeNumber
        if let region = state.region {
            let size = ComposerGeometry.sizeLabel(region)
            search.composerTitle = state.regions.count > 1
                ? L("Fill this space · \(size) · \(state.regionIndex + 1) of \(state.regions.count)")
                : L("Fill this space · \(size)")
        }
        let windows = catalog.composerWindows
        let byID = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let suggesting = state.query.isEmpty
        let apps = catalog.appCatalog.apps
        let placed = state.memberWindows
        search.cards = state.items.compactMap { id -> SwitcherModel.Card? in
            let section = suggesting ? L("Open Windows") : SearchGroup(of: id).title
            switch SearchItemID.kind(of: id) {
            case .window:
                guard let w = byID[id] else { return nil }
                let place: String? = switch w.kind {
                case .onScreen, .otherSpace: nil
                case .minimized: L("Minimized")
                case .appHidden: L("Hidden")
                }
                return .init(id: id, title: w.title.isEmpty ? w.appName : w.title, appName: w.appName, icon: cache.icon(for: w.pid), image: nil,
                             kind: w.kind, detail: w.title.isEmpty ? nil : w.appName, section: section, accessory: place)
            case .app(let index):
                guard apps.indices.contains(index) else { return nil }
                let app = apps[index]
                let open = windows.contains { $0.bundleID == app.bundleID && !placed.contains($0.id) }
                return .init(id: id, title: app.name, appName: app.name, icon: cache.icon(forApp: app.url.path), image: nil, kind: .onScreen,
                             section: section, accessory: open ? L("Its latest window") : L("Opens a new window"))
            case .moreWindows(let count):
                return .moreWindows(count)
            case .tab, .settings, .edge, .newWorkspace, .quitWindowless:
                return nil
            }
        }
        search.selectedIndex = state.selectedID.flatMap { id in search.cards.firstIndex { $0.id == id } }
        search.query = state.query
        search.isSearching = !state.query.isEmpty
        search.showsSearchBar = true
        var hints: [SwitcherModel.Hint] = []
        let showsMore = SearchItemID.isMoreWindows(state.selectedID)
        if state.region != nil { hints.append(.init("↩", showsMore ? L("show") : L("place"))) }
        if state.regions.count > 1 { hints.append(.init("⇥", L("another space"))) }
        if let n, !tourRunning, !showsMore {
            hints.append(.init("⌘↩", state.selectedID == nil ? L("save as \(n)") : L("place and save as \(n)")))
        }
        if state.members.count > 1 { hints.append(.init("⌘Z", L("undo"))) }
        hints.append(.init("esc", state.query.isEmpty ? L("done") : L("clear")))
        search.hints = hints
        model.search = search
        return model
    }

    private static func serverFrames() -> [WindowID: CGRect] {
        Dictionary(WindowServer.list(onScreenOnly: true).map { (WindowID($0.id), $0.bounds) }, uniquingKeysWith: { a, _ in a })
    }
}
