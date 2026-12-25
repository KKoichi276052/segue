/// A hotkey written as text, such as "option+space" or "ctrl+opt+s", for `defaults write`.
public struct HotkeySpec: Equatable, Sendable, CustomStringConvertible {
    public enum Modifier: String, CaseIterable, Sendable {
        case control, option, shift, command
    }

    /// A macOS virtual key code (`kVK_*`).
    public var keyCode: UInt32
    public var modifiers: Set<Modifier>

    public init(keyCode: UInt32, modifiers: Set<Modifier>) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let defaultTap = HotkeySpec(keyCode: 49, modifiers: [.option])

    public static func parse(_ text: String) -> HotkeySpec? {
        let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let key = parts.last, let code = keyCodes[key],
              let modifiers = parseModifiers(parts.dropLast()) else { return nil }
        return HotkeySpec(keyCode: code, modifiers: modifiers)
    }

    /// Modifiers alone, such as "ctrl+option", for the move and resize modifiers.
    /// Nil when a part isn't a modifier or there are none.
    public static func parseModifiers(_ text: String) -> Set<Modifier>? {
        parseModifiers(text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) })
    }

    private static func parseModifiers<S: Sequence<String>>(_ parts: S) -> Set<Modifier>? {
        var modifiers: Set<Modifier> = []
        for part in parts {
            switch part {
            case "ctrl", "control", "⌃": modifiers.insert(.control)
            case "opt", "option", "alt", "⌥": modifiers.insert(.option)
            case "shift", "⇧": modifiers.insert(.shift)
            case "cmd", "command", "⌘": modifiers.insert(.command)
            default: return nil
            }
        }
        return modifiers.isEmpty ? nil : modifiers
    }

    /// The hotkey as `defaults` text, such as "ctrl+option+left", which `parse` reads back.
    /// Nil for a key that has no name here.
    public var text: String? {
        guard let name = Self.textNames[keyCode] else { return nil }
        return [Self.modifiersText(modifiers), name].compactMap { $0 }.joined(separator: "+")
    }

    /// Modifiers in canonical display and serialization order.
    private static let orderedModifiers: [(modifier: Modifier, text: String, symbol: String)] = [
        (.control, "ctrl", "⌃"), (.option, "option", "⌥"), (.shift, "shift", "⇧"), (.command, "command", "⌘"),
    ]

    /// Modifiers as `defaults` text, such as "ctrl+option"; nil when there are none.
    public static func modifiersText(_ modifiers: Set<Modifier>) -> String? {
        let names = orderedModifiers.filter { modifiers.contains($0.modifier) }.map(\.text)
        return names.isEmpty ? nil : names.joined(separator: "+")
    }

    /// One name per key code, for `text`: the first of a key's names that `parse` reads.
    static let textNames: [UInt32: String] = {
        var names: [UInt32: String] = [:]
        let preferred = ["return", "grave", "leftbracket", "rightbracket", "backslash"]
        for (name, code) in keyCodes.sorted(by: { $0.key < $1.key }) where names[code] == nil || preferred.contains(name) {
            names[code] = name
        }
        return names
    }()

    /// Modifiers as symbols in the usual order, such as "⌃⌥⇧".
    public static func symbols(_ modifiers: Set<Modifier>) -> String {
        orderedModifiers.filter { modifiers.contains($0.modifier) }.map(\.symbol).joined()
    }

    public var description: String {
        let name = Self.displayNames[keyCode]
            ?? Self.textNames[keyCode].map { $0.count == 1 ? $0.uppercased() : $0.capitalized }
            ?? "key \(keyCode)"
        return Self.symbols(modifiers) + " " + name
    }

    /// Keys with more than one name, or a symbol.
    static let displayNames: [UInt32: String] = [
        36: "Return", 50: "`", 33: "[", 30: "]", 42: "\\",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    /// US-layout key codes (Carbon `kVK_*`).
    static let keyCodes: [String: UInt32] = {
        var codes: [String: UInt32] = [
            "space": 49, "tab": 48, "return": 36, "enter": 36, "escape": 53, "grave": 50, "`": 50,
            "left": 123, "right": 124, "down": 125, "up": 126,
            "minus": 27, "equal": 24, "comma": 43, "period": 47, "slash": 44, "semicolon": 41, "quote": 39,
            "leftbracket": 33, "[": 33, "rightbracket": 30, "]": 30, "backslash": 42, "\\": 42,
        ]
        let letters: [(String, UInt32)] = [
            ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8), ("v", 9),
            ("b", 11), ("q", 12), ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17), ("o", 31), ("u", 32),
            ("i", 34), ("p", 35), ("l", 37), ("j", 38), ("k", 40), ("n", 45), ("m", 46),
            ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("6", 22), ("5", 23), ("9", 25), ("7", 26), ("8", 28), ("0", 29),
        ]
        for (name, code) in letters { codes[name] = code }
        let functionKeys: [UInt32] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        for (i, code) in functionKeys.enumerated() { codes["f\(i + 1)"] = code }
        return codes
    }()
}
