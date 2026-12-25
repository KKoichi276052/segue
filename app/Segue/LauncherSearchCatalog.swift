import AppKit
import os
import SegueCore
import SegueSystem

/// Owns the search catalog behind the launcher, workspace composer, and snap assist:
/// installed apps, browser tabs, launch history, recent tabs, and the ranked `SearchIndex`es.
@MainActor
final class LauncherSearchCatalog {
    static var launchHistoryURL: URL {
        WorkspaceRepository.workspacesURL.deletingLastPathComponent().appendingPathComponent("launch-history.json")
    }

    let appCatalog = AppCatalog()
    let tabService = BrowserTabService()
    private(set) var listedWindows: [WindowInfo] = []
    /// All windows from the latest inventory snapshot indexed by ID, kept in sync by `updateWindows`.
    private(set) var windowsByID: [WindowID: WindowInfo] = [:]
    /// Windows offered in the composer and snap assist: listed ones on this desktop, not Segue's.
    private(set) var composerWindows: [WindowInfo] = []
    private(set) var searchIndex = SearchIndex(windows: [])
    private var searchIndexDirty = true
    private(set) var composerIndex = SearchIndex(windows: [])
    private(set) var recentTabs = RecentTabs()
    /// Count of installed apps sharing each display name, rebuilt whenever `appCatalog.apps` changes.
    private(set) var appNameCounts: [String: Int] = [:]
    private var cachedAppNames: [String: [String]] = [:]
    private let historyQueue = DispatchQueue(label: "io.github.kkoichi276052.segue.history", qos: .utility)
    private let historyGen = OSAllocatedUnfairLock<Int>(initialState: 0)
    private var launchHistory: LaunchHistory = {
        guard let data = try? Data(contentsOf: launchHistoryURL) else { return LaunchHistory() }
        return (try? JSONDecoder().decode(LaunchHistory.self, from: data)) ?? LaunchHistory()
    }()
    /// Apps that open web pages, for ⌘ ⇧ N; refreshed when the app catalog changes.
    private var browserIDs = LauncherSearchCatalog.readBrowserIDs()
    /// Browsers the launcher has already told the user await Automation consent.
    private var toldAboutConsent: Set<String> = []

    /// Fired when the app catalog changes (so icons & active search UIs refresh).
    var onAppsChanged: (() -> Void)?
    /// Fired when browser tabs change.
    var onTabsChanged: (() -> Void)?
    /// Fired when `browsersAwaitingConsent` changes, for Settings.
    var onBrowserConsentChanged: (() -> Void)?
    /// Fired once per browser awaiting consent so the coordinator can show a HUD notice.
    var onConsentNotice: ((String) -> Void)?

    init() {
        rebuildAppLookups()
        appCatalog.onChange = { [weak self] in
            guard let self else { return }
            browserIDs = Self.readBrowserIDs()
            rebuildAppLookups()
            onAppsChanged?()
        }
        appCatalog.refreshIfStale()
        appCatalog.watchFolders()

        tabService.isEnabled = Settings.searchBrowserTabs
        tabService.onChange = { [weak self] in
            self?.onTabsChanged?()
        }
        tabService.onConsentChange = { [weak self] in
            guard let self else { return }
            let newlyWaiting = tabService.awaitingConsent.filter { !toldAboutConsent.contains($0.bundleID) }
            if !newlyWaiting.isEmpty {
                toldAboutConsent.formUnion(newlyWaiting.map(\.bundleID))
                let names = localizedList(newlyWaiting.map(\.name))
                onConsentNotice?(L("Tabs from \(names) aren't searched yet. Allow access in Segue Settings › Launcher."))
            }
            onBrowserConsentChanged?()
        }
    }

    var browsersAwaitingConsent: [String] { tabService.awaitingConsent.map(\.name) }

    var searchesBrowserTabs: Bool {
        get { tabService.isEnabled }
        set {
            Settings.searchBrowserTabs = newValue
            tabService.isEnabled = newValue
        }
    }

    func allowBrowserTabs() {
        tabService.ask { [weak self] in self?.onBrowserConsentChanged?() }
    }

    func refreshForOpen() {
        appCatalog.refreshIfStale()
        tabService.refresh()
    }

    func isBrowser(_ bundleID: String?) -> Bool {
        bundleID.map(browserIDs.contains) ?? false
    }

