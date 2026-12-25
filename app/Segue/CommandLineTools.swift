import AppKit
import SegueCore
import SegueSystem
import SegueUI
import UniformTypeIdentifiers

/// Arguments for checks that print and exit, so they can run from a terminal without
/// showing UI, installing an event tap or moving windows.
///
/// Run the binary directly (`Segue.app/Contents/MacOS/Segue --version`). Launched that way,
/// macOS applies the terminal's permissions, not Segue's.
enum CommandLineTools {
    /// `--data <folder>`: where to keep workspaces, drawers and launch history for this launch.
    static var dataFolder: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--data"), i + 1 < args.count, !args[i + 1].hasPrefix("-") else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }

    @MainActor
    static func runIfRequested(_ arguments: [String]) -> Int32? {
        let args = Array(arguments.dropFirst())
        if args.contains("--version") {
            print("Segue \(SegueVersion.string)")
            return 0
        }
        if args.contains("--permissions") {
            print(PermissionsCoordinator.describe(PermissionsCoordinator.current()))
            return 0
        }
        if args.contains("--self-check") {
            var allOK = true
            for check in PrivateAPI.selfCheck() {
                allOK = allOK && check.ok
                print("[\(check.ok ? "ok" : "MISSING")] \(check.name): \(check.detail)")
            }
            return allOK ? 0 : 1
        }
        if args.contains("--dump-windows") {
            _ = NSApplication.shared
            let (cold, coldMs, trusted) = WindowInventory.buildOnce()
            let (warm, warmMs, _) = WindowInventory.buildOnce()
            _ = cold
            print(WindowReport.table(warm))
            print("built in \(fmt(coldMs)) ms cold, \(fmt(warmMs)) ms warm" + (trusted ? "" : " (no Accessibility: Window Server only)"))
            return 0
        }
        if let i = args.firstIndex(of: "--watch-windows") {
            let seconds = i + 1 < args.count ? Double(args[i + 1]) ?? 30 : 30
            watchWindows(seconds: seconds)
            return 0
        }
        if let i = args.firstIndex(of: "--focus") {
            guard i + 1 < args.count, let id = WindowID(args[i + 1]) else {
                return usageError("--focus requires a numeric window id. See --help.")
            }
            return focus(id)
        }
        if let i = args.firstIndex(of: "--render-preview") {
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else {
                return usageError("--render-preview requires an output PNG path. See --help.")
            }
            let sample = args.firstIndex(of: "--sample").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil }
            return renderPreview(args: args, to: args[i + 1], sample: sample)
        }
        if let i = args.firstIndex(of: "--render-tour") {
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else {
                return usageError("--render-tour requires an output PNG path. See --help.")
            }
            let card = args.firstIndex(of: "--card").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "setup"
            let phase = args.firstIndex(of: "--phase").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil }
            return renderTour(to: args[i + 1], card: card, dark: args.contains("--dark"), phase: phase.map { CGFloat($0) })
        }
        if let i = args.firstIndex(of: "--render-settings") {
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else {
                return usageError("--render-settings requires an output PNG path. See --help.")
            }
            let tab = args.firstIndex(of: "--tab").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "about"
            return renderSettings(to: args[i + 1], tab: tab, dark: args.contains("--dark"))
        }
        if args.contains("--bench-search") {
            let sample: Int
            if let i = args.firstIndex(of: "--sample") {
                guard i + 1 < args.count, let n = Int(args[i + 1]), n > 0 else {
                    return usageError("--sample requires a positive integer. See --help.")
                }
                sample = n
            } else {
                sample = 100
            }
            return benchSearch(sample: sample)
        }
        if args.contains("--help") {
            print("""
            Segue \(SegueVersion.string)
              --version        print the version
              --permissions    print which permissions this process has
              --self-check     check the private calls Segue uses (no side effects)
              --dump-windows   print the window list once, with build times
              --watch-windows <s>  keep the live list for s seconds (default 30), print
                               each change, then the CPU time used
              --focus <id>     focus one window (ids from --dump-windows) and time it.
                               Moves focus, and for a window on another Space presses
                               the Move left/right a space shortcut to get there.
              --render-preview <png> [--sample <n>] [--previews off|light|dark] [--query <text> [--launcher [--all-windows]]]
                               draw the switcher offscreen into a PNG, with the real
                               window list (no screen capture) or n made-up windows;
                               --previews off draws made-up windows, here and in every
                               view below, as without Screen Recording, light with
                               pictures of light windows (dark by default);
                               --query searches them, --launcher draws the results as
                               the launcher's list, --all-windows with every window
                               listed, as after Show More Windows
              --render-preview <png> --workspaces | --sample-workspaces <n> [--select <i>] [--ask-delete] [--can-undo] [--displays <n>] [--large [--preview-size small|medium|large]]
                               draw the workspace switcher instead, with the saved
                               workspaces or n made-up ones; --select picks a card
                               (the save card is the last, with made-up windows);
                               --ask-delete shows the delete confirmation on the selected
                               card; --can-undo shows the hints as after a switch;
                               --displays shows them as with n displays;
                               --large adds the large preview. Made-up workspaces of
                               three windows or more have one closed.
              --render-preview <png> --composer arranging|quarters|search|empty
                               draw the workspace composer over the main display with
                               made-up windows: three placed, four windows of one app,
                               three with the search open, or nothing placed yet; the search takes
                               --sample, --query and --all-windows as the launcher does
              --render-preview <png> --assist half|quarter|opening|third|choose
                               draw snap assist over the main display: the left half
                               beside a right half, the quarters left after one, an app
                               opening in the last space, the right ⅔ beside a left ⅓, or
                               the question which window goes into a workspace's space;
                               it takes --sample, --query and --all-windows too
              --render-tour <png> [--card setup|previews|waiting|declined|resumed|fill|restore|finished] [--dark] [--phase 0…1]
                               draw a tour card offscreen into a PNG (no title bar,
                               the animation's first frame): the setup card without
                               control, with only previews left, waiting on the
                               previews restart, with previews turned down, a step
                               picked up after a restart, snap and fill, bringing
                               workspace 1 back, or the last card with previews off
              --render-settings <png> [--tab general|switcher|launcher|windows|stash|workspaces|about] [--dark]
                               draw a Settings pane offscreen into a PNG (no title bar
                               or sidebar; default settings but the keys as set;
                               About by default)
              --bench-search [--sample <n>]
                               time each search keystroke (ranking, reordering and
                               laying out the grid offscreen) for n made-up windows
                               (default 100)
              --no-input       run the app without the hotkey and the event tap
              --data <folder>  run the app with its workspaces, drawers and launch history
                               in this folder instead of yours (scripts/e2e.sh)
              --help           this help
            """)
            return 0
        }
        // Only GUI launch options may fall through into the app; any standalone sub-flag or typo
        // exits 2 instead of silently registering hotkeys and installing the event tap.
        let launchOptions: Set = ["--no-input", "--data"]
        if let unknown = args.first(where: { $0.hasPrefix("--") && !launchOptions.contains($0) }) {
            return usageError("Unknown option \(unknown). See --help.")
        }
        if args.contains("--data"), dataFolder == nil {
            return usageError("--data requires a folder. See --help.")
        }
        return nil
    }

    private static func usageError(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
        return 2
    }

    private static func writePNG(_ image: CGImage, to path: String) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                                UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }
}

