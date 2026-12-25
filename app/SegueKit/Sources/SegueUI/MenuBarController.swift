import AppKit
import SegueCore

/// What the menu bar item shows. The app fills it in from the services' state.
public struct MenuState: Equatable {
    /// One of Segue's keys, as the Keyboard Shortcuts menu lists it.
    public struct Shortcut: Equatable {
        public var title: String
        /// The key, shown at the item's right edge as menus show shortcuts; nil when off.
        public var key: HotkeySpec?
        /// Said when the pointer rests on it, such as "Press again for ⅔, then ⅓".
        public var toolTip: String?

        public init(_ title: String, key: HotkeySpec?, toolTip: String? = nil) {
            self.title = title
            self.key = key
            self.toolTip = toolTip
        }
    }

    public var warnings: [String] = []
    public var notes: [String] = []
    /// The Keyboard Shortcuts menu, in groups with a separator between them.
    public var shortcuts: [[Shortcut]] = []
    /// The owner hid the icon (Settings › General). It still shows while there's a warning,
    /// so a problem such as a taken key or a lost permission isn't silent.
    public var hidesIcon = false

    /// Whether the item is in the menu bar.
    public var showsIcon: Bool { !hidesIcon || !warnings.isEmpty }

    public init() {}
}

/// The menu bar item: Segue's main permanent UI (it has no Dock icon). When the owner hides
/// it, the launcher's Segue Settings row, or opening Segue again, brings up Settings instead.
public final class MenuBarController: NSObject, NSMenuDelegate {
    public struct Item {
        public var title: String
        public var checked: Bool
        public var action: (() -> Void)?
        /// A submenu instead of an action.
        public var children: [Item]?
        public var isSeparator = false
        public var keyEquivalent: (key: String, modifiers: NSEvent.ModifierFlags)?
        public var toolTip: String?

        public init(_ title: String, checked: Bool = false, action: @escaping () -> Void) {
            self.title = title
            self.checked = checked
            self.action = action
        }

        /// A submenu.
        public init(_ title: String, children: [Item]) {
            self.title = title
            checked = false
            self.children = children
        }

        /// A line that only says something: greyed, and does nothing.
        public static func label(_ title: String) -> Item {
            var item = Item(title, children: [])
            item.children = nil
            return item
        }

        public static var separator: Item {
            var item = Item.label("")
            item.isSeparator = true
            return item
        }
    }

    /// Called just before the menu opens, so the app can refresh its state.
    public var willOpen: () -> Void = {}
    public var mainItems: () -> [Item] = { [] }
    public var debugItems: () -> [Item] = { [] }
    /// A Keyboard Shortcuts item was chosen: the app opens where keys are changed.
    public var editShortcuts: () -> Void = {}
    /// What choosing the warning at an index does, such as opening Settings › Keys for a
    /// key another app has taken; nil leaves it a line that only says something.
    public var warningFix: (Int) -> (() -> Void)? = { _ in nil }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var state = MenuState()
    private var actions: [() -> Void] = []

    public override init() {
        super.init()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()
    }

    public func update(_ state: MenuState) {
        guard state != self.state else { return }
        self.state = state
        updateIcon()
    }