    /// Updates `windowsByID`, `listedWindows`, and `composerWindows` from a new inventory snapshot.
    func updateWindows(_ windows: [WindowInfo], hiddenWindowIDs: Set<WindowID>, showsMinimized: Bool) {
        var byID: [WindowID: WindowInfo] = [:]
        byID.reserveCapacity(windows.count)
        for w in windows where byID[w.id] == nil { byID[w.id] = w }
        windowsByID = byID
        listedWindows = windows.filter { !hiddenWindowIDs.contains($0.id) && (showsMinimized || $0.kind != .minimized) }
        let own = ProcessInfo.processInfo.processIdentifier
        composerWindows = listedWindows.filter { $0.kind != .otherSpace && $0.pid != own && $0.bundleID != nil }
    }

    /// Marks the launcher search index dirty so it is rebuilt lazily on the next search query
    /// rather than eagerly on every window change or ⌘ Tab switch.
    func markSearchDirty() {
        searchIndexDirty = true
    }

    /// Rebuilds the launcher search index if anything changed since the last build.
    func ensureSearchIndex(board: StashBoard, stashedTitle: (StashEdge) -> String?) {
        guard searchIndexDirty else { return }
        rebuildSearch(board: board, stashedTitle: stashedTitle)
    }

    /// Rebuilds the launcher search index from listed windows, hidden stash edges, tabs, and apps.
    func rebuildSearch(board: StashBoard, stashedTitle: (StashEdge) -> String?) {
        searchIndexDirty = false
        let stashedApps = Self.stashedAppIDs(in: board)
        let names = cachedAppNames
        let withWindows = Set(listedWindows.compactMap(\.bundleID)).union(stashedApps)
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let own = Bundle.main.bundleIdentifier
        let apps = appCatalog.apps.enumerated().compactMap { i, app -> (SearchIndex.Extra, Bool)? in
            if let id = app.bundleID, withWindows.contains(id) || id == own { return nil }
            return (.init(id: SearchItemID.app(i), title: app.name, subtitle: app.fileName, penalty: 8),
                    app.bundleID.map(running.contains) ?? false)
        }
        .sorted { $0.1 && !$1.1 }.map(\.0)

        let now = Date()
        var boosts: [WindowID: Int] = [:]
        for app in apps {
            guard case .app(let i) = SearchItemID.kind(of: app.id), let id = appCatalog.apps[i].bundleID else { continue }
            let boost = launchHistory.boost(id, at: now)
            if boost > 0 { boosts[app.id] = boost }
        }
        for window in listedWindows {
            guard let id = window.bundleID else { continue }
            let boost = launchHistory.boost(id, at: now) / 2
            if boost > 0 { boosts[window.id] = boost }
        }
        let edges = StashEdge.allCases.compactMap { edge -> SearchIndex.Extra? in
            guard let entry = board.entries[edge], !entry.isShown else { return nil }
            let id = SearchItemID.edge(edge)
            let boost = launchHistory.boost(entry.saved.bundleID, at: now) / 2
            if boost > 0 { boosts[id] = boost }
            return .init(id: id, title: stashedTitle(edge) ?? entry.appName, subtitle: entry.appName, penalty: 0,
                         appNames: names[entry.saved.bundleID] ?? [])
        }
        let tabs = tabService.tabs.enumerated().map { i, tab in
            SearchIndex.Extra(id: SearchItemID.tab(i), title: tab.title, subtitle: "\(tab.browser.name) \(tab.host)", penalty: 4)
        }
        // Searched in both languages whichever one Segue shows, so 設定 / 新しいワークスペース find them too.
        let settings = SearchIndex.Extra(id: SearchItemID.settings, title: "Segue Settings",
                                         subtitle: "Preferences 設定 環境設定", penalty: 10)
        let newWorkspace = SearchIndex.Extra(id: SearchItemID.newWorkspace, title: "New Workspace",
                                             subtitle: "Compose Layout 新しいワークスペース", penalty: 10)
        let quitWindowless = SearchIndex.Extra(id: SearchItemID.quitWindowless, title: "Quit Apps With No Windows",
                                               subtitle: "Windowless Close Idle ウィンドウのないアプリを終了", penalty: 10)
        var extras: [SearchIndex.Extra] = []
        extras.reserveCapacity(edges.count + tabs.count + apps.count + 3)
        extras.append(contentsOf: edges)
        extras.append(contentsOf: tabs)
        extras.append(contentsOf: apps)
        extras.append(settings)
        extras.append(newWorkspace)
        extras.append(quitWindowless)
        searchIndex = SearchIndex(windows: listedWindows, extras: extras, boosts: boosts, appNames: names)
    }