extension CommandLineTools {
    /// Runs the live inventory without any UI and prints every change.
    @MainActor
    static func watchWindows(seconds: Double) {
        _ = NSApplication.shared
        let inventory = WindowInventory()
        var previous: [WindowInfo] = []
        let start = ContinuousClock.now
        inventory.onChange = { snapshot in
            let t = fmt((ContinuousClock.now - start).milliseconds / 1000, 2)
            let before = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let after = Dictionary(snapshot.windows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for w in snapshot.windows where before[w.id] == nil { print("\(t)s + \(w.id) \(w.appName) “\(w.title)” (\(w.kind.rawValue))") }
            for w in previous where after[w.id] == nil { print("\(t)s − \(w.id) \(w.appName) “\(w.title)”") }
            for w in snapshot.windows {
                guard let old = before[w.id] else { continue }
                if old.title != w.title { print("\(t)s ~ \(w.id) title “\(old.title)” → “\(w.title)”") }
                if old.kind != w.kind { print("\(t)s ~ \(w.id) \(old.kind.rawValue) → \(w.kind.rawValue)") }
            }
            if previous.map(\.id) != snapshot.windows.map(\.id), let first = snapshot.windows.first {
                print("\(t)s   most recent: \(first.id) \(first.appName) “\(first.title)” (refresh \(fmt(snapshot.refreshMs, 2)) ms)")
            }
            previous = snapshot.windows
        }
        inventory.start()
        print("Watching windows for \(Int(seconds)) s. Open, close, rename, minimize and switch windows.")
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        print(WindowReport.table(inventory.snapshot.windows, focusedID: inventory.snapshot.focusedID))
        let (copies, readMs) = measure { (0..<1000).map { _ in inventory.snapshot.windows } }
        print("reading the list (\(copies[0].count) windows) on the main thread: \(fmt(readMs / 1000, 4)) ms")
        print("\(inventory.snapshot.refreshCount) refreshes; CPU \(fmt(cpu, 3)) s over \(Int(seconds)) s (\(fmt(cpu / seconds * 100, 3))%)")
    }
}

extension CommandLineTools {
    /// Focuses one window the way the switcher does and confirms it.
    @MainActor
    static func focus(_ id: WindowID) -> Int32 {
        _ = NSApplication.shared
        let inventory = WindowInventory()
        inventory.start()
        let deadline = Date().addingTimeInterval(3)
        while inventory.snapshot.windows.isEmpty && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        guard let window = inventory.snapshot.windows.first(where: { $0.id == id }) else {
            print("No window \(id). Run --dump-windows for ids.")
            return 1
        }
        let focuser = WindowFocuser(inventory: inventory)
        var space: SpaceSwitcher.Result?
        let start = ContinuousClock.now
        if window.kind == .otherSpace {
            SpaceSwitcher.moveToSpace(of: window.id) { space = $0 }
            while space == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        } else {
            space = .notNeeded
        }
        var outcome: WindowFocuser.Outcome?
        focuser.focus(window) { outcome = $0 }
        while outcome == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        let confirmed = focuser.confirmFocus(window)
        let total = (ContinuousClock.now - start).milliseconds
        let showing = SpaceRoute.compute(windowSpaces: PrivateAPI.spaces(ofWindow: window.id) ?? [],
                                         displays: PrivateAPI.displaySpaces() ?? []) == nil
        let label = "\(window.appName) (\(window.kind.rawValue)) via \(outcome!.method.rawValue); \(space!)"
        if confirmed != nil && showing {
            print("[ok] \(id) \(label): request \(fmt(outcome!.requestMs)) ms, focus confirmed \(fmt(total)) ms after the start")
            return 0
        }
        if confirmed != nil {
            print("[FAIL] \(id) \(label): focused, but its Space isn't showing")
            return 1
        }
        print("[FAIL] \(id) \(label): not the focused window within 1.5 s (request \(fmt(outcome!.requestMs)) ms)")
        return 1
    }
}

extension CommandLineTools {
    @MainActor
    static func renderPreview(args: [String], to path: String, sample: Int?) -> Int32 {
        _ = NSApplication.shared
        var model = SwitcherModel()
        var content = SampleContent()
        if let i = args.firstIndex(of: "--previews") {
            guard i + 1 < args.count, let previews = SampleContent.Previews(rawValue: args[i + 1]) else {
                return usageError("--previews requires off, light or dark. See --help.")
            }
            content.previews = previews
        }
        if let sample {
            model.cards = content.cards(sample)
        } else {
            let (windows, _, _) = WindowInventory.buildOnce()
            model.cards = windows.map { w in
                .init(id: w.id, title: w.title, appName: w.appName, icon: NSRunningApplication(processIdentifier: w.pid)?.icon,
                      image: nil, kind: w.kind)
            }
        }
        model.selectedIndex = model.cards.count > 1 ? 1 : 0
        model.hints = SwitcherCoordinator.windowHoldHints(asking: nil, appName: nil, justActed: false)
        if let q = args.firstIndex(of: "--query"), q + 1 < args.count {
            let query = args[q + 1]
            let all = model.cards
            let order = SearchIndex(windows: windowInfos(model.cards)).search(query)
            let byID = Dictionary(model.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            model.cards = order.compactMap { byID[$0] }
            model.selectedIndex = model.cards.isEmpty ? nil : 0
            model.query = query
            model.isSearching = true
            model.showsSearchBar = true
            model.hints = [.init("↩", L("switch")), .init("⌘W", L("close")), .init("⌘M", L("minimize")), .init("⌘Q", L("quit")), .init("⌘R", L("restart")),
                           .init("⌘N", L("new window")), .init("⌘⇧N", L("private window")),
                           .init("⌃⌘ HL", L("snap")), .init("⌃⌥ HJKL", L("drawer"))]
            // --launcher: draw the results as the launcher's list.
            if args.contains("--launcher") {
                model.mode = .launcher
                model.cards = searchRows(query, in: all, args: args).map { card in
                    var card = card
                    card.title = WindowTitle.withoutAppName(card.title, appName: card.appName)
                    return card
                }
                // As the launcher does: windows with one title in one app are numbered.
                let groups = Dictionary(grouping: model.cards.indices) { "\(model.cards[$0].title)\u{1}\(model.cards[$0].appName)" }
                for (_, group) in groups where group.count > 1 {
                    for (k, i) in group.sorted().enumerated() {
                        model.cards[i].detail = L("\(model.cards[i].appName) · window \(k + 1) of \(group.count)")
                    }
                }
            }
        }
        if let i = args.firstIndex(of: "--sample-workspaces"), i + 1 < args.count, let n = Int(args[i + 1]) {
            model = workspaceModel(SampleContent.workspaces(n), sample: content, args: args)
        } else if let i = args.firstIndex(of: "--composer"), i + 1 < args.count {
            var composer = composerModel(args[i + 1], content: content)
            if model.isSearching {
                composer.search?.cards = searchRows(model.query, in: content.cards(sample ?? 20), args: args)
                composer.search?.selectedIndex = 0
                composer.search?.query = model.query
                composer.search?.isSearching = true
            }
            guard let screen = NSScreen.screens.first,
                  let image = ComposerOverlayController().renderImage(composer, on: screen),
                  writePNG(image, to: path)
            else { return 1 }
            print("wrote \(path) (\(image.width)×\(image.height) px, the composer)")
            return 0
        } else if let i = args.firstIndex(of: "--assist"), i + 1 < args.count {
            var assist = assistModel(args[i + 1], content: content)
            if model.isSearching {
                assist.search.cards = searchRows(model.query, in: content.cards(sample ?? 20), args: args)
                assist.search.selectedIndex = 0
                assist.search.query = model.query
                assist.search.isSearching = true
            }
            guard let screen = NSScreen.screens.first,
                  let image = AssistOverlayController().renderImage(assist, on: screen),
                  writePNG(image, to: path)
            else { return 1 }
            print("wrote \(path) (\(image.width)×\(image.height) px, snap assist)")
            return 0
        } else if args.contains("--workspaces") {
            let store = WorkspaceStore(url: SwitcherCoordinator.workspacesURL)
            model = workspaceModel(store.recentFirst.compactMap { store.workspaces[$0] }, sample: nil, args: args)
        }
        guard let screen = NSScreen.screens.first,
              let image = SwitcherWindowController().renderImage(model, on: screen),
              writePNG(image, to: path)
        else { return 1 }
        let count = model.mode == .workspaces ? model.workspaces.count : model.cards.count
        print("wrote \(path) (\(image.width)×\(image.height) px, \(count) \(model.mode == .workspaces ? "workspaces" : "cards"))")
        return 0
    }
}

extension CommandLineTools {
    /// The rows the launcher, the composer and snap assist list for `query`, grouped and limited
    /// as they are in the app (--all-windows: after Show More Windows).
    @MainActor
    static func searchRows(_ query: String, in cards: [SwitcherModel.Card], args: [String]) -> [SwitcherModel.Card] {
        let byID = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let order = SearchGroup.arrange(SearchIndex(windows: windowInfos(cards)).search(query, limit: .max),
                                         showsAllWindows: args.contains("--all-windows"))
        return order.compactMap { id in
            if case .moreWindows(let count) = SearchItemID.kind(of: id) { return .moreWindows(count) }
            guard var card = byID[id] else { return nil }
            card.section = SearchGroup.windows.title
            card.detail = card.appName
            return card
        }
    }

