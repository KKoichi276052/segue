/// Whether Segue offers to move itself into an Applications folder at launch, and how.
/// Opened from the downloaded disk image, or from Downloads, Segue runs
/// from a place that goes away (the disk image is ejected) or from the hidden copy macOS makes of
/// a downloaded app (App Translocation); its permissions and Launch at Login are better set up
/// from where it will stay.
public enum InstallPlace {
    /// Where Segue was opened from.
    public struct Origin: Equatable, Sendable {
        /// The app's path as the user sees it: the original when macOS translocated it, if
        /// that could be found, else the path it runs from.
        public var path: String
        /// macOS runs a copy at a hidden, read-only path (App Translocation).
        public var translocated: Bool
        /// `path` is where the app really is; false when it's translocated and the original
        /// couldn't be found.
        public var pathKnown: Bool
        /// The mount point of the read-only disk image the app is on, if it is.
        public var diskImage: String?

        public init(path: String, translocated: Bool = false, pathKnown: Bool = true, diskImage: String? = nil) {
            self.path = path
            self.translocated = translocated
            self.pathKnown = pathKnown
            self.diskImage = diskImage
        }
    }

    /// The move Segue offers.
    public struct Plan: Equatable, Sendable {
        /// Where the app goes, such as /Applications/Segue.app.
        public var destination: String
        /// The disk image to eject once Segue has quit, so it doesn't stay on the desktop.
        public var ejects: String?
        /// The original to put in the Trash after copying: a move, not a second copy left in
        /// Downloads for Spotlight to find.
        public var trashes: String?
        /// Whether the prompt offers "Don't ask again": only where Segue can keep running from,
        /// not a disk image or a translocated copy.
        public var offersDontAsk: Bool
    }

    /// The move to offer, or nil when Segue is already in /Applications or ~/Applications (or a
    /// folder in one).
    ///
    /// - Parameters:
    ///   - home: the user's home folder, for ~/Applications.
    ///   - canWriteSystemApplications: /Applications can take the app (an admin account); when
    ///     not, it goes to ~/Applications.
    public static func plan(for origin: Origin, home: String, canWriteSystemApplications: Bool) -> Plan? {
        let folders = ["/Applications", home + "/Applications"]
        if origin.pathKnown && folders.contains(where: { isInside(origin.path, folder: $0) }) { return nil }
        let name = origin.path.split(separator: "/").last.map(String.init) ?? "Segue.app"
        let folder = canWriteSystemApplications ? folders[0] : folders[1]
        let onDiskImage = origin.diskImage != nil
        return Plan(
            destination: folder + "/" + name,
            ejects: origin.diskImage,
            trashes: origin.pathKnown && !onDiskImage ? origin.path : nil,
            offersDontAsk: !onDiskImage && !origin.translocated
        )
    }

    static func isInside(_ path: String, folder: String) -> Bool {
        let parts = path.split(separator: "/")
        let prefix = folder.split(separator: "/")
        return parts.count > prefix.count && parts.starts(with: prefix)
    }
}
