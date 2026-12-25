import AppKit
import SegueCore

/// The guided route to a permission: System Settings on the permission's
/// pane, and the drag helper (PermissionHelperPanel) beside its window while it's in front.
/// Shared by the setup window and the tour; each owns one and tells it whether the
/// permission is granted yet.
@MainActor
public final class GuidedGrant {
    public struct Hooks {
        /// System Settings on the pane.
        public var openSettings: (PermissionKind) -> Void
        /// macOS's own request, which adds Segue to the list.
        public var request: (PermissionKind) -> Void
        public var relaunch: () -> Void
        /// System Settings' frontmost window in AppKit coordinates, or nil if it has none on
        /// screen. Must not need a permission of its own.
        public var settingsWindowFrame: () -> CGRect?
        /// A helper button the owner decides: Add Window Previews, Skip and Done.
        public var perform: (HelperScreen.Action) -> Void
        /// The helper showed (System Settings came in front) or hid.
        public var shown: (Bool) -> Void = { _ in }
        /// The helper is gone: closed with its button, or left behind after the grant.
        public var ended: () -> Void = {}

        public init(openSettings: @escaping (PermissionKind) -> Void, request: @escaping (PermissionKind) -> Void,
                    relaunch: @escaping () -> Void, settingsWindowFrame: @escaping () -> CGRect?,
                    perform: @escaping (HelperScreen.Action) -> Void, shown: @escaping (Bool) -> Void = { _ in },
                    ended: @escaping () -> Void = {}) {
            self.openSettings = openSettings
            self.request = request
            self.relaunch = relaunch
            self.settingsWindowFrame = settingsWindowFrame
            self.perform = perform
            self.shown = shown
            self.ended = ended
        }
    }

    /// Apps that may come in front while a permission is being turned on: System Settings,
    /// and macOS's password and Touch ID dialogs. While another app is in front, the helper hides.
    private static let settingsApps: Set<String> = [
        PermissionGuide.settingsBundleID, "com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent",
    ]

    private let hooks: Hooks
    private var helper: PermissionHelperPanel?
    /// What the helper is about. It stays after the permission is granted, so the helper can
    /// say so, until the user leaves System Settings or dismisses it.
    public private(set) var kind: PermissionKind?
    private var granted = false
    private var helperShown = false
    /// Follows System Settings' window; faster than a status check.
    private var timer: Timer?

    public init(hooks: Hooks) {
        self.hooks = hooks
    }

    public var isActive: Bool { kind != nil }

    /// System Settings on the pane, and the helper beside it.
    public func open(_ kind: PermissionKind, granted: Bool) {
        hooks.openSettings(kind)
        begin(kind, granted: granted)
    }

    /// macOS's own request. If the user follows it to System Settings, the helper shows there too.
    private func askMacOS(_ kind: PermissionKind, granted: Bool) {
        hooks.request(kind)
        begin(kind, granted: granted)
    }

    /// Whether macOS reports the permission granted; the helper says so at once.
    public func update(granted: Bool) {
        guard let kind else { return }
        self.granted = granted
        helper?.update(kind: kind, granted: granted)
    }

    public func stop() {
        guard kind != nil else { return }
        kind = nil
        timer?.invalidate()
        timer = nil
        helper?.hide()
        setShown(false)
        hooks.ended()
    }

    private func begin(_ kind: PermissionKind, granted: Bool) {
        self.kind = kind
        self.granted = granted
        if helper == nil {
            helper = PermissionHelperPanel(callbacks: .init(
                perform: { [weak self] action in self?.helperPressed(action) },
                closed: { [weak self] in self?.stop() }
            ))
        }
        helper?.update(kind: kind, granted: granted)
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.followSettings() }
            }
        }
    }

    private func helperPressed(_ action: HelperScreen.Action) {
        switch action {
        case .addForMe:
            if let kind { askMacOS(kind, granted: granted) }
        case .relaunch: hooks.relaunch()
        case .addPreviews, .skip, .done: hooks.perform(action)
        }
    }

    private func setShown(_ shown: Bool) {
        guard shown != helperShown else { return }
        helperShown = shown
        hooks.shown(shown)
    }

    /// Keeps the helper beside System Settings' window while Settings (or a macOS
    /// authentication dialog) is in front, and out of the way otherwise.
    private func followSettings() {
        guard kind != nil else { return stop() }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        guard Self.settingsApps.contains(front) else {
            helper?.hide()
            setShown(false)
            // Once it's granted, leaving Settings means the user is done with the helper.
            if granted { stop() }
            return
        }
        // An authentication dialog may cover Settings; keep the helper where it is meanwhile.
        if front != PermissionGuide.settingsBundleID { return }
        guard let frame = hooks.settingsWindowFrame() else {
            helper?.hide()
            setShown(false)
            return
        }
        helper?.show(besideSettings: frame)
        setShown(true)
    }
}