    /// Made-up cards for timing: several apps, every kind of window, some Japanese titles.
    @MainActor
    static func sampleCards(_ count: Int) -> [SwitcherModel.Card] {
        let apps = ["Safari", "Zed", "Ghostty", "Finder", "Xcode", "Notes", "Mail", "T3 Code"]
        let kinds: [WindowInfo.Kind] = [.onScreen, .onScreen, .otherSpace, .minimized, .appHidden]
        let icon = NSWorkspace.shared.icon(for: .application)
        return (0..<count).map { i in
            let app = apps[i % apps.count]
            return .init(id: WindowID(i + 1), title: i % 7 == 3 ? "設計メモ — 日本語のタイトル \(i)" : "\(app) window \(i) with a fairly long title", appName: app,
                         icon: icon, image: nil, kind: kinds[i % kinds.count])
        }
    }

    /// The workspace switcher for `list`, most recently used first, during a hold. With
    /// `sample`, made-up workspaces, with the last window of three or more closed; without,
    /// slots are matched to the open windows (no images: this doesn't capture the screen).
    @MainActor
    static func workspaceModel(_ list: [Workspace], sample: SampleContent?, args: [String]) -> SwitcherModel {
        var model = SwitcherModel()
        model.mode = .workspaces
        model.workspacePreview = args.contains("--large") ? .large : .cards
        if let i = args.firstIndex(of: "--preview-size"), args.indices.contains(i + 1),
           let size = SwitcherModel.PreviewSize(rawValue: args[i + 1]) {
            model.previewSize = size
        }
        let windows = sample != nil ? [] : WindowInventory.buildOnce().windows
        let display = NSScreen.screens.first.map(WorkspaceService.displayKey)
        model.workspaces = list.map { saved in
            // As on the main display: its layout, or another display's, fitted.
            let (w, exact) = display.map { saved.narrowed(to: $0) } ?? (saved, true)
            let open = SlotMatcher.match(w.slots, windows: windows)
            return .init(number: w.number, slots: w.slots.enumerated().map { i, slot in
                let path = FileManager.default.fileExists(atPath: slot.appPath) ? slot.appPath
                    : NSWorkspace.shared.urlForApplication(withBundleIdentifier: slot.bundleID)?.path
                let closed = sample != nil ? i == w.slots.count - 1 && w.slots.count > 2 : open[i] == nil
                return .init(unitFrame: slot.unitFrame, appName: slot.appName, title: slot.title,
                             icon: path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .application),
                             image: closed ? nil : sample?.image((slot.appName, slot.title), unit: slot.unitFrame), isOpen: !closed)
            }, otherDisplay: exact ? nil : w.layouts[0].display.name)
        }
        model.selectedIndex = list.isEmpty ? 0 : min(1, list.count - 1)
        model.saveCard = .init(number: (1...9).first { n in !list.contains { $0.number == n } })
        if let i = args.firstIndex(of: "--select"), i + 1 < args.count,
           let index = Int(args[i + 1]) {
            model.selectedIndex = index
        }
        if model.selectedIndex == list.count, model.saveCard.number != nil {
            let content = sample ?? SampleContent(previews: .off)
            model.saveCard.apps = ["Xcode", "Terminal"]
            model.saveCard.covered = ["Finder"]
            model.saveCard.slots = [content.slot(4, CGRect(x: 0, y: 0, width: 0.6, height: 1)),
                                    content.slot(1, CGRect(x: 0.6, y: 0, width: 0.4, height: 1))]
        }
        // --ask-delete: the selected workspace's card asks "Delete N?".
        var asking: Int?
        if args.contains("--ask-delete"), let i = model.selectedIndex, model.workspaces.indices.contains(i) {
            model.workspaces[i].asksDelete = true
            asking = model.workspaces[i].number
        }
        model.hints = SwitcherCoordinator.workspaceSwitcherHints(saveCardSelected: model.selectedIndex == list.count,
                                                       saveNumber: model.saveCard.number, askingDelete: asking, canUndo: args.contains("--can-undo"),
                                                       otherDisplay: model.workspaces.indices.contains(model.selectedIndex ?? -1)
                                                           && model.workspaces[model.selectedIndex ?? 0].otherDisplay != nil)
        // --displays n: the hints as with n displays connected (D for the other display).
        if asking == nil, let i = args.firstIndex(of: "--displays"), i + 1 < args.count, let n = Int(args[i + 1]) {
            model.hints = SwitcherCoordinator.withDisplayKey(model.hints, key: "D", displays: n)
        }
        return model
    }

