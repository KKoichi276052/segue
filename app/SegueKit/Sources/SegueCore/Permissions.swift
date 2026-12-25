import CoreGraphics

/// Which permissions Segue has.
public struct PermissionStatus: Equatable, Sendable {
    /// Accessibility; shown as Device Control and Data Access on macOS 27. Required: listing,
    /// focusing and the hold-mode event tap.
    public var accessibility: Bool
    /// Input Monitoring. On macOS 27 it came with Device Control and Data Access; on
    /// macOS 26 it may be separate. Recorded, not required.
    public var inputMonitoring: Bool
    /// Screen Recording: window images and the titles of windows on other desktops. Optional.
    public var screenRecording: Bool

    public init(accessibility: Bool, inputMonitoring: Bool, screenRecording: Bool) {
        self.accessibility = accessibility
        self.inputMonitoring = inputMonitoring
        self.screenRecording = screenRecording
    }
}

public enum PermissionKind: Sendable {
    case control
    case screenRecording

    /// The System Settings pane's name on the given macOS major version.
    public func paneName(macOSMajor: Int) -> String {
        switch self {
        case .control: macOSMajor >= 27 ? L("Device Control and Data Access") : L("Accessibility")
        case .screenRecording: L("Screen Recording")
        }
    }

    /// The pane's title as System Settings shows it, under Privacy & Security. Screen
    /// Recording's pane has been "Screen & System Audio Recording" since macOS 15.
    public func settingsPaneTitle(macOSMajor: Int) -> String {
        switch self {
        case .control: paneName(macOSMajor: macOSMajor)
        case .screenRecording: L("Screen & System Audio Recording")
        }
    }

    public var purpose: String {
        switch self {
        case .control:
            L("Lets Segue list your windows, bring the one you pick to the front, and notice when you hold ⌥ and press Tab.")
        case .screenRecording:
            L("Lets Segue show a picture of each window, and the titles of windows on other desktops. Images stay in memory and never leave your Mac. Without it, windows show as their app icon and title.")
        }
    }
}

/// The first-launch flow: control first, then optionally Screen Recording.
public enum PermissionsFlow {
    public enum Step: Equatable, Sendable {
        case control
        case screenRecording
        case done
    }

    public static func step(for status: PermissionStatus, screenRecordingSkipped: Bool) -> Step {
        if !status.accessibility { return .control }
        if !status.screenRecording && !screenRecordingSkipped { return .screenRecording }
        return .done
    }

    /// Warnings for the menu bar item; empty when nothing required is missing. Screen
    /// Recording is optional, so it never warns: the menu offers it as an item instead.
    public static func warnings(for status: PermissionStatus, macOSMajor: Int) -> [String] {
        status.accessibility ? [] : [L("Needs \(PermissionKind.control.paneName(macOSMajor: macOSMajor)) to switch windows")]
    }
}

/// The guided route: System Settings opens on the permission's pane, and a
/// small helper beside it holds Segue's icon to drag into the pane's list.
public enum PermissionGuide {
    /// System Settings' bundle identifier.
    public static let settingsBundleID = "com.apple.systempreferences"

    /// Where the helper goes, in AppKit coordinates (y up), given System Settings' window and
    /// the visible area of its display. Beside the window on the right, its top a little below
    /// the window's toolbar so it sits next to the list; else on the left; else under the
    /// window; else over the window's bottom-left corner (its sidebar). Always inside `visible`.
    public static func helperOrigin(helper: CGSize, settings: CGRect, visible: CGRect,
                                    gap: CGFloat = 12, toolbar: CGFloat = 52) -> CGPoint {
        let besideY = settings.maxY - toolbar - helper.height
        let candidates = [
            CGPoint(x: settings.maxX + gap, y: besideY),
            CGPoint(x: settings.minX - gap - helper.width, y: besideY),
            CGPoint(x: settings.midX - helper.width / 2, y: settings.minY - gap - helper.height),
        ]
        func fitsHorizontally(_ p: CGPoint) -> Bool { p.x >= visible.minX && p.x + helper.width <= visible.maxX }
        let chosen: CGPoint
        if fitsHorizontally(candidates[0]) {
            chosen = candidates[0]
        } else if fitsHorizontally(candidates[1]) {
            chosen = candidates[1]
        } else if candidates[2].y >= visible.minY {
            chosen = candidates[2]
        } else {
            chosen = CGPoint(x: settings.minX + gap, y: settings.minY + gap)
        }
        return clamp(chosen, size: helper, into: visible)
    }

