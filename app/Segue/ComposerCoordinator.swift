import AppKit
import QuartzCore
import SegueCore
import SegueSystem
import SegueUI

/// Runs the workspace composer: picks windows and apps, places ghosts over one
/// display, saves the composed workspace, and restores it.
@MainActor
final class ComposerCoordinator {
    private(set) var state = ComposerState()
    let overlay = ComposerOverlayController()
    private var number = 1
    private var screen: NSScreen?

    private let inventory: WindowInventory
    private let catalog: LauncherSearchCatalog
    private let cache: IconAndPreviewCache
    private let workspaces: WorkspaceRepository
    private let hud: StatusHUD

    var onWillShow: (() -> Void)?
    var onSaved: ((Int) -> Void)?
    var onFocusWillChange: (() -> Void)?
    var targetScreen: () -> NSScreen? = { nil }
    var isOtherOverlayActive: () -> Bool = { false }

    init(inventory: WindowInventory, catalog: LauncherSearchCatalog, cache: IconAndPreviewCache,
         workspaces: WorkspaceRepository, hud: StatusHUD) {
        self.inventory = inventory
        self.catalog = catalog
        self.cache = cache
        self.workspaces = workspaces
        self.hud = hud
        overlay.onKey = { [weak self] key in
            guard let self else { return }
            apply(state.handle(key))
        }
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
        overlay.onSelectGhost = { [weak self] index in
            guard let self else { return }
            apply(state.select(index))
        }
        overlay.onDrag = { [weak self] index, frame, edges in
            guard let self else { return }
            apply(state.drag(index, to: frame, moving: edges))
        }
        overlay.onDropAtEdge = { [weak self] index, placement in
            guard let self else { return }
            apply(state.place(index, placement))
        }
    }

    var isActive: Bool { state.isActive }

    func open(on target: NSScreen?) {
        guard let n = workspaces.nextFreeNumber else {
            hud.show(L("All 9 workspaces are used: delete one first (⌥ Tab, then delete twice)"), busy: false, hideAfter: 4, tone: .failure)
            return
        }
        number = n
        screen = target ?? targetScreen()
        catalog.appCatalog.refreshIfStale()
        inventory.refreshSoon(reason: "composer")
        catalog.rebuildComposerIndex()
        // After a panel that just closed has given the keyboard back.
        DispatchQueue.main.async { [weak self] in
            guard let self, !state.isActive, !isOtherOverlayActive() else { return }
            apply(state.open())
        }
    }

    func dismiss() {
        apply(state.dismiss())
    }

    func handleSnapAction(_ action: SnapAction) {
        apply(state.handle(.place(ComposerPlacement(action))))
    }

    func refreshSearch() {
        guard state.isActive else { return }
        catalog.rebuildComposerIndex()
        apply(state.query.isEmpty ? [.suggest] : [.search(state.query)])
    }

    func previewArrived(for id: WindowID) {
        guard state.isActive, overlay.isShowing else { return }
        let shown = state.ghosts.contains { if case .window(id) = $0.pick.source { true } else { false } }
        if shown { overlay.update(model()) }
    }

    private func apply(_ effects: [ComposerEffect]) {
        for effect in effects {
            switch effect {
            case .show:
                guard let screen = screen ?? targetScreen() else { break }
                self.screen = screen
                overlay.show(model(), on: screen, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                DispatchQueue.main.async { [weak self] in
                    guard let self, state.isActive else { return }
                    onWillShow?()
                }
                cache.refreshCardPreviews(visible: suggestions(), selected: nil, windows: inventory.snapshot.windows)
            case .hide:
                overlay.hide()
            case .redraw:
                overlay.update(model())
            case .search(let query):
                apply(state.setResults(SearchGroup.arrange(catalog.composerIndex.search(query, limit: .max),
                                                          showsAllWindows: state.showsAllWindows)))
            case .suggest:
                apply(state.setResults(suggestions()))
            case .clearSearch:
                overlay.clearSearchText()
            case .pick(let id):
                guard let pick = pick(for: id) else {
                    hud.show(L("Choose a window or app"), busy: false, hideAfter: 2, tone: .failure)
                    break
                }
                apply(state.add(pick))
            case .save(let ghosts):
                save(ghosts)
            case .nothingToSave:
                hud.show(L("Add a window or app first"), busy: false, hideAfter: 2.5, tone: .failure)
            }
        }
    }

    private func suggestions() -> [WindowID] {
        let area = screen.map(DisplayArea.visibleArea)
        let windows = catalog.composerWindows
        let here = windows.filter { w in area.map { $0.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) } ?? true }
        let elsewhere = windows.filter { w in !here.contains { $0.id == w.id } }
        return (here + elsewhere).prefix(8).map(\.id)
    }

    private func pick(for id: WindowID) -> ComposerPick? {
        switch SearchItemID.kind(of: id) {
        case .window:
            guard let w = catalog.composerWindows.first(where: { $0.id == id }), let bundleID = w.bundleID,
                  let path = NSRunningApplication(processIdentifier: w.pid)?.bundleURL?.path else { return nil }
            return ComposerPick(source: .window(id), bundleID: bundleID, appPath: path, appName: w.appName, title: w.title)
        case .app(let index):
            let apps = catalog.appCatalog.apps
            guard apps.indices.contains(index), let bundleID = apps[index].bundleID else { return nil }
            let app = apps[index]
            return ComposerPick(source: .app, bundleID: bundleID, appPath: app.url.path, appName: app.name, title: "")
        case .tab, .settings, .edge, .newWorkspace, .quitWindowless, .moreWindows:
            return nil
        }
    }

