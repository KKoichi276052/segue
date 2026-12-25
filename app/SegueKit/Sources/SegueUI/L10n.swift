import Foundation

/// The localized text for `key`, from this module's Localizable.xcstrings.
///
/// Package targets have their own resource bundle, so text has to be looked up in
/// `Bundle.module`; SwiftUI's `Text("…")` and `String(localized:)` without a bundle look in
/// the app's bundle instead and would show English. Use `L("…")` for every user-facing
/// string in this module. Interpolations stay typed: `L("\(count) windows")`.
nonisolated func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}