    /// Where the helper ended up relative to Settings, for the arrow that points at it.
    public enum Side: Equatable, Sendable { case right, left, other }

    public static func side(of helper: CGRect, settings: CGRect) -> Side {
        if helper.minX >= settings.maxX { return .right }
        if helper.maxX <= settings.minX { return .left }
        return .other
    }

    /// A Window Server rectangle (origin at the primary display's top left, y down) in AppKit's
    /// coordinates (origin at its bottom left, y up).
    public static func appKitRect(fromWindowServer rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func clamp(_ p: CGPoint, size: CGSize, into visible: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, visible.minX), max(visible.minX, visible.maxX - size.width)),
                y: min(max(p.y, visible.minY), max(visible.minY, visible.maxY - size.height)))
    }
}

/// What the setup window shows: one step at a time, one main action.
public struct SetupScreen: Equatable, Sendable {
    public enum Stage: Equatable, Sendable { case control, screenRecording, ready }

    public enum Action: Equatable, Sendable {
        /// The guided route: the pane, with the drag helper beside it.
        case openSettings
        case relaunch
        case skip
        case notNow
        case done

        public var title: String {
            switch self {
            case .openSettings: L("Open System Settings")
            case .relaunch: L("Relaunch Segue")
            case .skip: L("Skip")
            case .notNow: L("Not Now")
            case .done: L("Done")
            }
        }
    }

    public var stage: Stage
    public var title: String
    public var body: String
    /// Show a spinner: Segue is waiting for the switch to be turned on.
    public var waiting: Bool
    public var primary: Action
    /// Quieter actions under the main one, in order.
    public var secondary: [Action]
    /// "Step 1 of 2"; nil once ready.
    public var progress: String?

    /// - Parameters:
    ///   - requested: permissions the user has asked for here, by either route.
    ///   - revoked: Segue had control and lost it, so the window says that rather than welcome.
    public static func make(status: PermissionStatus, requested: Set<PermissionKind>, screenRecordingSkipped: Bool,
                            revoked: Bool, macOSMajor: Int) -> SetupScreen {
        switch PermissionsFlow.step(for: status, screenRecordingSkipped: screenRecordingSkipped) {
        case .control:
            let pane = PermissionKind.control.settingsPaneTitle(macOSMajor: macOSMajor)
            let asked = requested.contains(.control)
            return SetupScreen(
                stage: .control,
                title: revoked ? L("Segue lost its permission") : L("Command your workspace from the keyboard"),
                body: asked ? L("Waiting for Segue's switch in \(pane)…")
                    : revoked ? L("Turn Segue back on in \(pane) to switch windows again.")
                    : L("Turn on Segue in \(pane) to get started."),
                waiting: asked,
                primary: .openSettings,
                secondary: asked ? [.relaunch, .notNow] : [.notNow],
                progress: L("Step 1 of 2"))
        case .screenRecording:
            let asked = requested.contains(.screenRecording)
            let pane = PermissionKind.screenRecording.settingsPaneTitle(macOSMajor: macOSMajor)
            return SetupScreen(
                stage: .screenRecording,
                title: L("Show window previews?"),
                body: asked ? L("Turn on Segue in \(pane), then relaunch Segue so macOS applies it.")
                    : L("Optional. Segue can show a picture of each window, so similar ones are easy to tell apart."),
                waiting: false,
                primary: asked ? .relaunch : .openSettings,
                secondary: asked ? [.openSettings, .skip] : [.skip],
                progress: L("Step 2 of 2"))
        case .done:
            return SetupScreen(
                stage: .ready,
                title: L("Segue is ready"),
                body: status.screenRecording ? L("Try these keys:")
                    : L("Try these keys. Window previews are off; turn them on any time from the menu bar."),
                waiting: false, primary: .done, secondary: [], progress: nil)
        }
    }
}

