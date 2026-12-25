import AppKit
import SegueCore
import SegueSystem
import SegueUI

/// Builds `SwitcherModel` and hint lists for the window switcher, workspace switcher, and launcher.
extension SwitcherCoordinator {
    func model() -> SwitcherModel {
        workspaceState.isActive ? workspaceModel() : state.isLauncher ? launcherModel(state.items) : windowModel(state.items)
    }

    /// What prewarming draws: the open windows, as ⌘ Tab and the launcher list them, so the first
    /// show redraws only what changed since. Nothing is selected, so VoiceOver says nothing.
    func prewarmModels() -> [SwitcherModel] {
        var models = [windowModel(catalog.listedWindows.map(\.id)),
                      launcherModel(catalog.suggestions(focusedID: inventory.snapshot.focusedID, board: stasher.board))]
        for i in models.indices { models[i].selectedIndex = nil }
        return models
    }

    private func workspaceModel() -> SwitcherModel {
        var model = SwitcherModel()
        model.mode = .workspaces
        model.workspacePreview = workspacePreview
        model.previewSize = previewSize
        let screen = workspaceScreen()
        let sharpFor = workspacePreview == .large ? workspaceState.selected : nil
        let windows = inventory.snapshot.windows
        let titles = Dictionary(windows.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        model.workspaces = workspaceState.items.compactMap { n in
            workspaces[n].map { saved in
                let (w, exact) = screen.map { workspaces.onDisplay(saved, screen: $0) } ?? (saved, true)
                let open = screen.map { workspaces.slotWindows(for: saved, on: $0, windows: windows) } ?? [:]
                let slots = w.slots.enumerated().map { i, slot in
                    let image = open[i].flatMap { id in n == sharpFor ? cache.sharpOrCardPreview(for: id) : cache.preview(for: id) }
                    return SwitcherModel.WorkspaceCard.Slot(unitFrame: slot.unitFrame, appName: slot.appName,
                                                            // The title it has now, as its image is, else when saved.
                                                            title: open[i].flatMap { titles[$0] } ?? slot.title,
                                                            icon: cache.appIcon(slot), image: image,
                                                            isOpen: open[i] != nil || windows.contains { w in
                                                                w.bundleID == slot.bundleID && !open.values.contains(w.id)
                                                            })
                }
                return .init(number: n, slots: slots, asksDelete: workspaceState.askingDelete == n,
                             otherDisplay: exact ? nil : w.layouts[0].display.name)
            }
        }
        model.selectedIndex = workspaceState.isSaveCardSelected
            ? model.workspaces.count
            : workspaceState.selected.flatMap { n in model.workspaces.firstIndex { $0.number == n } }
        model.saveCard = .init(number: workspaces.nextFreeNumber)
        if workspaceState.isSaveCardSelected, model.saveCard.number != nil, let screen {
            let (visible, covered) = workspaces.service.screenWindows(on: screen)
            model.saveCard.apps = Self.uniqueNames(visible.map(\.window.appName))
            model.saveCard.covered = Self.uniqueNames(covered.map(\.appName))
            let area = DisplayArea.visibleArea(screen)
            model.saveCard.slots = visible.map { w, frame in
                .init(unitFrame: UnitFrame.fraction(of: frame, in: area), appName: w.appName, title: w.title,
                      icon: cache.icon(for: w.pid), image: cache.preview(for: w.id))
            }
        }
        model.hints = Self.workspaceSwitcherHints(
            saveCardSelected: workspaceState.isSaveCardSelected,
            saveNumber: model.saveCard.number,
            askingDelete: workspaceState.askingDelete,
            justDeleted: workspaceState.justDeleted,
            canUndo: workspaces.service.canUndo,
            otherDisplay: model.selectedIndex.flatMap { model.workspaces.indices.contains($0) ? model.workspaces[$0].otherDisplay != nil : nil } ?? false
        )
        if workspaceState.askingDelete == nil, !workspaceState.justDeleted {
            model.hints = Self.withDisplayKey(model.hints, key: "D", displays: NSScreen.screens.count)
            if showsPreviewsNote { model.hints.insert(.note(PreviewsNote.text), at: 0) }
        }
        return model
    }

    private func launcherModel(_ items: [WindowID]) -> SwitcherModel {
        let byID = catalog.windowsByID
        let apps = catalog.appCatalog.apps
        let appNameCounts = catalog.appNameCounts
        let tabs = catalog.tabService.tabs
        var model = SwitcherModel()
        model.mode = .launcher
        let suggesting = !state.isSearching
        let windowless = items.contains(SearchItemID.quitWindowless) ? windowlessApps() : []
        model.cards = items.compactMap { id -> SwitcherModel.Card? in
            let section = switch (suggesting, SearchItemID.kind(of: id)) {
            case (false, _): SearchGroup(of: id).title
            case (true, .edge): L("In Drawers")
            case (true, _): SearchGroup(of: id) == .tabs ? L("Recent Tabs") : L("Suggestions")
            }
            switch SearchItemID.kind(of: id) {
            case .moreWindows(let count):
                return .moreWindows(count)
            case .app(let index):
                guard apps.indices.contains(index) else { return nil }
                let app = apps[index]
                // Whether it opens the app or a window of it is the hint's ↩ label, not the row's.
                let shared = app.fileName != app.name && (appNameCounts[app.name] ?? 0) > 1
                return .init(id: id, title: app.name, appName: app.name, icon: cache.icon(forApp: app.url.path), image: nil, kind: .onScreen,
                             detail: shared ? app.fileName : nil, section: section)
            case .tab(let index):
                guard tabs.indices.contains(index) else { return nil }
                let tab = tabs[index]
                return .init(id: id, title: tab.title, appName: tab.browser.name, icon: cache.icon(forBundleID: tab.browser.bundleID), image: nil,
                             kind: .onScreen, detail: tab.host, section: section)
            case .edge(let edge):
                guard let entry = stasher.board.entries[edge] else { return nil }
                let window = stashedWindow(edge)
                let title = stashedTitle(edge) ?? entry.appName
                return .init(id: id, title: title, appName: entry.appName,
                             icon: window.flatMap { cache.icon(for: $0.pid) } ?? cache.appIcon(entry.saved),
                             image: nil, kind: .onScreen, detail: title == entry.appName ? nil : entry.appName, section: section,
                             accessory: L("In \(edge.arrow) drawer"))
            case .settings:
                return .init(id: id, title: L("Segue Settings"), appName: "Segue", icon: cache.icon(forApp: Bundle.main.bundlePath),
                             image: nil, kind: .onScreen, detail: nil, section: section, accessory: "⌘ ,")
            case .newWorkspace:
                return .init(id: id, title: L("New Workspace"), appName: "Segue", icon: cache.icon(forApp: Bundle.main.bundlePath),
                             image: nil, kind: .onScreen, detail: L("Place windows and apps, then save"), section: section, accessory: nil)
            case .quitWindowless:
                let names = windowless.map(\.name)
                return .init(id: id, title: L("Quit Apps With No Windows"), appName: "Segue",
                             icon: cache.icon(forApp: Bundle.main.bundlePath), image: nil, kind: .onScreen,
                             detail: names.isEmpty ? L("Every open app has a window") : names.joined(separator: localizedNameSeparator),
                             section: section, accessory: nil)
            case .window:
                guard let w = byID[id] else { return nil }
                let place: String? = switch w.kind {
                case .onScreen: nil
                case .minimized: L("Minimized")
                case .appHidden: L("Hidden")
                case .otherSpace: L("Other desktop")
                }
                // The app's name at the end of a title goes: the icon and the detail say it.
                let title = WindowTitle.withoutAppName(w.title, appName: w.appName)
                if suggesting {
                    return .init(id: id, title: w.appName, appName: w.appName, icon: cache.icon(for: w.pid), image: nil,
                                 kind: w.kind, detail: title.isEmpty || title == w.appName ? nil : title,
                                 section: section, accessory: place)
                }
                return .init(id: id, title: title.isEmpty ? w.appName : title, appName: w.appName, icon: cache.icon(for: w.pid), image: nil,
                             kind: w.kind, detail: title.isEmpty ? nil : w.appName, section: section, accessory: place)
            }
        }
        // Windows with one title in one app read the same: number them, most recently used first.
        if !suggesting {
            let windows = model.cards.indices.filter { SearchItemID.kind(of: model.cards[$0].id) == .window }
            if windows.count > 1 {
                let groups = Dictionary(grouping: windows) { "\(model.cards[$0].title)\u{1}\(model.cards[$0].appName)" }
                for (_, group) in groups where group.count > 1 {
                    for (k, i) in group.sorted().enumerated() {
                        model.cards[i].detail = L("\(model.cards[i].appName) · window \(k + 1) of \(group.count)")
                    }
                }
            }
        }
        if let asked = state.asking, let i = model.cards.firstIndex(where: { $0.id == asked.windowID }) {
            switch asked {
            case .close: model.cards[i].asks = L("Close?")
            case .restart: model.cards[i].asks = L("Restart \(model.cards[i].appName)?")
            case .quit(let id) where SearchItemID.kind(of: id) == .quitWindowless:
                // What it names is what a second return quits.
                askedWindowless = Set(windowless.map(\.pid))
                model.cards[i].asks = windowless.count == 1 ? L("Quit \(windowless[0].name)?") : L("Quit \(windowless.count) apps?")
            case .quit: model.cards[i].asks = L("Quit \(model.cards[i].appName)?")
            case .replaceEdge(_, let edge):
                let app = stasher.board.entries[edge]?.appName ?? ""
                model.cards[i].asks = L("Replace \(edge.arrow) \(app)?")
            case .free(let id):
                if case .edge(let edge) = SearchItemID.kind(of: id) { model.cards[i].asks = L("Free \(edge.arrow)?") }
            }
        }
        model.selectedIndex = state.selectedID.flatMap { id in model.cards.firstIndex { $0.id == id } }
        model.query = state.query
        model.isSearching = state.isSearching
        model.showsSearchBar = true
        if let asked = state.asking {
            model.hints = launcherAskHints(asked, appName: model.cards.first { $0.id == asked.windowID }?.appName)
        } else if !model.cards.isEmpty {
            model.hints = launcherRowHints()
        } else {
            model.hints = [.note(L("Type to find a window, app or browser tab")), .init("esc", L("close"))]
        }
        return model
    }

    private func windowModel(_ items: [WindowID]) -> SwitcherModel {
        let byID = catalog.windowsByID
        var model = SwitcherModel()
        model.cards = items.compactMap { id in
            guard let w = byID[id] else { return nil }
            let asks: String? = switch state.asking {
            case .close(id): L("Close?")
            case .quit(id): L("Quit \(w.appName)?")
            case .restart(id): L("Restart \(w.appName)?")
            default: nil
            }
            return .init(id: id, title: w.title, appName: w.appName, icon: cache.icon(for: w.pid),
                         image: cache.preview(for: id), kind: w.kind, asks: asks)
        }
        model.selectedIndex = state.selectedID.flatMap { id in model.cards.firstIndex { $0.id == id } }
        model.hints = Self.windowHoldHints(asking: state.asking, appName: model.selected?.appName,
                                           justActed: state.justActed, showsPreviewsNote: showsPreviewsNote)
        return model
    }

    // MARK: Hints

    static func askingHints(_ key: String, _ label: String) -> [SwitcherModel.Hint] {
        let keeps = L("any other key keeps it")
        return [.init(key, label)] + (keeps.isEmpty ? [] : [.note(keeps)]) + [.init("esc", L("go back"))]
    }

    static func windowHoldHints(asking: SwitcherState.Asking?, appName: String?, justActed: Bool,
                                showsPreviewsNote: Bool = false) -> [SwitcherModel.Hint] {
        switch asking {
        case .close: return askingHints("W", L("again to close it"))
        case .quit: return askingHints("Q", appName.map { L("again to quit \($0)") } ?? L("again to quit the app"))
        case .restart: return askingHints("R", appName.map { L("again to restart \($0)") } ?? L("again to restart the app"))
        case .replaceEdge, .free, nil:
            if justActed { return [.init("⌘", L("release to close")), .init("Tab", L("choose another")), .init("esc", L("cancel"))] }
            var hints: [SwitcherModel.Hint] = [.init("⌘", L("release to switch")), .init("esc", L("cancel"))]
            if showsPreviewsNote { hints.append(.note(L("Previews: Settings › Switcher"))) }
            return hints + [.init("Tab", L("next")), .init("←↑↓→", L("move")), .init("M", L("minimize")),
                            .init("W ×2", L("close")), .init("Q ×2", L("quit")), .init("R ×2", L("restart"))]
        }
    }

    /// With more than one display, the display key goes second, after what releasing does, so
    /// it's still there when the bar is too narrow for every hint (it drops them from the end).
    static func withDisplayKey(_ hints: [SwitcherModel.Hint], key: String, displays: Int) -> [SwitcherModel.Hint] {
        guard displays > 1 else { return hints }
        var hints = hints
        hints.insert(SwitcherModel.Hint(key, L("other display")), at: min(1, hints.count))
        return hints
    }

    static func workspaceSwitcherHints(saveCardSelected: Bool, saveNumber: Int?, askingDelete: Int?, justDeleted: Bool = false,
                                       canUndo: Bool = false, otherDisplay: Bool = false) -> [SwitcherModel.Hint] {
        if let n = askingDelete { return askingHints("⌫", L("again to delete \(n)")) }
        if justDeleted { return [.init("⌥", L("release to close")), .init("Tab", L("choose another")), .init("esc", L("cancel"))] }
        var hints: [SwitcherModel.Hint] = switch (saveCardSelected, saveNumber) {
        case (true, nil): [.note(L("All 9 are used: select a workspace and press S to replace it")), .init("esc", L("cancel"))]
        // N is on every card, so the composer can be found from any of them. On the save
        // card, "release to save" is short so N still fits beside D on a one-card panel.
        case (true, _): [.init("⌥", L("release to save")), .init("N", L("compose one")), .init("esc", L("cancel"))]
        case (false, _) where otherDisplay:
            [.init("⌥", L("release to restore, resized for this display")), .init("S", L("save this screen's layout for this display")),
             .init("N", L("compose one")), .init("esc", L("cancel"))]
        case (false, _):
            [.init("⌥", L("release to bring it back")), .init("S", L("replace it with this screen")),
             .init("N", L("compose one")), .init("esc", L("cancel"))]
        }
        // Early, as the display key: a narrow bar drops hints from the end.
        if canUndo { hints.insert(.init("Z", L("undo")), at: 1) }
        return hints
    }

    private func launcherRowHints() -> [SwitcherModel.Hint] {
        guard let id = state.selectedID else { return [] }
        let kind = SearchItemID.kind(of: id)
        if kind == .settings || kind == .newWorkspace { return [.init("↩", L("open"))] }
        if kind == .quitWindowless { return [.init("↩", L("quit them"))] }
        if SearchItemID.isMoreWindows(id) { return [.init("↩", L("show"))] }
        if case .edge(let edge) = kind { return stashedRowHints(edge) }
        let target = launcherRowApp(id)
        let running = target?.running != nil
        let isTab = if case .tab = kind { true } else { false }
        let hasWindow = kind == .window || (running && !isTab)
        let enter = switch kind {
        case .window: L("switch")
        case .app where running: L("open a window")
        default: L("open")
        }
        var hints: [SwitcherModel.Hint] = [.init("↩", enter)]
        if kind == .window {
            hints.append(.init("⌘W", L("close")))
            hints.append(.init("⌘M", L("minimize")))
        }
        if hasWindow {
            hints.append(.init("⌘Q", L("quit")))
            hints.append(.init("⌘R", L("restart")))
        }
        if target != nil { hints.append(.init("⌘N", L("new window"))) }
        if catalog.isBrowser(target?.bundleID) { hints.append(.init("⌘⇧N", L("private window"))) }
        if hasWindow, let keys = hotkeys.snapSharedKeys {
            hints.append(.init(keys, L("snap")))
        }
        if !isTab, let keys = hotkeys.stashSharedKeys {
            hints.append(.init(keys, L("drawer")))
        }
        return hints
    }

    private func stashedRowHints(_ edge: StashEdge) -> [SwitcherModel.Hint] {
        let entry = stasher.board.entries[edge]
        let window = stashedWindow(edge)
        var hints: [SwitcherModel.Hint] = [.init("↩", entry?.isShown == true ? L("switch") : window != nil ? L("slide in") : L("bring it")),
                                           .init("⌘⌫", L("free \(edge.arrow)"))]
        if window != nil {
            hints.append(.init("⌘Q", L("quit")))
            hints.append(.init("⌘R", L("restart")))
        }
        if let keys = hotkeys.stashSharedKeys { hints.append(.init(keys, L("move"))) }
        return hints
    }

    private func launcherAskHints(_ asked: SwitcherState.Asking, appName: String?) -> [SwitcherModel.Hint] {
        switch asked {
        case .close: Self.askingHints("⌘W", L("again to close it"))
        case .restart: Self.askingHints("⌘R", appName.map { L("again to restart \($0)") } ?? L("again to restart the app"))
        case .quit(let id) where SearchItemID.kind(of: id) == .quitWindowless: Self.askingHints("↩", L("again to quit them"))
        case .quit: Self.askingHints("⌘Q", appName.map { L("again to quit \($0)") } ?? L("again to quit the app"))
        case .replaceEdge(_, let edge):
            Self.askingHints(HotkeyRegistry.sharedKeys(hotkeys.stash.filter { $0.edge == edge }.map(\.service)) ?? L("\(edge.arrow) drawer key"),
                             L("again to replace it"))
        case .free(let id):
            Self.askingHints("⌘⌫", Self.edgeArrow(of: id).map { L("again to free \($0)") } ?? L("again to free it"))
        }
    }

    private static func edgeArrow(of id: WindowID) -> String? {
        if case .edge(let edge) = SearchItemID.kind(of: id) { return edge.arrow }
        return nil
    }
}