    /// Rebuilds the composer / snap-assist search index: windows on this desktop plus every app.
    func rebuildComposerIndex() {
        let now = Date()
        var boosts: [WindowID: Int] = [:]
        let apps = appCatalog.apps.enumerated().compactMap { i, app -> SearchIndex.Extra? in
            guard let id = app.bundleID, id != Bundle.main.bundleIdentifier else { return nil }
            let boost = launchHistory.boost(id, at: now)
            if boost > 0 { boosts[SearchItemID.app(i)] = boost }
            return .init(id: SearchItemID.app(i), title: app.name, subtitle: app.fileName, penalty: 8)
        }
        for window in composerWindows {
            guard let id = window.bundleID else { continue }
            let boost = launchHistory.boost(id, at: now) / 2
            if boost > 0 { boosts[window.id] = boost }
        }
        composerIndex = SearchIndex(windows: composerWindows, extras: apps, boosts: boosts, appNames: cachedAppNames)
    }

    /// Rebuilds the cached app-name lookup tables whenever the installed app catalog changes.
    private func rebuildAppLookups() {
        let apps = appCatalog.apps
        var counts: [String: Int] = [:]
        counts.reserveCapacity(apps.count)
        var names: [String: [String]] = [:]
        names.reserveCapacity(apps.count)
        for app in apps {
            counts[app.name, default: 0] += 1
            guard let id = app.bundleID else { continue }
            names[id, default: []] += [app.name, app.fileName]
        }
        appNameCounts = counts
        cachedAppNames = names
    }

    /// Launcher suggestions before typing: most-used apps/windows, stashed edges, recent tabs.
    func suggestions(focusedID: WindowID?, board: StashBoard) -> [WindowID] {
        var apps: [String: WindowID] = [:]
        let stashed = Self.stashedAppIDs(in: board)
        for (i, app) in appCatalog.apps.enumerated() {
            if let id = app.bundleID, apps[id] == nil, !stashed.contains(id) { apps[id] = SearchItemID.app(i) }
        }
        let picked = Suggestions.pick(mostUsed: launchHistory.mostUsed(at: Date()), windows: listedWindows,
                                      focusedID: focusedID, apps: apps, excluding: Bundle.main.bundleIdentifier)
        let edges = StashEdge.allCases.filter { board.entries[$0] != nil }.map(SearchItemID.edge)
        return picked + edges + recentTabs.pick(open: tabService.tabs).map(SearchItemID.tab)
    }

    func recordLaunch(_ bundleID: String?, weight: Double = 1) {
        guard let bundleID else { return }
        launchHistory.record(bundleID, at: Date(), weight: weight)
        saveLaunchHistory()
    }

    func recordRecentTab(_ tab: BrowserTabs.Tab) {
        recentTabs.record(tab)
    }

    func forgetHistory() {
        launchHistory = LaunchHistory()
        recentTabs = RecentTabs()
        _ = historyGen.withLock { $0 += 1; return $0 }
        let url = Self.launchHistoryURL
        historyQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
        Log.app.info("launch history: forgotten")
    }

    /// Waits for any queued async launch-history write before the process exits.
    func flushLaunchHistory() {
        historyQueue.sync {}
    }

    private func saveLaunchHistory() {
        let snapshot = launchHistory
        let url = Self.launchHistoryURL
        let gen = historyGen.withLock { $0 += 1; return $0 }
        historyQueue.async { [historyGen] in
            guard historyGen.withLock({ $0 == gen }) else { return }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
            } catch {
                Log.app.error("launch history: couldn't save: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func stashedAppIDs(in board: StashBoard) -> Set<String> {
        Set(board.entries.values.filter { $0.windowID != nil && !$0.isShown }.map(\.saved.bundleID).filter { !$0.isEmpty })
    }

    /// Apps that can open an HTTPS URL, reading Info.plist directly so `CFBundle` cache never grows.
    private static func readBrowserIDs() -> Set<String> {
        guard let page = URL(string: "https://example.com") else { return [] }
        return Set(NSWorkspace.shared.urlsForApplications(toOpen: page).compactMap { url in
            NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String
        })
    }
}