    /// The workspace composer with made-up windows: arranging three ghosts (Xcode at ⅔
    /// on the right, Terminal and Notes stacked on the left, Xcode selected), the same with the
    /// search open, four Terminal windows in quarters, or empty.
    @MainActor
    static func composerModel(_ step: String, content: SampleContent) -> ComposerOverlayModel {
        var model = ComposerOverlayModel()
        model.title = L("New workspace \(4)")
        let slots = step == "quarters"
            ? [1, 7, 13, 18].enumerated().map { i, window in
                content.slot(window, CGRect(x: 0.5 * CGFloat(i % 2), y: 0.5 * CGFloat(i / 2), width: 0.5, height: 0.5))
            }
            : [content.slot(4, CGRect(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)),
               content.slot(1, CGRect(x: 0, y: 0, width: 1.0 / 3, height: 0.5)),
               content.slot(3, CGRect(x: 0, y: 0.5, width: 1.0 / 3, height: 0.5), isOpen: false)]
        if step != "empty" {
            model.ghosts = (Array(slots.indices.dropFirst()) + [0]).map { i in
                .init(index: i, unitFrame: slots[i].unitFrame, slot: slots[i], selected: i == 0, key: "\(i)")
            }
            model.hints = [.init("A", L("add")), .init("← → ↑ ↓", L("halves, again for ⅔ and ⅓")), .init("U I J K", L("quarters")),
                           .init("F", L("full")), .init(L("⇧ arrows"), L("resize")), .init(L("⌥ arrows"), L("move")),
                           .init("⇥", L("next")), .init("⌫", L("remove")), .init("↩", L("save as \(4)")), .init("esc", L("cancel"))]
        } else {
            model.emptyText = L("Press A to add a window or app")
            model.hints = [.init("A", L("add")), .init("esc", L("cancel"))]
        }
        if step == "search" {
            var search = SwitcherModel()
            search.mode = .composer
            search.composerTitle = L("New workspace \(4) · Add a window or app")
            let icon = SampleContent.icon("Terminal")
            search.cards = [
                .init(id: 1, title: "~/segue", appName: "Ghostty", icon: icon, image: nil, kind: .onScreen, detail: "Ghostty",
                      section: SearchGroup.windows.title, accessory: L("Placed")),
                .init(id: SearchItemID.app(0), title: "Ghostty", appName: "Ghostty", icon: icon, image: nil, kind: .onScreen,
                      section: SearchGroup.apps.title, accessory: L("A window of it, or a new one")),
                .init(id: SearchItemID.app(1), title: "GitHub Desktop", appName: "GitHub Desktop", icon: icon, image: nil, kind: .onScreen,
                      section: SearchGroup.apps.title, accessory: L("Opens when you switch")),
            ]
            search.selectedIndex = 1
            search.query = "gh"
            search.isSearching = true
            search.showsSearchBar = true
            search.hints = [.init("↩", L("add")), .init("▲ ▼", L("choose")), .init("⌘↩", L("save as \(4)")), .init("esc", L("clear"))]
            model.search = search
            model.hints = []
        }
        return model
    }

