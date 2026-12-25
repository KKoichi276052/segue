import AppKit
import ApplicationServices
import CoreGraphics
import SegueCore

/// Reads and requests Segue's permissions.
public enum PermissionsCoordinator {
    public static var macOSMajor: Int { ProcessInfo.processInfo.operatingSystemVersion.majorVersion }

    public static func current() -> PermissionStatus {
        let screenRecording = CGPreflightScreenCaptureAccess()
        SnapshotService.setCachedAllowed(screenRecording)
        return PermissionStatus(
            accessibility: AXIsProcessTrusted(),
            inputMonitoring: CGPreflightListenEventAccess(),
            screenRecording: screenRecording
        )
    }

    /// Asks macOS to show its prompt, which also adds Segue to the pane's list.
    public static func request(_ kind: PermissionKind) {
        Log.permissions.info("requesting \(String(describing: kind), privacy: .public)")
        switch kind {
        case .control:
            let key = "AXTrustedCheckOptionPrompt" as CFString
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
    }

    public static func openSettings(_ kind: PermissionKind) {
        let anchor = kind == .control ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// System Settings' frontmost window on screen, in AppKit coordinates, for placing the drag
    /// helper beside it. Read from the Window Server list: a window's owner and bounds need no
    /// permission (only titles do), so this asks for nothing extra. Nil if Settings isn't open.
    @MainActor
    public static func settingsWindowFrame() -> CGRect? {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: PermissionGuide.settingsBundleID)
            .map(\.processIdentifier))
        guard !pids.isEmpty, let primary = NSScreen.screens.first else { return nil }
        // The on-screen list is front to back, so the first match is the window in front.
        // Sheets and popovers are on other layers or too small to be the main window.
        guard let window = WindowServer.list(onScreenOnly: true).first(where: {
            pids.contains($0.pid) && $0.layer == 0 && $0.bounds.width >= 300 && $0.bounds.height >= 200
        }) else { return nil }
        return PermissionGuide.appKitRect(fromWindowServer: window.bounds, primaryHeight: primary.frame.height)
    }

    public static func describe(_ status: PermissionStatus) -> String {
        "\(PermissionKind.control.paneName(macOSMajor: macOSMajor)) \(status.accessibility ? "granted" : "missing") · "
            + "Input Monitoring \(status.inputMonitoring ? "granted" : "missing") · "
            + "Screen Recording \(status.screenRecording ? "granted" : "missing")"
    }

    /// Quits and opens Segue again, for permissions macOS applies only at launch. A shell waits
    /// for this process to finish quitting (including releasing stashed windows) before reopening.
    @MainActor
    public static func relaunch() {
        let script = """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
            /usr/bin/open "$2"
            """
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }
}
