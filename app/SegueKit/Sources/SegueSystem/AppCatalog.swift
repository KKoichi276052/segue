import AppKit
import os
import SegueCore

/// The apps search can open: every app in the usual folders, read
/// off the main thread, again soon after an app is added, removed or renamed there, and again
/// when it's older than a few minutes.
@MainActor
public final class AppCatalog {
    public struct App: Sendable, Equatable {
        public var url: URL
        /// The name Finder shows, in the system's language.
        public var name: String
        /// The bundle's file name without ".app", searched too ("System Settings" when the
        /// name shows in another language).
        public var fileName: String
        public var bundleID: String?
    }

    public private(set) var apps: [App] = []
    /// Called on the main thread when a scan finishes with a different list.
    public var onChange: (() -> Void)?
    private var scannedAt: ContinuousClock.Instant?
    private var scanning = false
    /// An app folder changed while a scan ran, which may have read it before the change.
    private var changedWhileScanning = false
    private let maxAge: Duration = .seconds(300)
    private var stream: FSEventStreamRef?

    /// The folders watched for apps coming and going: the others are under these, or change
    /// only with macOS.
    nonisolated static let watchedFolders: [URL] = nestingFolders

    /// Where apps live, one level deep, plus the Utilities folders. Safari lives in the App
    /// cryptex: /Applications/Safari.app is only a hidden link to it, which the scan skips.
    /// CoreServices/Applications holds Keychain Access, Archive Utility and the like.
    nonisolated static let folders: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                "/System/Cryptexes/App/System/Applications", "/System/Library/CoreServices/Applications"]
            .map { URL(fileURLWithPath: $0) } + [home.appendingPathComponent("Applications")]
    }()

    /// Apps listed one by one, from folders otherwise full of background helpers.
    nonisolated static let singleApps: [URL] = [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]

    /// Folders whose subfolders are read too, one level: where Chromium browsers put the web
    /// apps they install (~/Applications/Chrome Apps.localized, Edge Apps, Brave, Helium…),
    /// and a vendor's folder in /Applications. Spotlight and Raycast find these.
    nonisolated static let nestingFolders: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]

    /// `folders`, then the subfolders of `nestingFolders` that aren't apps or already listed.
    nonisolated static func scannedFolders() -> [URL] {
        let files = FileManager.default
        let listed = Set(folders.map(\.standardizedFileURL.path))
        let nested = nestingFolders.flatMap { folder in
            ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                .filter { url in
                    var isDirectory: ObjCBool = false
                    return url.pathExtension != "app" && !listed.contains(url.standardizedFileURL.path)
                        && files.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
                }
                .sorted { $0.path < $1.path }
        }
        return folders + nested
    }

    public init() {}

    /// Reads the folders again if the list is missing or old.
    public func refreshIfStale() {
        guard !scanning, scannedAt.map({ ContinuousClock.now - $0 > maxAge }) ?? true else { return }
        scanning = true
        let start = ContinuousClock.now
        DispatchQueue.global(qos: .utility).async {
            let found = Self.scan()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.scanning = false
                    self.scannedAt = self.changedWhileScanning ? nil : .now
                    self.changedWhileScanning = false
                    Log.app.info("app catalog: \(found.count) apps in \(fmt((ContinuousClock.now - start).milliseconds), privacy: .public) ms")
                    if found != self.apps {
                        self.apps = found
                        self.onChange?()
                    }
                    if self.scannedAt == nil { self.refreshIfStale() }
                }
            }
        }
    }

    /// Reads the folders again soon after an app is added, removed or renamed in them, so one
    /// installed while Segue runs is found right away (Raycast and Spotlight find it at once).
    public func watchFolders() {
        guard stream == nil else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let paths = Self.watchedFolders.map(\.path)
        // Changes come a second late, together, so copying an app in reads the folders once or twice.
        guard let stream = FSEventStreamCreate(nil, { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let changed = (unsafeBitCast(eventPaths, to: NSArray.self) as? [String]) ?? []
            // Events were dropped or a watched folder moved: what changed isn't known.
            let unknown = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
            let roots = AppCatalog.watchedFolders.map(\.path)
            let affects = (0..<count).contains { i in
                eventFlags[i] & unknown != 0 || (i < changed.count && AppFolders.affectsCatalog(changed[i], roots: roots))
            }
            guard affects else { return }
            MainActor.assumeIsolated {
                Unmanaged<AppCatalog>.fromOpaque(info).takeUnretainedValue().foldersChanged()
            }
        }, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)) else {
            Log.app.error("app catalog: can't watch the app folders")
            return
        }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            Log.app.error("app catalog: can't start watching the app folders")
            return
        }
        self.stream = stream
    }

    isolated deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    private func foldersChanged() {
        scannedAt = nil
        if scanning { changedWhileScanning = true } else { refreshIfStale() }
    }

    private struct CachedPlist: Sendable {
        var modTime: TimeInterval
        var bundleID: String?
    }

    private nonisolated static let plistCache = OSAllocatedUnfairLock<[String: CachedPlist]>(initialState: [:])

    nonisolated static func scan() -> [App] {
        let files = FileManager.default
        var candidates: [(url: URL, name: String)] = []
        candidates.reserveCapacity(128)
        for folder in scannedFolders() {
            let entries = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.localizedNameKey],
                                                          options: [.skipsHiddenFiles])) ?? []
            for url in entries where url.pathExtension == "app" {
                let shown = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? files.displayName(atPath: url.path)
                let name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
                candidates.append((url, name))
            }
        }
        for url in singleApps where files.fileExists(atPath: url.path) {
            let shown = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? files.displayName(atPath: url.path)
            let name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
            candidates.append((url, name))
        }

        // Read Info.plist directly (never Bundle(url:), to avoid growing CFBundle's process-wide cache),
        // skipping unchanged plists via mtime cache and reading cache misses concurrently.
        let count = candidates.count
        let cachedSnapshot = plistCache.withLock { $0 }
        let bundleIDs = UnsafeMutablePointer<String?>.allocate(capacity: count)
        bundleIDs.initialize(repeating: nil, count: count)
        let modTimes = UnsafeMutablePointer<TimeInterval?>.allocate(capacity: count)
        modTimes.initialize(repeating: nil, count: count)
        defer {
            bundleIDs.deinitialize(count: count)
            bundleIDs.deallocate()
            modTimes.deinitialize(count: count)
            modTimes.deallocate()
        }
        let paths = candidates.map(\.url.path)
        nonisolated(unsafe) let idPtr = bundleIDs
        nonisolated(unsafe) let mtimePtr = modTimes
        DispatchQueue.concurrentPerform(iterations: count) { i in
            let appPath = paths[i]
            let plistPath = appPath + "/Contents/Info.plist"
            var st = stat()
            guard stat(plistPath, &st) == 0 else { return }
            let mtime = TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) * 1e-9
            mtimePtr[i] = mtime
            if let hit = cachedSnapshot[appPath], hit.modTime == mtime {
                idPtr[i] = hit.bundleID
                return
            }
            if let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
               let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                idPtr[i] = dict["CFBundleIdentifier"] as? String
            }
        }

        var nextCache: [String: CachedPlist] = [:]
        nextCache.reserveCapacity(count)
        var seen = Set<String>()
        seen.reserveCapacity(count)
        var apps: [App] = []
        apps.reserveCapacity(count)
        for i in 0..<count {
            let url = candidates[i].url
            let id = bundleIDs[i]
            if let mtime = modTimes[i] { nextCache[paths[i]] = CachedPlist(modTime: mtime, bundleID: id) }
            let fileName = url.deletingPathExtension().lastPathComponent
            // The same app in two places (a Safari stub in /Applications) counts once; two apps
            // sharing a bundle ID under different names (Xcode and Xcode-beta) both show.
            guard seen.insert(id.map { "\($0)/\(fileName)" } ?? url.path).inserted else { continue }
            apps.append(App(url: url, name: candidates[i].name, fileName: fileName, bundleID: id))
        }
        let updatedCache = nextCache
        plistCache.withLock { $0 = updatedCache }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Opens the app, or brings it forward; one that's running with no windows opens one, as
    /// clicking it in the Dock would.
    public func open(_ app: App, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: configuration) { running, error in
            if let error { Log.app.error("open \(app.name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)") }
            let ok = running != nil
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(ok) } }
        }
    }
}
