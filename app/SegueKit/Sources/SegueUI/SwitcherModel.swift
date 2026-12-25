import AppKit
import SegueCore

/// What the switcher view shows: windows (⌘ Tab), workspaces (⌥ Tab) or the launcher
/// (⌥ Space).
public struct SwitcherModel {
    /// One hint along the bottom edge: a key, drawn as a keycap, and what it does, such as
    /// "⌘W" and "close". Without a key it's a plain note, such as "No matches".
    public struct Hint: Hashable, Sendable {
        public var key: String?
        public var label: String

        public init(_ key: String?, _ label: String) {
            self.key = key
            self.label = label
        }

        /// A plain note, without a key.
        public static func note(_ label: String) -> Hint { Hint(nil, label) }
    }

    public enum Mode: Sendable {
        case windows
        case workspaces
        /// A search field over a list grouped by kind.
        case launcher
        /// The workspace composer's search: windows and apps to add.
        case composer
        /// Snap assist's search: windows and apps to fill a space.
        case assist
        /// The windows that could fill a workspace's space, when several could.
        case choose
    }



    /// How the workspace switcher shows the selected workspace.
    public enum WorkspacePreview: String, Sendable {
        /// Each card's map is the only preview.
        case cards
        /// A large map of the selected workspace above smaller cards, to try (owner, 2026-11-02).
        case large
    }

    /// How big the large preview is, scaled to the display it shows on.
    public enum PreviewSize: String, Sendable, CaseIterable {
        /// About half the display's width.
        case small
        /// About two thirds of its width, up to 1100 points.
        case medium
        /// As big as fits with a row of small cards underneath: slightly smaller than the
        /// display (owner, 2026-11-03).
        case large

        /// "Small preview", as Settings lists the sizes.
        public var settingsTitle: String {
            switch self {
            case .small: L("Small preview")
            case .medium: L("Medium preview")
            case .large: L("Large preview")
            }
        }

        /// "Small Preview", as the menu lists the sizes.
        public var menuTitle: String {
            switch self {
            case .small: L("Small Preview")
            case .medium: L("Medium Preview")
            case .large: L("Large Preview")
            }
        }
    }

    /// One saved workspace: its number, and its windows at their saved positions.
    public struct WorkspaceCard {
        public struct Slot {
            /// Fractions of the display, origin top left.
            public var unitFrame: CGRect
            public var appName: String
            /// The saved window's title.
            public var title: String
            public var icon: NSImage?
            /// The window's latest cached image, when its window is open and has been captured.
            public var image: CGImage?
            /// Whether a window is open for this slot. When none is, its app opens one when the
            /// workspace is brought back, and the map draws a dashed placeholder.
            public var isOpen: Bool

            nonisolated public init(unitFrame: CGRect, appName: String, title: String = "", icon: NSImage?, image: CGImage? = nil, isOpen: Bool = true) {
                self.unitFrame = unitFrame
                self.appName = appName
                self.title = title
                self.icon = icon
                self.image = image
                self.isOpen = isOpen
            }
        }

        public var number: Int
        /// Front to back.
        public var slots: [Slot]
        /// delete was pressed once on it: it asks "Delete N?".
        public var asksDelete: Bool
        /// The display its layout was arranged on, when it has none for this one: it comes
        /// back fitted.
        public var otherDisplay: String?

        public init(number: Int, slots: [Slot], asksDelete: Bool = false, otherDisplay: String? = nil) {
            self.number = number
            self.slots = slots
            self.asksDelete = asksDelete
            self.otherDisplay = otherDisplay
        }

        /// The apps, in slot order, each once.
        nonisolated public var appNames: [String] {
            var seen = Set<String>()
            return slots.map(\.appName).filter { seen.insert($0).inserted }
        }

        /// The apps, with how many windows an app has when it's more than one: "Terminal ×4".
        nonisolated var countedAppNames: [String] {
            let counts = Dictionary(grouping: slots, by: \.appName).mapValues(\.count)
            return appNames.map { name in counts[name, default: 1] > 1 ? "\(name) ×\(counts[name, default: 1])" : name }
        }
    }