    private func updateIcon() {
        let variant: MenuBarGlyph.Variant = state.warnings.isEmpty ? .running : .warning
        statusItem.button?.image = MenuBarGlyph.image(variant)
        if statusItem.isVisible != state.showsIcon { statusItem.isVisible = state.showsIcon }
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        willOpen()
        menu.removeAllItems()
        actions.removeAll()
        let header = NSMenuItem(title: "Segue \(SegueVersion.string)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        // A warning that Segue can fix is a full-strength item that goes there.
        for (i, line) in state.warnings.enumerated() {
            if let fix = warningFix(i) {
                var item = Item("⚠︎ \(line)", action: fix)
                item.toolTip = line
                menu.addItem(menuItem(item))
            } else {
                menu.addItem(menuItem(.label("⚠︎ \(line)")))
            }
        }
        for line in state.notes { menu.addItem(menuItem(.label(line))) }
        menu.addItem(.separator())
        for item in mainItems() { menu.addItem(menuItem(item)) }
        menu.addItem(.separator())
        if !state.shortcuts.isEmpty {
            menu.addItem(menuItem(Item(L("Keyboard Shortcuts"), children: shortcutItems())))
        }
        let debug = debugItems()
        if !debug.isEmpty { menu.addItem(menuItem(Item("Debug", children: debug))) }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("Quit Segue"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// The Keyboard Shortcuts submenu: each key at the right edge, as menus show shortcuts.
    /// Choosing one opens Settings › Keys to change it.
    private func shortcutItems() -> [Item] {
        var items: [Item] = []
        for group in state.shortcuts where !group.isEmpty {
            if !items.isEmpty { items.append(.separator) }
            for shortcut in group {
                var item = Item(shortcut.title) { [weak self] in self?.editShortcuts() }
                item.keyEquivalent = shortcut.key.flatMap(Self.keyEquivalent)
                item.toolTip = shortcut.toolTip
                items.append(item)
            }
        }
        items.append(.separator)
        items.append(Item(L("Change Keys…")) { [weak self] in self?.editShortcuts() })
        return items
    }

    private func menuItem(_ item: Item) -> NSMenuItem {
        if item.isSeparator { return .separator() }
        let menuItem = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
        menuItem.state = item.checked ? .on : .off
        menuItem.toolTip = item.toolTip
        if let (key, modifiers) = item.keyEquivalent {
            menuItem.keyEquivalent = key
            menuItem.keyEquivalentModifierMask = modifiers
        }
        if let children = item.children {
            let sub = NSMenu()
            for child in children { sub.addItem(self.menuItem(child)) }
            menuItem.submenu = sub
        } else if let action = item.action {
            menuItem.action = #selector(run(_:))
            menuItem.target = self
            menuItem.tag = actions.count
            actions.append(action)
        } else {
            menuItem.isEnabled = false
        }
        return menuItem
    }

    @objc private func run(_ sender: NSMenuItem) {
        guard actions.indices.contains(sender.tag) else { return }
        actions[sender.tag]()
    }

    /// A hotkey as a menu item's key equivalent, so the menu draws it in its shortcut column
    /// with the usual symbols. Nil for a key that has no character here.
    static func keyEquivalent(_ spec: HotkeySpec) -> (key: String, modifiers: NSEvent.ModifierFlags)? {
        guard let name = spec.text?.split(separator: "+").last.map(String.init) else { return nil }
        let functionKey = { (code: Int) in String(UnicodeScalar(UInt16(code)).map(Character.init) ?? " ") }
        let key: String? = switch name {
        case "left": functionKey(NSLeftArrowFunctionKey)
        case "right": functionKey(NSRightArrowFunctionKey)
        case "up": functionKey(NSUpArrowFunctionKey)
        case "down": functionKey(NSDownArrowFunctionKey)
        case "return": "\r"
        case "space": " "
        case "tab": "\t"
        case "escape": "\u{1b}"
        case "grave": "`"
        case "minus": "-"
        case "equal": "="
        case "comma": ","
        case "period": "."
        case "slash": "/"
        case "semicolon": ";"
        case "quote": "'"
        case "leftbracket": "["
        case "rightbracket": "]"
        case "backslash": "\\"
        case let f where f.hasPrefix("f") && Int(f.dropFirst()) != nil:
            functionKey(NSF1FunctionKey + Int(f.dropFirst())! - 1)
        case let c where c.count == 1: c
        default: nil
        }
        guard let key else { return nil }
        var modifiers: NSEvent.ModifierFlags = []
        if spec.modifiers.contains(.control) { modifiers.insert(.control) }
        if spec.modifiers.contains(.option) { modifiers.insert(.option) }
        if spec.modifiers.contains(.shift) { modifiers.insert(.shift) }
        if spec.modifiers.contains(.command) { modifiers.insert(.command) }
        return (key, modifiers)
    }
}
