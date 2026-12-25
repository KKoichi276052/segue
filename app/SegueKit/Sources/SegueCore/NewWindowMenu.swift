/// Finding an app's New Window or New Private Window command in its menus,
/// for ⌘ N and ⌘ ⇧ N in the launcher. Segue presses the app's own menu item rather than
/// sending it keys, so the app does what its menu says, whichever app is in front.
public enum NewWindowMenu {
    /// A menu item as read through Accessibility.
    public struct Item: Equatable, Sendable {
        public var title: String
        /// The title of the submenu it's in, when it's not in a top-level menu: Terminal's
        /// ⌘ N is "Basic" under Shell › New Window.
        public var parentTitle: String?
        /// The shortcut's key, uppercase as Accessibility gives it ("N").
        public var commandChar: String?
        /// Accessibility's modifier bits: 0 is ⌘ alone, 1 adds ⇧ (kAXMenuItemModifierShift).
        public var commandModifiers: Int?
        public var isEnabled: Bool

        public init(title: String, parentTitle: String? = nil, commandChar: String? = nil, commandModifiers: Int? = nil,
                    isEnabled: Bool = true) {
            self.title = title
            self.parentTitle = parentTitle
            self.commandChar = commandChar
            self.commandModifiers = commandModifiers
            self.isEnabled = isEnabled
        }
    }

    /// Words in a window command's title, in the languages the owner uses.
    static let windowWords = ["window", "ウインドウ", "ウィンドウ"]
    static let newWords = ["new", "新規", "新しい"]
    /// Words that make a window private: Safari and Firefox "Private", Edge "InPrivate",
    /// Chrome and Arc "Incognito"; Japanese Safari and Chrome.
    static let privateWords = ["private", "incognito", "プライベート", "シークレット"]

    /// Whether a menu item's title (or its parent submenu's) matches a New Window or New Private
    /// Window command. Lets callers skip reading shortcut and enabled attributes for non-matching items.
    public static func matchesTitle(_ title: String, parentTitle: String?, isPrivate: Bool) -> Bool {
        let titles = [title, parentTitle].compactMap { $0?.lowercased() }
        let says = { (words: [String]) in titles.contains { title in words.contains(where: title.contains) } }
        return says(windowWords) && says(newWords) && says(privateWords) == isPrivate
    }

    /// The index of the item that opens a new window, or a private one; nil when there's none.
    /// A new window is an item whose title (or its submenu's) says "new" and "window", not
    /// "private": ⌘ N wins, so Terminal's default profile beats its others. A private window
    /// is one whose title also says "private" or "incognito"; only a browser has one.
    public static func pick(_ items: [Item], isPrivate: Bool) -> Int? {
        var best: (index: Int, score: Int)?
        for (i, item) in items.enumerated() where item.isEnabled {
            guard matchesTitle(item.title, parentTitle: item.parentTitle, isPrivate: isPrivate) else { continue }
            // ⌘ N for a window, ⌘ ⇧ N (Chrome, Safari, Edge) or ⌘ ⇧ P (Firefox) for a private one.
            let usual = item.commandModifiers == (isPrivate ? 1 : 0)
                && (isPrivate ? ["N", "P"] : ["N"]).contains(item.commandChar?.uppercased() ?? "")
            let score = (usual ? 2 : 0) + (item.parentTitle == nil ? 1 : 0)
            if score > (best?.score ?? -1) { best = (i, score) }
        }
        return best?.index
    }
}