    /// The card after the workspaces that saves the windows you can see.
    public struct SaveCard {
        /// The number it saves as; nil when all nine are used.
        public var number: Int?
        /// The apps of the windows it takes, front to back, each once. Filled while selected.
        public var apps: [String]
        /// The apps of the windows it leaves out as covered, each once.
        public var covered: [String]
        /// The windows it takes, front to back, where they are on the display, so the card
        /// and the large preview can draw the layout it will save. Filled while selected.
        public var slots: [WorkspaceCard.Slot]

        public init(number: Int?, apps: [String] = [], covered: [String] = [], slots: [WorkspaceCard.Slot] = []) {
            self.number = number
            self.apps = apps
            self.covered = covered
            self.slots = slots
        }
    }

    public struct Card: Identifiable {
        public var id: WindowID
        public var title: String
        public var appName: String
        public var icon: NSImage?
        public var image: CGImage?
        public var kind: WindowInfo.Kind
        /// The question the card asks during a ⌘ Tab hold, such as "Close?" or "Quit Zen?";
        /// the same key again does it.
        public var asks: String?
        /// The line under the title instead of the app's name, for a search result that isn't a
        /// window. In the launcher, the grey text after the title: where the row lives, such as
        /// the window's app or the tab's site.
        public var detail: String?
        /// The launcher's group header this row sits under ("Apps"); a header shows where it
        /// changes.
        public var section: String?
        /// The launcher's grey text at the row's right end: only what's out of the ordinary
        /// about the row, such as "Stashed on ←" or "Minimized", so most rows have none.
        public var accessory: String?

        public init(id: WindowID, title: String, appName: String, icon: NSImage?, image: CGImage?, kind: WindowInfo.Kind,
                    asks: String? = nil, detail: String? = nil, section: String? = nil, accessory: String? = nil) {
            self.section = section
            self.accessory = accessory
            self.id = id
            self.title = title
            self.appName = appName
            self.icon = icon
            self.image = image
            self.kind = kind
            self.asks = asks
            self.detail = detail
        }

        /// The row after a search's first windows that lists the other `count`.
        public static func moreWindows(_ count: Int) -> Card {
            Card(id: SearchItemID.moreWindows(count), title: count == 1 ? L("Show 1 more window") : L("Show \(count) more windows"),
                 appName: "", icon: moreIcon, image: nil, kind: .onScreen, section: SearchGroup.windows.title)
        }

        /// A small chevron in the middle of a row icon's square.
        private static let moreIcon = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { square in
            let symbol = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium).applying(.init(paletteColors: [.lightGray])))
            guard let symbol else { return false }
            symbol.draw(in: NSRect(x: square.midX - symbol.size.width / 2, y: square.midY - symbol.size.height / 2,
                                   width: symbol.size.width, height: symbol.size.height))
            return true
        }
    }

    public var mode = Mode.windows
    public var cards: [Card] = []
    /// The workspaces, most recently used first, when `mode` is `.workspaces`.
    public var workspaces: [WorkspaceCard] = []
    /// The save card, after the workspaces, when `mode` is `.workspaces`.
    public var saveCard = SaveCard(number: 1)
    /// The line over the workspace composer's search, when `mode` is `.composer`, `.assist` or `.choose`.
    public var composerTitle = ""
    public var workspacePreview = WorkspacePreview.cards
    public var previewSize = PreviewSize.large
    /// The large preview's size, when the workspace switcher shows one.
    public var largePreview: PreviewSize? { mode == .workspaces && workspacePreview == .large ? previewSize : nil }
    /// Index into `cards`, or into `workspaces` in workspace mode, where `workspaces.count`
    /// is the save card.
    public var selectedIndex: Int?
    public var query = ""
    public var isSearching = false
    /// Whether the search bar shows, even while empty (a search was started).
    public var showsSearchBar = false
    /// Key hints along the bottom edge, most important first: the view drops whole hints from
    /// the end when they don't fit, rather than cutting one off mid-word.
    public var hints: [Hint] = []

    public init() {}

    public var selected: Card? { selectedIndex.flatMap { cards.indices.contains($0) ? cards[$0] : nil } }
}
