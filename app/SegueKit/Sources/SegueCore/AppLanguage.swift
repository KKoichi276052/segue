/// The language Segue shows, from Settings › General: the Mac's, or one of Segue's own.
///
/// Stored the way macOS stores a per-app language (System Settings › General › Language & Region
/// › Applications): `AppleLanguages` in Segue's own defaults, so either place changes the same
/// setting. It takes effect when Segue starts.
public enum AppLanguage: String, CaseIterable, Sendable {
    /// Whatever the Mac's language list picks, English when it has neither.
    case system
    case english = "en"
    case japanese = "ja"

    /// The language Segue's own `AppleLanguages` names, `.system` when there's none or it's one
    /// Segue doesn't have.
    public init(appleLanguages: [String]?) {
        guard let first = appleLanguages?.first else { self = .system; return }
        switch first.split(whereSeparator: { $0 == "-" || $0 == "_" }).first {
        case "en": self = .english
        case "ja": self = .japanese
        default: self = .system
        }
    }

    /// What to store as Segue's `AppleLanguages`: nil removes it, so the Mac's list applies.
    public var appleLanguages: [String]? {
        self == .system ? nil : [rawValue]
    }

    /// The name in the menu. Each language is named in itself, so it can be found whatever
    /// language Segue is showing.
    public var title: String {
        switch self {
        case .system: L("Same as Mac")
        case .english: "English"
        case .japanese: "日本語"
        }
    }
}
