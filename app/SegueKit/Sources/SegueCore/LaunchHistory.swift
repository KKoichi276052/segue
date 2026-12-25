import Foundation

/// What you open and switch to, so apps you use often rank higher and
/// fill the launcher's suggestions, as Raycast does. Each app keeps a count that fades by half
/// every two weeks: a launcher choice adds 1, a ⌘ Tab switch `switchWeight`. Only bundle IDs,
/// the count and the last use are kept: never titles, tabs or queries.
public struct LaunchHistory: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// The faded count as of `last`.
        public var count: Double
        public var last: Date
    }

    public private(set) var entries: [String: Entry] = [:]

    static let halfLife: TimeInterval = 14 * 24 * 3600
    /// The most a match gains from being used often.
    public static let maxBoost = 20
    /// Entries kept at most; the faintest go first.
    static let capacity = 300
    /// What a ⌘ Tab switch adds: less than a launcher choice, since switching back and forth
    /// is quick and frequent.
    public static let switchWeight = 0.3

    public init() {}

    /// One more use of the app, now: 1 for a launcher choice, `switchWeight` for a switch.
    public mutating func record(_ bundleID: String, at now: Date, weight: Double = 1) {
        entries[bundleID] = Entry(count: count(bundleID, at: now) + weight, last: now)
        if entries.count > Self.capacity {
            let faintest = entries.keys.sorted { count($0, at: now) < count($1, at: now) }
            for key in faintest.prefix(entries.count - Self.capacity) { entries[key] = nil }
        }
    }

    /// The faded count now.
    public func count(_ bundleID: String, at now: Date) -> Double {
        guard let entry = entries[bundleID] else { return 0 }
        let age = max(0, now.timeIntervalSince(entry.last))
        return entry.count * pow(0.5, age / Self.halfLife)
    }

    /// The apps used most, most first, by faded count.
    public func mostUsed(at now: Date) -> [String] {
        let counted: [(id: String, count: Double)] = entries.keys.map { ($0, count($0, at: now)) }
        let used = counted.filter { $0.count >= 0.05 }
        let sorted = used.sorted { a, b in a.count != b.count ? a.count > b.count : a.id < b.id }
        return sorted.map(\.id)
    }

    /// Points for the app's matches: 8 for one recent use, 13 for two, 16 for three, up to
    /// `maxBoost`. Growing with the log of the count, a habit outranks a single use without
    /// one app swamping every query.
    public func boost(_ bundleID: String, at now: Date) -> Int {
        let count = count(bundleID, at: now)
        guard count >= 0.05 else { return 0 }
        return min(Self.maxBoost, Int((8 * log2(1 + count)).rounded()))
    }
}

/// The launcher's suggestions before you type: one row per app, the apps
/// you use most first, then the apps behind your most recent windows to fill in.
public enum Suggestions {
    public static let limit = 6

    /// What to suggest: for each app, its most recent window other than the focused one, or
    /// the app itself when it has no window listed. An app whose only window is the focused
    /// one is left out: you're already there. `windows` most recent first.
    public static func pick(mostUsed: [String], windows: [WindowInfo], focusedID: WindowID?, apps: [String: WindowID],
                            excluding own: String?, limit: Int = Suggestions.limit) -> [WindowID] {
        var picked: [WindowID] = []
        var seen = Set<String>()
        func add(_ bundleID: String) {
            guard picked.count < limit, bundleID != own, seen.insert(bundleID).inserted else { return }
            let appWindows = windows.filter { $0.bundleID == bundleID }
            if let window = appWindows.first(where: { $0.id != focusedID }) {
                picked.append(window.id)
            } else if appWindows.isEmpty, let id = apps[bundleID] {
                picked.append(id)
            }
        }
        for bundleID in mostUsed { add(bundleID) }
        // Not enough history yet: the apps behind the most recent windows.
        for window in windows { if let id = window.bundleID { add(id) } }
        return picked
    }
}

/// Tabs opened from the launcher while Segue runs, most recent first, suggested while they're
/// still open. Kept in memory only and gone when Segue quits: tab addresses never go
/// to disk.
public struct RecentTabs: Sendable, Equatable {
    /// At most this many tab rows under the suggestions.
    public static let limit = 3
    static let capacity = 20

    /// The browser and the tab's address: the same page in the same browser is the same tab.
    public private(set) var keys: [String] = []

    public init() {}

    static func key(_ tab: BrowserTabs.Tab) -> String { tab.browser.bundleID + " " + tab.url }

    public mutating func record(_ tab: BrowserTabs.Tab) {
        let key = Self.key(tab)
        keys.removeAll { $0 == key }
        keys.insert(key, at: 0)
        if keys.count > Self.capacity { keys.removeLast(keys.count - Self.capacity) }
    }

    /// Indices into `open` of remembered tabs that are open, most recent first. A page open
    /// in two tabs is suggested once.
    public func pick(open: [BrowserTabs.Tab], limit: Int = limit) -> [Int] {
        var first: [String: Int] = [:]
        for (i, tab) in open.enumerated() where first[Self.key(tab)] == nil { first[Self.key(tab)] = i }
        return Array(keys.compactMap { first[$0] }.prefix(limit))
    }
}
