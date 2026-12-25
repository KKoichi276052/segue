import AppKit
import Darwin
import SegueCore

/// Moves Segue into an Applications folder and opens it again from there.
/// `InstallPlace` decides whether and where; this finds where Segue is, copies it and relaunches.
@MainActor
public enum AppMover {
    public enum Failure: Error {
        /// Another Segue is open and didn't quit when asked.
        case otherCopyStillRunning
    }

    /// Where the running Segue was opened from. A downloaded app opened where it was downloaded
    /// runs from a hidden copy (App Translocation); the original is found through Security's
    /// private `SecTranslocateCreateOriginalPathForURL`, as LetsMove and Sparkle do.
    public static func origin(of bundle: URL = Bundle.main.bundleURL) -> InstallPlace.Origin {
        let translocated = Translocation.isTranslocated(bundle)
        let original = translocated ? Translocation.original(of: bundle) : bundle
        let path = (original ?? bundle).resolvingSymlinksInPath().standardizedFileURL.path
        return InstallPlace.Origin(path: path, translocated: translocated, pathKnown: original != nil,
                                   diskImage: original.flatMap(diskImage(holding:)))
    }

    /// Whether /Applications can take Segue: an admin account. Otherwise it goes to ~/Applications.
    public static var canWriteSystemApplications: Bool {
        FileManager.default.isWritableFile(atPath: "/Applications")
    }

    /// Copies the running Segue to `plan.destination`, replacing (into the Trash) one already
    /// there after quitting any other Segue, and puts the original in the Trash when the plan
    /// says so. The copy loses its quarantine flag: Gatekeeper already checked this Segue when it
    /// opened, and a quarantined copy that Finder didn't move would be translocated again.
    public static func move(_ plan: InstallPlace.Plan, from source: URL = Bundle.main.bundleURL) throws {
        let files = FileManager.default
        let destination = URL(fileURLWithPath: plan.destination)
        let folder = destination.deletingLastPathComponent()
        try quitOtherCopies()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // Copied beside it first and cleared of quarantine before moving into place, so a failed
        // copy leaves an installed Segue alone.
        let incoming = folder.appendingPathComponent(".\(destination.lastPathComponent).incoming")
        try? files.removeItem(at: incoming)
        try files.copyItem(at: source, to: incoming)
        removeQuarantine(incoming)
        var trashed: NSURL?
        do {
            if files.fileExists(atPath: destination.path) { try files.trashItem(at: destination, resultingItemURL: &trashed) }
            try files.moveItem(at: incoming, to: destination)
        } catch {
            if let trashed = trashed as URL?, !files.fileExists(atPath: destination.path) {
                try? files.moveItem(at: trashed, to: destination)
            }
            try? files.removeItem(at: incoming)
            throw error
        }
        if let original = plan.trashes {
            do { try files.trashItem(at: URL(fileURLWithPath: original), resultingItemURL: nil) } catch {
                Log.app.error("move: the original stays: \(error.localizedDescription, privacy: .public)")
            }
        }
        Log.app.info("moved to \(plan.destination, privacy: .public)")
    }

    /// Opens the moved copy once this process has gone, ejects the disk image the plan names,
    /// and exits. A shell waits for this process, so two Segues never hold the keys at once.
    public static func relaunchMoved(_ plan: InstallPlace.Plan) -> Never {
        let script = """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
            /usr/bin/open "$2"
            [ -z "$3" ] && exit 0
            for _ in 1 2 3 4 5; do /usr/bin/hdiutil detach -quiet "$3" && exit 0; /bin/sleep 1; done
            """
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), plan.destination, plan.ejects ?? ""]
        do { try task.run() } catch {
            Log.app.error("move: couldn't relaunch: \(error.localizedDescription, privacy: .public)")
            NSWorkspace.shared.open(URL(fileURLWithPath: plan.destination))
        }
        exit(0)
    }

    // MARK: Helpers

    /// The mount point of the read-only disk image (or other read-only volume under /Volumes)
    /// holding `url`.
    static func diskImage(holding url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.volumeURLKey, .volumeIsReadOnlyKey]),
              let volume = values.volume?.resolvingSymlinksInPath().standardizedFileURL.path,
              values.volumeIsReadOnly == true, volume.hasPrefix("/Volumes/") else { return nil }
        return volume
    }

    /// Quits any other Segue: the one being replaced, or one opened from elsewhere, which would
    /// hold the same keys as the moved copy.
    private static func quitOtherCopies() throws {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me }
        for app in others { app.terminate() }
        let deadline = ContinuousClock.now + .seconds(5)
        while others.contains(where: { !$0.isTerminated }) && ContinuousClock.now < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        if others.contains(where: { !$0.isTerminated }) { throw Failure.otherCopyStillRunning }
    }

    private static func removeQuarantine(_ bundle: URL) {
        var paths = [bundle.path]
        if let inside = FileManager.default.enumerator(atPath: bundle.path) {
            for case let relative as String in inside { paths.append(bundle.path + "/" + relative) }
        }
        for path in paths { removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }
}

/// Security's App Translocation calls, loaded at run time: they're private.
private enum Translocation {
    private typealias IsTranslocated = @convention(c) (CFURL, UnsafeMutablePointer<Bool>, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> UInt8
    private typealias OriginalPath = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?

    nonisolated(unsafe) private static let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY)

    private static func symbol<T>(_ name: String, as _: T.Type) -> T? {
        guard let security, let sym = dlsym(security, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }

    static func isTranslocated(_ url: URL) -> Bool {
        if let call = symbol("SecTranslocateIsTranslocatedURL", as: IsTranslocated.self) {
            var result = false
            if call(url as CFURL, &result, nil) != 0 { return result }
        }
        return url.path.contains("/AppTranslocation/")
    }

    static func original(of url: URL) -> URL? {
        guard let call = symbol("SecTranslocateCreateOriginalPathForURL", as: OriginalPath.self),
              let original = call(url as CFURL, nil)?.takeRetainedValue() else { return nil }
        return original as URL
    }
}