    private func save(_ ghosts: [ComposerGhost]) {
        guard let screen = screen.flatMap({ NSScreen.screens.contains($0) ? $0 : nil }) ?? targetScreen(),
              let n = workspaces[number] == nil ? number : workspaces.nextFreeNumber else {
            hud.show(L("All 9 workspaces are used: delete one first (⌥ Tab, then delete twice)"), busy: false, hideAfter: 4, tone: .failure)
            return
        }
        let slots = ComposerState.slots(ghosts, display: screen.localizedName, windows: inventory.snapshot.windows)
        let workspace = Workspace(number: n, slots: slots, savedAt: Date(), display: WorkspaceService.displayKey(screen))
        guard let apps = workspaces.saveNew(workspace, hud: hud) else { return }
        onSaved?(n)
        Log.app.notice("composed workspace \(n): \(slots.map { "\($0.appName) \(ComposerGeometry.sizeLabel($0.unitFrame))" }.joined(separator: ", "), privacy: .public)")
        onFocusWillChange?()
        // Once the overlay is gone and the keyboard is back, as a switch does.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self else { return }
            workspaces.restoreJustSaved(workspace, on: screen, pillText: L("Saved as \(n) · \(apps)"), hud: hud)
        }
    }

    private func model() -> ComposerOverlayModel {
        var model = ComposerOverlayModel()
        let n = number
        let windows = catalog.composerWindows
        let byID = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let order = state.frontToBack.reversed()
        model.ghosts = order.compactMap { ghost -> ComposerOverlayModel.Ghost? in
            guard let index = state.ghosts.firstIndex(of: ghost) else { return nil }
            let pick = ghost.pick
            let window: WindowInfo? = if case .window(let id) = pick.source { byID[id] } else { nil }
            let isOpen = window != nil || windows.contains { $0.bundleID == pick.bundleID }
            let image = window.flatMap { cache.sharpOrCardPreview(for: $0.id) }
            let icon = window.flatMap { cache.icon(for: $0.pid) } ?? cache.icon(forApp: pick.appPath)
            let slot = SwitcherModel.WorkspaceCard.Slot(unitFrame: ghost.frame, appName: pick.appName, title: pick.title, icon: icon,
                                                        image: image, isOpen: isOpen)
            let key = "\(pick.source)\u{1}\(pick.bundleID)\u{1}\(pick.title)\u{1}\(pick.source == .app ? index : 0)"
            return .init(index: index, unitFrame: ghost.frame, slot: slot, selected: state.selected == index, key: key)
        }
        model.title = L("New workspace \(n)")
        if state.step == .adding {
            model.search = searchModel()
            model.hints = []
        } else if state.askingDiscard {
            model.hints = SwitcherCoordinator.askingHints("esc", L("again to discard this workspace"))
        } else if state.ghosts.isEmpty {
            model.emptyText = L("Press A to add a window or app")
            model.hints = [.init("A", L("add")), .init("esc", L("cancel"))]
        } else {
            model.hints = [.init("A", L("add")), .init("← → ↑ ↓", L("halves, again for ⅔ and ⅓")), .init("U I J K", L("quarters")),
                           .init("F", L("full")), .init(L("⇧ arrows"), L("resize")), .init(L("⌥ arrows"), L("move")),
                           .init("⇥", L("next")), .init("⌫", L("remove")), .init("↩", L("save as \(n)")), .init("esc", L("cancel"))]
        }
        return model
    }

    private func searchModel() -> SwitcherModel {
        var model = SwitcherModel()
        model.mode = .composer
        model.composerTitle = state.ghosts.isEmpty ? L("New workspace \(number) · Add its first window or app")
            : L("New workspace \(number) · Add a window or app")
        let windows = catalog.composerWindows
        let byID = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let suggesting = state.query.isEmpty
        let apps = catalog.appCatalog.apps
        model.cards = state.items.compactMap { id -> SwitcherModel.Card? in
            let section = suggesting ? L("Open Windows") : SearchGroup(of: id).title
            let placed = state.ghosts.contains { if case .window(id) = $0.pick.source { true } else { false } }
            switch SearchItemID.kind(of: id) {
            case .window:
                guard let w = byID[id] else { return nil }
                let place: String? = switch w.kind {
                case .onScreen, .otherSpace: nil
                case .minimized: L("Minimized")
                case .appHidden: L("Hidden")
                }
                return .init(id: id, title: w.title.isEmpty ? w.appName : w.title, appName: w.appName, icon: cache.icon(for: w.pid), image: nil,
                             kind: w.kind, detail: w.title.isEmpty ? nil : w.appName, section: section,
                             accessory: placed ? L("Placed") : place)
            case .app(let index):
                guard apps.indices.contains(index) else { return nil }
                let app = apps[index]
                let open = windows.contains { $0.bundleID == app.bundleID }
                return .init(id: id, title: app.name, appName: app.name, icon: cache.icon(forApp: app.url.path), image: nil, kind: .onScreen,
                             section: section, accessory: open ? L("A window of it, or a new one") : L("Opens when you switch"))
            case .moreWindows(let count):
                return .moreWindows(count)
            case .tab, .settings, .edge, .newWorkspace, .quitWindowless:
                return nil
            }
        }
        model.selectedIndex = state.selectedID.flatMap { id in model.cards.firstIndex { $0.id == id } }
        model.query = state.query
        model.isSearching = !state.query.isEmpty
        model.showsSearchBar = true
        var hints: [SwitcherModel.Hint] = [.init("↩", SearchItemID.isMoreWindows(state.selectedID) ? L("show") : L("add")), .init("▲ ▼", L("choose"))]
        if !state.ghosts.isEmpty { hints.append(.init("⌘↩", L("save as \(number)"))) }
        hints.append(.init("esc", state.query.isEmpty ? (state.ghosts.isEmpty ? L("cancel") : L("back to arranging")) : L("clear")))
        model.hints = hints
        return model
    }
}
