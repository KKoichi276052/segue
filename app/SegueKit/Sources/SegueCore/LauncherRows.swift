import CoreGraphics
import Foundation

/// Window titles in the switcher and launcher.
public enum WindowTitle {
    /// Promote a distinct ending only when peers in the same app share its context.
    public static func switcherLabels(_ windows: [(title: String, app: String)]) -> [Int: (title: String, detail: String)] {
        struct Group: Hashable {
            let app: String
            let prefix: String
        }
        var groups: [Group: [(index: Int, ending: String)]] = [:]
        for (index, window) in windows.enumerated() {
            let title = withoutAppName(window.title, appName: window.app)
            guard let split = separators.compactMap({ title.range(of: $0, options: .backwards) })
                .max(by: { $0.lowerBound < $1.lowerBound }) else { continue }
            let prefix = title[..<split.lowerBound].trimmingCharacters(in: .whitespaces)
            let ending = title[split.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !prefix.isEmpty, !ending.isEmpty else { continue }
            groups[Group(app: window.app, prefix: prefix), default: []].append((index, ending))
        }
        var labels: [Int: (title: String, detail: String)] = [:]
        for (group, peers) in groups where peers.contains(where: { $0.ending != peers.first?.ending }) {
            let detail = "\(group.app) · \(group.prefix)"
            for peer in peers { labels[peer.index] = (peer.ending, detail) }
        }
        return labels
    }

    /// Where a title that's too long is shortened: in the middle on a card, at the end in a row.
    public enum Cut: Sendable { case middle, end }

    /// Labels for long titles of one app that would look the same, or nearly, when shortened at
    /// `cut` to `width`: they keep the words that tell them apart. Other titles have no label
    /// here. `advance` is a character's width.
    public static func distinctLabels(_ windows: [(title: String, app: String)], width: CGFloat, cut: Cut = .middle,
                                      advance: (Character) -> CGFloat) -> [Int: String] {
        let ellipsis = advance("…")
        /// How many characters from the start of `text` fit in `room`.
        func fitting(_ text: some Sequence<Character>, _ room: CGFloat) -> Int {
            var used: CGFloat = 0
            return text.prefix { used += advance($0); return used <= room }.count
        }
        var byApp: [String: [(index: Int, title: [Character])]] = [:]
        for (index, window) in windows.enumerated() where fitting(window.title, width) < window.title.count {
            byApp[window.app, default: []].append((index, Array(window.title)))
        }
        var labels: [Int: String] = [:]

        /// Labels a group of titles that look the same. They share at least `shared` characters.
        func tellApart(_ peers: [(index: Int, title: [Character])], after shared: Int) {
            guard let first = peers.first?.title, peers.contains(where: { $0.title != first }) else { return }
            let common = peers.reduce(first.count) { count, peer in
                zip(first, peer.title).prefix(count).prefix { $0 == $1 }.count
            }
            guard common > shared else { return }
            // Start at the word that differs, unless that's too far back to show the difference.
            let word = first[..<common].lastIndex(where: \.isWhitespace).map { $0 + 1 } ?? 0
            let start = common - word <= 8 ? word : common - 2
            let head = fitting(first, (width - 2 * ellipsis) / 2)
            for (index, title) in peers {
                let whole = title.prefix(fitting(title, width - ellipsis))
                // Room for the start of the title, the difference and a little after it?
                if whole.count >= common + 4 || start <= head {
                    labels[index] = String(whole) + "…"
                    continue
                }
                let lead = title.prefix(head) + "…"
                let room = width - lead.reduce(0) { $0 + advance($1) }
                let rest = title[start...]
                let fits = fitting(rest, room) == rest.count
                labels[index] = String(lead) + (fits ? String(rest) : String(rest.prefix(fitting(rest, room - ellipsis))) + "…")
            }
            for same in Dictionary(grouping: peers, by: { labels[$0.index] }).values where same.count > 1 {
                tellApart(same, after: common)
            }
        }

        for peers in byApp.values where peers.count > 1 {
            // What every title shows at least, less a few characters, so a difference right at the
            // cut ("Window 1…" beside "Window …", "…ev — 80×24" beside "…om — 80×24") doesn't count.
            let side = cut == .middle ? (width - ellipsis) / 2 : width - ellipsis
            let head = max(0, (peers.map { fitting($0.title, side) }.min() ?? 0) - 1)
            let tail = cut == .end ? 0 : max(0, (peers.map { fitting($0.title.reversed(), side) }.min() ?? 0) - 3)
            for same in Dictionary(grouping: peers, by: { $0.title.prefix(head) + $0.title.suffix(tail) }).values where same.count > 1 {
                tellApart(same, after: -1)
            }
        }
        return labels
    }

    private static let separators = [" - ", " – ", " — "]

    /// `title` without its app's name at the end ("frog-dream - Slack" → "frog-dream"), since
    /// the row's icon and grey detail already name the app. Only a name after " - ", " – " or
    /// " — " goes, and a title that is nothing but the name stays as it is.
    public static func withoutAppName(_ title: String, appName: String) -> String {
        guard !appName.isEmpty else { return title }
        for separator in separators {
            guard let range = title.range(of: separator + appName, options: [.caseInsensitive, .anchored, .backwards]) else {
                continue
            }
            let rest = title[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return rest }
        }
        return title
    }
}

/// Scrolling a list of rows that's taller than its viewport.
public enum ListScroll {
    /// The scroll offset from the top that shows `range` (the selected row, with its group's
    /// header when it's the first row under one) in a viewport `viewport` tall over content
    /// `content` tall, moving as little as possible from `offset`. Without a range, `offset`
    /// is only kept within the content.
    public static func offset(_ offset: CGFloat, revealing range: ClosedRange<CGFloat>?, viewport: CGFloat,
                              content: CGFloat) -> CGFloat {
        let most = max(0, content - viewport)
        var result = min(max(offset, 0), most)
        if let range {
            if range.lowerBound < result {
                result = range.lowerBound
            } else if range.upperBound > result + viewport {
                result = range.upperBound - viewport
            }
        }
        return min(max(result, 0), most)
    }
}
