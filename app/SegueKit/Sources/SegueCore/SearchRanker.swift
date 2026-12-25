import Foundation

/// Text normalization for search: NFKC (full-width Latin and digits become half-width,
/// half-width katakana becomes full-width), case folding, and katakana folded to hiragana so
/// either kana matches. Diacritics are kept: folding them would also strip Japanese voicing
/// marks (が would match か).
public enum SearchText {
    public static func normalize(_ text: String) -> String {
        let folded = text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
        var scalars = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars {
            if (0x30A1...0x30F6).contains(scalar.value), let hiragana = Unicode.Scalar(scalar.value - 0x60) {
                scalars.append(hiragana)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }
}

/// Ranks windows for a query: window titles and app names.
public struct SearchIndex: Sendable {
    private struct Entry: Sendable {
        var id: WindowID
        var title: [Character]
        /// The app's names: the one it shows, then any others it's known by.
        var app: [[Character]]
    }

    private let entries: [Entry]

    /// Something else search finds besides windows: an app that isn't open, or a
    /// browser tab, under a `SearchItemID`. `penalty` is taken off its score, so a window wins
    /// a tie with it.
    public struct Extra: Sendable {
        public var id: WindowID
        public var title: String
        public var subtitle: String
        public var penalty: Int
        /// Other names its app is known by, searched as the subtitle is.
        public var appNames: [String]

        public init(id: WindowID, title: String, subtitle: String, penalty: Int, appNames: [String] = []) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.penalty = penalty
            self.appNames = appNames
        }
    }

    private struct ExtraEntry: Sendable {
        var entry: Entry
        var penalty: Int
    }

    private let extras: [ExtraEntry]
    /// Points added to a match's score, by ID: how often its app is opened (`LaunchHistory`).
    private let boosts: [WindowID: Int]

    /// `windows` most recently used first; that order breaks ties. `extras` are only found by
    /// a query, never listed when it's empty. `boosts` raise matches you use often. `appNames`
    /// are other names an app is known by, by bundle ID (its file name, its name in another
    /// language), so a window is found by any name its app would be.
    public init(windows: [WindowInfo], extras: [Extra] = [], boosts: [WindowID: Int] = [:],
                appNames: [String: [String]] = [:]) {
        self.boosts = boosts
        entries = windows.map { window in
            Entry(id: window.id, title: Array(SearchText.normalize(window.title)),
                  app: Self.names([window.appName] + (window.bundleID.flatMap { appNames[$0] } ?? [])))
        }
        self.extras = extras.map {
            ExtraEntry(entry: Entry(id: $0.id, title: Array(SearchText.normalize($0.title)), app: Self.names([$0.subtitle] + $0.appNames)),
                       penalty: $0.penalty)
        }
    }

    private static func names(_ names: [String]) -> [[Character]] {
        var seen = Set<String>()
        return names.map(SearchText.normalize).filter { !$0.isEmpty && seen.insert($0).inserted }.map { Array($0) }
    }

    /// How many results search returns at most: a short list of good matches, as a launcher
    /// shows, rather than everything that contains the letters.
    public static let resultLimit = 12

    /// Matching windows, best first. Every word of the query must match the title or app name.
    /// Matches far weaker than the best one are left out, and at most `limit` are returned.
    public func search(_ query: String, limit: Int = SearchIndex.resultLimit) -> [WindowID] {
        let tokens = SearchText.normalize(query).split(whereSeparator: \.isWhitespace).map { Array($0) }
        guard !tokens.isEmpty else { return entries.map(\.id) }
        var scored: [(id: WindowID, score: Int, rank: Int)] = []
        scored.reserveCapacity(entries.count + extras.count)
        func evaluate(_ entry: Entry, penalty: Int, rank: Int) {
            var total = 0
            for token in tokens {
                let title = Self.score(token, in: entry.title)
                let app = entry.app.compactMap { Self.score(token, in: $0) }.max().map { $0 - 5 } // a title match wins a tie
                guard let best = [title, app].compactMap({ $0 }).max() else { return }
                total += best
            }
            scored.append((entry.id, total - penalty + (boosts[entry.id] ?? 0), rank))
        }
        for (rank, entry) in entries.enumerated() { evaluate(entry, penalty: 0, rank: rank) }
        let baseRank = entries.count
        for (offset, extra) in extras.enumerated() { evaluate(extra.entry, penalty: extra.penalty, rank: baseRank + offset) }
        guard let best = scored.map(\.score).max() else { return [] }
        // With a word that starts a name, letters merely scattered through another are noise.
        let floor = best - Self.weakerBy * tokens.count
        return scored.filter { $0.score >= floor }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.rank < $1.rank }
            .prefix(limit).map(\.id)
    }

