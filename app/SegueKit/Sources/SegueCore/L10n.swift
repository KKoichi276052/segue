import Foundation

/// The localized text for `key`, from this module's Localizable.xcstrings.
///
/// Package targets have their own resource bundle, so text has to be looked up in
/// `Bundle.module`; SwiftUI's `Text("…")` and `String(localized:)` without a bundle look in
/// the app's bundle instead and would show English. Use `L("…")` for every user-facing
/// string in this module. Interpolations stay typed: `L("\(count) windows")`.
func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

/// Joins names as a sentence list in Segue's language: "Chrome, Edge and Safari" in English,
/// "Chrome、Edge、Safari" in Japanese.
///
/// The language is the one Segue shows its text in, not `Locale.current`, so an English Mac
/// set to show Segue in Japanese still gets a Japanese list.
public func localizedList(_ names: [String]) -> String {
    let formatter = ListFormatter()
    formatter.locale = Locale(identifier: Bundle.module.preferredLocalizations.first ?? "en")
    return formatter.string(from: names) ?? names.joined(separator: ", ")
}

/// The separator for a compact run of names, such as a workspace's apps on one line:
/// ", " in English, "、" in Japanese.
public var localizedNameSeparator: String { L(", ") }
