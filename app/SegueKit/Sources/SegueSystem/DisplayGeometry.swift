import AppKit

/// A display as Accessibility sees it (origin at the top left of the primary display, y
/// down): its whole frame and its visible area, below the menu bar and beside the Dock.
/// Sendable, so it can travel to the Accessibility thread where an `NSScreen` can't.
public struct DisplayArea: Sendable, Equatable {
    public var frame: CGRect
    public var visible: CGRect
    public var name: String

    @MainActor
    public init(_ screen: NSScreen) {
        frame = Self.frameInAX(screen)
        visible = Self.visibleArea(screen)
        name = screen.localizedName
    }

    @MainActor
    public static var all: [DisplayArea] { NSScreen.screens.map(DisplayArea.init) }

    /// A display's visible area (below the menu bar, beside the Dock) in Accessibility
    /// coordinates: origin at the top left of the primary display, y down.
    @MainActor
    public static func visibleArea(_ screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let v = screen.visibleFrame
        return CGRect(x: v.minX, y: primaryHeight - v.maxY, width: v.width, height: v.height)
    }

    /// A display's whole frame in Accessibility coordinates.
    @MainActor
    public static func frameInAX(_ screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let f = screen.frame
        return CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
    }
}

/// Launches or reopens a saved app, falling back from its saved path to its bundle ID when
/// the app was moved or renamed.
@MainActor
enum AppLaunch {
    static func open(appPath: String, bundleID: String, appName: String, activates: Bool, context: String) {
        let url: URL? = if !appPath.isEmpty, FileManager.default.fileExists(atPath: appPath) {
            URL(fileURLWithPath: appPath)
        } else if !bundleID.isEmpty {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        } else {
            nil
        }
        guard let url else {
            Log.app.error("\(context, privacy: .public): couldn't locate \(appName, privacy: .public)")
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = activates
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            if let error {
                Log.app.error("\(context, privacy: .public): couldn't open \(appName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