/// What the drag helper beside System Settings shows.
public struct HelperScreen: Equatable, Sendable {
    /// How the last drag of Segue's icon ended.
    public enum Drop: Equatable, Sendable {
        /// Something in System Settings' window took it.
        case landed
        /// Nothing took it, or something outside Settings did (a Finder window copies the app).
        case missed
    }

    public enum Action: Equatable, Sendable {
        /// macOS's own request, which adds Segue to the list.
        case addForMe
        case relaunch
        case addPreviews
        case skip
        case done

        public var title: String {
            switch self {
            case .addForMe: L("Add It for Me")
            case .relaunch: L("Relaunch Segue")
            case .addPreviews: L("Add Window Previews")
            case .skip: L("Skip")
            case .done: L("Done")
            }
        }
    }

    public var headline: String
    public var detail: String
    /// The draggable icon.
    public var showsTile: Bool
    public var waiting: Bool
    public var granted: Bool
    public var actions: [Action]

    /// - Parameter stalled: a while has passed with no grant, so offer the fallback.
    public static func make(kind: PermissionKind, granted: Bool, drop: Drop?, stalled: Bool) -> HelperScreen {
        if granted {
            return kind == .control
                ? HelperScreen(headline: L("Segue is ready"), detail: L("Try ⌘ Tab to switch windows."), showsTile: false,
                               waiting: false, granted: true, actions: [.addPreviews, .skip])
                : HelperScreen(headline: L("Window previews are on"), detail: "", showsTile: false,
                               waiting: false, granted: true, actions: [.done])
        }
        switch drop {
        case .landed? where stalled && kind == .control:
            // Segue is in the list, so asking macOS to add it only opens Settings again. With
            // the switch on and still no grant, macOS often applies it only to a new process
            // (a rebuilt or re-signed Segue does this): relaunching is the fix.
            return HelperScreen(
                headline: L("Switch already on?"),
                detail: L("macOS sometimes applies it only after Segue restarts. If it's off, turn it on."),
                showsTile: false, waiting: true, granted: false, actions: [.relaunch])
        case .landed?:
            return HelperScreen(
                headline: L("Now turn on Segue's switch"),
                detail: kind == .screenRecording ? L("Then choose Quit & Reopen when macOS asks.")
                    : L("macOS may ask for your password or Touch ID."),
                showsTile: false, waiting: true, granted: false,
                actions: kind == .screenRecording ? [.relaunch] : [])
        case .missed?:
            return HelperScreen(headline: L("That didn't land"), detail: L("Drop Segue on the list of apps, or click + under the list."),
                                showsTile: true, waiting: false, granted: false, actions: [.addForMe])
        case nil:
            // Stalled: either Segue isn't in the list (Add It for Me), or it is with its switch on
            // and macOS hasn't applied it (Relaunch); the helper can't tell which.
            return HelperScreen(headline: L("Drag Segue into the list"),
                                detail: stalled ? L("Already there with its switch on? Relaunch Segue so macOS applies it.")
                                    : L("Already there? Just turn on its switch."),
                                showsTile: true, waiting: false, granted: false,
                                actions: stalled ? [.addForMe, .relaunch] : [])
        }
    }

    /// Whether a drag that something accepted ended over System Settings' window (AppKit
    /// coordinates). A drop on Finder or the Desktop is also accepted, as a copy, but isn't one.
    public static func drop(accepted: Bool, at point: CGPoint, settings: CGRect?) -> Drop {
        guard accepted, let settings, settings.contains(point) else { return .missed }
        return .landed
    }
}

/// The switchers' note while window previews are off: cards show app
/// icons then, and nothing else says why. A line in the key hints points to Settings ›
/// General, the first few times only, so a speed tool doesn't nag.
public enum PreviewsNote {
    /// How many times a switcher shows the note.
    public static let limit = 3

    /// Whether this showing of a switcher has the note: previews off, a switcher (not the
    /// launcher, whose rows have no pictures), not during the tour (it asks itself), and
    /// fewer than `limit` times so far.
    public static func shows(previewsOn: Bool, timesShown: Int, launcher: Bool, tourRunning: Bool) -> Bool {
        !previewsOn && !launcher && !tourRunning && timesShown < limit
    }

    public static var text: String { L("No window pictures? Turn them on in Settings › Switcher.") }
}