    /// How far below the best match, per query word, a match can score and still show.
    static let weakerBy = 45

    /// The best way `token` matches `field`, or nil: the whole field, its start, the start of
    /// a word, the first letters of its words, anywhere, or as scattered letters in order.
    /// One Latin letter only matches where a word starts, so "s" finds Safari and System
    /// Settings, not every name with an s in it; one kana or kanji matches anywhere, since
    /// Japanese doesn't put spaces between words.
    static func score(_ token: [Character], in field: [Character]) -> Int? {
        guard !token.isEmpty, token.count <= field.count else { return nil }
        if field == token { return 100 }
        if field.starts(with: token) { return 90 }
        let anywhere = token.count >= 2 || !token[0].isASCII
        var substringAt: Int?
        var i = 0
        while i + token.count <= field.count {
            if field[i] == token[0], field[i..<(i + token.count)].elementsEqual(token) {
                if isWordStart(field, i) { return 80 }
                if substringAt == nil { substringAt = i }
            }
            i += 1
        }
        if token.count >= 2, isInitials(token, of: field) { return 70 }
        if anywhere, let at = substringAt { return 60 - min(at, 20) / 2 }
        // Scattered letters, only for three or more, so short queries don't match everything.
        guard token.count >= 3 else { return nil }
        var t = 0
        var gaps = 0
        var last = -1
        for (j, c) in field.enumerated() where t < token.count && c == token[t] {
            if last >= 0 { gaps += j - last - 1 }
            last = j
            t += 1
        }
        guard t == token.count else { return nil }
        return max(10, 30 - gaps)
    }

    /// Whether the letters are the first letters of words in the field, in order: "ss" for
    /// "System Settings", "vsc" for "Visual Studio Code".
    private static func isInitials(_ token: [Character], of field: [Character]) -> Bool {
        var t = 0
        for (j, c) in field.enumerated() where t < token.count && c == token[t] && isWordStart(field, j) {
            t += 1
        }
        return t == token.count
    }

    private static func isWordStart(_ field: [Character], _ i: Int) -> Bool {
        guard i > 0 else { return true }
        let previous = field[i - 1]
        return !(previous.isLetter || previous.isNumber)
    }
}

/// The launcher's groups: windows, apps and browser tabs, each under its header.
public enum SearchGroup: Int, CaseIterable, Sendable {
    case windows
    case apps
    case tabs

    public init(of id: WindowID) {
        switch SearchItemID.kind(of: id) {
        // A stashed window is listed among the windows, saying its edge.
        case .window, .edge, .moreWindows: self = .windows
        case .app, .settings, .newWorkspace, .quitWindowless: self = .apps
        case .tab: self = .tabs
        }
    }

    public var title: String {
        switch self {
        case .windows: L("Windows")
        case .apps: L("Apps")
        case .tabs: L("Browser Tabs")
        }
    }

    /// The most each group shows at first.
    public var limit: Int {
        switch self {
        case .windows: 5
        case .apps: 5
        case .tabs: 6
        }
    }

