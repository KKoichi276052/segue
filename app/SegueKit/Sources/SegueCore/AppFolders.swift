import Foundation

/// Which changes in the app folders the app catalog reads the folders again for:
/// an app added, removed or renamed, in a watched folder or one level into it, or an
/// app's Info.plist, which holds its name and ID, written as it's copied in. Changes deeper in
/// a bundle, as an app updating its own files makes all the time, are left alone.
public enum AppFolders {
    /// Whether a change FSEvents reports in `directory` can change the apps found under
    /// `roots`, the folders it watches.
    public static func affectsCatalog(_ directory: String, roots: [String]) -> Bool {
        let parts = directory.split(separator: "/").map(String.init)
        for root in roots {
            let prefix = root.split(separator: "/").map(String.init)
            guard parts.starts(with: prefix) else { continue }
            var rest = Array(parts.dropFirst(prefix.count))
            // An app's Contents folder is where its Info.plist is.
            if rest.count >= 2, rest.last == "Contents", rest[rest.count - 2].hasSuffix(".app") { rest.removeLast() }
            if rest.last?.hasSuffix(".app") == true { rest.removeLast() }
            // The folder itself, or a folder of apps in it (Utilities, Chrome Apps.localized).
            if rest.count <= 1, rest.first?.hasSuffix(".app") != true { return true }
        }
        return false
    }
}