    /// Snap assist with made-up windows: the left half beside Zed on the right half,
    /// the quarter below a top-left one, Notes opening in a quarter beside a half with the
    /// last quarter to fill, the right ⅔ beside a left ⅓ (Tab goes on to the ⅓s), or which
    /// Terminal window goes into the right half of workspace 2.
    @MainActor
    static func assistModel(_ step: String, content: SampleContent) -> AssistOverlayModel {
        var model = AssistOverlayModel()
        let all = content.cards(SampleContent.windows.count)
        let members: [CGRect] = switch step {
        case "quarter": [CGRect(x: 0, y: 0, width: 0.5, height: 0.5)]
        case "opening": [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)]
        case "third": [CGRect(x: 0, y: 0, width: 1.0 / 3, height: 1)]
        case "choose": [CGRect(x: 0, y: 0, width: 0.5, height: 1)]
        default: [CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
        }
        model.regions = AssistGeometry.regions(around: members)
        model.selectedRegion = model.regions.isEmpty ? nil : 0
        if step == "opening" {
            model.opening = [.init(unitFrame: members[1], text: L("Opening \("Notes")…"))]
        }
        var search = SwitcherModel()
        search.mode = .assist
        if let region = model.regions.first {
            let size = ComposerGeometry.sizeLabel(region)
            search.composerTitle = model.regions.count > 1 ? L("Fill this space · \(size) · \(1) of \(model.regions.count)")
                : L("Fill this space · \(size)")
        }
        search.cards = (step == "choose" ? all.filter { $0.appName == "Terminal" } : Array(all.prefix(8))).map { card in
            var card = card
            card.detail = step == "choose" ? nil : card.appName
            card.section = step == "choose" ? nil : L("Open Windows")
            card.accessory = switch card.kind {
            case .onScreen, .otherSpace: nil
            case .minimized: L("Minimized")
            case .appHidden: L("Hidden")
            }
            return card
        }
        if step == "choose" {
            search.mode = .choose
            search.composerTitle = L("Workspace \(2): which \("Terminal") window goes here? It was “\("storefront — npm run dev")”")
            model.image = search.cards.first?.image
        }
        for i in search.cards.indices { search.cards[i].image = nil }
        search.selectedIndex = 0
        search.showsSearchBar = true
        var hints: [SwitcherModel.Hint] = [.init("↩", L("place"))]
        if step == "choose" {
            search.hints = hints + [.init("▲▼", L("select")), .init("esc", L("leave it out"))]
            model.search = search
            return model
        }
        if model.regions.count > 1 { hints.append(.init("⇥", L("another space"))) }
        hints.append(.init("⌘↩", L("place and save as \(4)")))
        if members.count > 1 { hints.append(.init("⌘Z", L("undo"))) }
        hints.append(.init("esc", L("done")))
        search.hints = hints
        model.search = search
        return model
    }