    /// Ranked results arranged as the launcher lists them: each group together, at most its
    /// limit, the groups in the order of their best result, so the best result stays first.
    /// Windows past the limit wait behind a `SearchItemID.moreWindows` row in their place, or
    /// are listed too with `showsAllWindows`. `excluded` windows are neither listed nor counted.
    public static func arrange(_ ranked: [WindowID], showsAllWindows: Bool = false,
                               excluding excluded: Set<WindowID> = []) -> [WindowID] {
        var order: [SearchGroup] = []
        var members: [SearchGroup: [WindowID]] = [:]
        for id in ranked where !excluded.contains(id) {
            let group = SearchGroup(of: id)
            if members[group] == nil { order.append(group) }
            members[group, default: []].append(id)
        }
        return order.flatMap { group -> [WindowID] in
            let all = members[group] ?? []
            let hidden = all.count - group.limit
            guard hidden > 0, !(group == .windows && showsAllWindows) else { return all }
            return all.prefix(group.limit) + (group == .windows ? [SearchItemID.moreWindows(hidden)] : [])
        }
    }

    /// The row to select in `rows`, replacing `old` for the same search: the one selected at
    /// `index`, or what took its place. Without an `index`, the first.
    static func selection(in rows: [WindowID], was index: Int?, of old: [WindowID]) -> Int? {
        guard !rows.isEmpty else { return nil }
        guard let index, old.indices.contains(index) else { return 0 }
        return rows.firstIndex(of: old[index]) ?? min(index, rows.count - 1)
    }
}

/// IDs for search results that aren't windows, so the switcher can select and choose
/// them as it does windows. They sit far above real window IDs, which the Window Server hands
/// out counting up from 1.
public enum SearchItemID {
    public enum Kind: Equatable, Sendable {
        case window
        /// An app from the app catalog, by its index there.
        case app(Int)
        /// A browser tab, by its index in the tab list.
        case tab(Int)
        /// "Segue Settings": opens Segue's own settings window, the launcher's way back in
        /// when the menu bar item is hidden.
        case settings
        /// A stash edge with something saved on it: its window, hidden or not,
        /// or the app it brings when it has none.
        case edge(StashEdge)
        /// "New Workspace": opens the workspace composer.
        case newWorkspace
        /// "Quit Apps With No Windows": quits every running app with no window open.
        case quitWindowless
        /// "Show 3 more windows": lists the matching windows past the group's limit.
        case moreWindows(Int)
    }

    static let appBase: WindowID = 0xF000_0000
    static let tabBase: WindowID = 0xE000_0000
    /// The one Segue Settings row.
    public static let settings: WindowID = 0xD000_0000
    static let edgeBase: WindowID = 0xC000_0000
    /// The one New Workspace row.
    public static let newWorkspace: WindowID = 0xB000_0000
    /// The one Quit Apps With No Windows row.
    public static let quitWindowless: WindowID = 0xA000_0000
    static let moreWindowsBase: WindowID = 0x9000_0000
    static let indexMask: WindowID = 0x0FFF_FFFF

    public static func app(_ index: Int) -> WindowID { appBase | WindowID(index) }
    public static func tab(_ index: Int) -> WindowID { tabBase | WindowID(index) }
    public static func moreWindows(_ count: Int) -> WindowID { moreWindowsBase | WindowID(count) }
    public static func edge(_ edge: StashEdge) -> WindowID {
        edgeBase | WindowID(StashEdge.allCases.firstIndex(of: edge) ?? 0)
    }

    /// Whether a row is Show More Windows: choosing it lists the rest instead of closing or adding.
    public static func isMoreWindows(_ id: WindowID?) -> Bool {
        if let id, case .moreWindows = kind(of: id) { true } else { false }
    }

    public static func kind(of id: WindowID) -> Kind {
        switch id & ~indexMask {
        case appBase: .app(Int(id & indexMask))
        case tabBase: .tab(Int(id & indexMask))
        case settings: .settings
        case newWorkspace: .newWorkspace
        case quitWindowless: .quitWindowless
        case moreWindowsBase: .moreWindows(Int(id & indexMask))
        case edgeBase:
            StashEdge.allCases.indices.contains(Int(id & indexMask)) ? .edge(StashEdge.allCases[Int(id & indexMask)]) : .window
        default: .window
        }
    }
}
