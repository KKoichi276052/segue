import Foundation

/// Segue's version, shown in the menu and in `--version`: the app's Info.plist, so it's the
/// version `project.yml` sets and updates compare, such as "0.1.0 (1)".
public enum SegueVersion {
    public static let string: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        // Unit tests run in the test runner, which isn't Segue.
        guard let short = info["CFBundleShortVersionString"] as? String,
              Bundle.main.bundleIdentifier?.hasPrefix("io.github.kkoichi276052.segue") == true
        else { return "development build" }
        guard let build = info["CFBundleVersion"] as? String else { return short }
        return "\(short) (\(build))"
    }()
}