    @MainActor
    static func windowInfos(_ cards: [SwitcherModel.Card]) -> [WindowInfo] {
        cards.map { WindowInfo(id: $0.id, pid: 0, appName: $0.appName, bundleID: nil, title: $0.title, frame: .zero,
                               isMinimized: false, isAppHidden: false, isOnScreen: true, hasAccessibilityElement: true) }
    }

    /// Times what one search keystroke costs on the main thread (within 16 ms for
    /// 100 windows): ranking, reordering the cards and laying out the grid's layers. The view
    /// isn't in a window, so compositing by the window server isn't included.
    @MainActor
    static func benchSearch(sample: Int) -> Int32 {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { return 1 }
        let all = sampleCards(sample)
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let (index, indexMs) = measure { SearchIndex(windows: windowInfos(all)) }
        let view = SwitcherContentView()
        func layout(_ model: SwitcherModel) {
            _ = view.layout(model: model, visible: screen.visibleFrame, scale: screen.backingScaleFactor)
            view.layoutSubtreeIfNeeded()
            CATransaction.flush()
        }
        var model = SwitcherModel()
        model.cards = all
        model.selectedIndex = 0
        layout(model) // the panel is pre-warmed in the app, so the first layout isn't counted
        // Typed one character at a time, then deleted again, as in daily use.
        let queries = ["safari window", "zed 1", "日本語", "ＳＡＦ", "xcd", "設計メモ 3", "no match here"]
        var samples: [Double] = []
        for query in queries {
            let typed = (1...query.count).map { String(query.prefix($0)) }
            for text in typed + typed.reversed().dropFirst() {
                let (_, ms) = measure {
                    let order = index.search(text)
                    model.cards = order.compactMap { byID[$0] }
                    model.selectedIndex = model.cards.isEmpty ? nil : 0
                    model.query = text
                    model.isSearching = true
                    model.showsSearchBar = true
                    layout(model)
                }
                samples.append(ms)
            }
        }
        guard let stats = Stats(samples) else { return 1 }
        let pass = stats.max <= 16
        print("\(sample) windows; index built in \(fmt(indexMs)) ms")
        print("per keystroke: \(stats.summary)")
        print("[\(pass ? "PASS" : "FAIL")] every keystroke within 16 ms")
        return pass ? 0 : 1
    }
}

extension CommandLineTools {
    /// `--render-tour`: one tour card, as made-up state, into a PNG.
    @MainActor
    static func renderTour(to path: String, card: String, dark: Bool, phase: CGFloat? = nil) -> Int32 {
        _ = NSApplication.shared
        var env = TourEnvironment(listedWindows: 3)
        var tour: Tour
        switch card {
        case "setup":
            env.hasControl = false
            env.previewsOn = false
            tour = Tour(env)
        case "previews", "waiting":
            env.previewsOn = false
            tour = Tour(env)
            if card == "waiting" { tour.markAsked(.screenRecording) }
        case "declined":
            env.hasControl = false
            env.previewsOn = false
            env.previewsDeclined = true
            tour = Tour(env)
        case "resumed":
            tour = Tour(env, restoring: TourProgress(step: 2, completed: [0, 4, 5], skipped: [1]))
        case "fill":
            tour = Tour(env, restoring: TourProgress(step: 3, completed: [0, 1, 2, 4, 5]))
            tour.handle(.assistOpened, in: env)
        case "restore":
            env.savedWorkspaces = [1]
            tour = Tour(env, restoring: TourProgress(step: 5, completed: [0, 4], savedNumber: 1))
        case "finished":
            env.previewsOn = false
            env.previewsDeclined = true
            tour = Tour(env, restoring: TourProgress(step: 3, completed: [0, 2, 4, 5], skipped: [1]))
            tour.handle(.filledBeside, in: env)
            tour.advance()
        default:
            return usageError("Unknown card \(card). See --help.")
        }
        let panel = TourPanel()
        guard let image = panel.renderImage(TourScreen.make(tour, env), appearance: NSAppearance(named: dark ? .darkAqua : .aqua),
                                            phase: phase),
              writePNG(image, to: path)
        else { return 1 }
        print("wrote \(path) (\(image.width)×\(image.height) px, \(card))")
        return 0
    }
}

extension CommandLineTools {
    /// `--render-settings`: one Settings tab, with default settings, into a PNG.
    @MainActor
    static func renderSettings(to path: String, tab name: String, dark: Bool) -> Int32 {
        _ = NSApplication.shared
        let tabs: [String: SettingsModel.Tab] = [
            "general": .general, "switcher": .switcher, "launcher": .launcher, "windows": .windows,
            "stash": .stash, "workspaces": .workspaces, "about": .about,
        ]
        guard let tab = tabs[name] else {
            return usageError("Unknown tab \(name). See --help.")
        }
        // The keys as they're set, without asking whether they registered.
        let model = SettingsModel()
        model.snapGroup = SettingsController.snapGroup
        model.keyGroups = SettingsController.keyGroups { .init(id: $0, label: $1, text: $2) }
        let window = SettingsWindowController(model: model)
        guard let image = window.renderImage(tab: tab, appearance: NSAppearance(named: dark ? .darkAqua : .aqua)),
              writePNG(image, to: path)
        else { return 1 }
        print("wrote \(path) (\(image.width)×\(image.height) px, \(name))")
        return 0
    }
}
