import Foundation

/// The localized text for `key`, from the app's Localizable.xcstrings. The SegueKit
/// modules have their own `L(_:)` that looks in their own bundle.
func L(_ key: String.LocalizationValue) -> String {
    String(localized: key)
}
