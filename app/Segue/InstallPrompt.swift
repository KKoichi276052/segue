import AppKit
import SegueCore
import SegueSystem

/// At launch, offers to move Segue into Applications when it was opened from anywhere else, such
/// as the downloaded disk image or Downloads. It comes before anything else
/// starts: the moved copy is the one that asks for permissions and runs the tour.
@MainActor
enum InstallPrompt {
    /// Asks, and on Move copies Segue, reopens it from Applications and exits. Returns when
    /// Segue stays where it is. Debug builds, which run from the build
    /// folder, never ask, nor does `--data`: the moved copy would open without it, on your own data.
    static func runIfNeeded() {
        #if !DEBUG
        guard Settings.asksToMoveToApplications, CommandLineTools.dataFolder == nil else { return }
        let origin = AppMover.origin()
        guard let plan = InstallPlace.plan(for: origin, home: NSHomeDirectory(),
                                           canWriteSystemApplications: AppMover.canWriteSystemApplications) else { return }
        Log.app.info("opened from \(origin.path, privacy: .public)\(origin.translocated ? " (translocated)" : ""); offering \(plan.destination, privacy: .public)")
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L("Move Segue to Applications?")
        alert.informativeText = body(for: origin)
        alert.addButton(withTitle: L("Move to Applications"))
        alert.addButton(withTitle: L("Not Now"))
        alert.showsSuppressionButton = plan.offersDontAsk
        alert.suppressionButton?.title = L("Don't ask again")
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else {
            if alert.suppressionButton?.state == .on { Settings.asksToMoveToApplications = false }
            return
        }
        do {
            try AppMover.move(plan)
        } catch {
            Log.app.error("move failed: \(String(describing: error), privacy: .public)")
            let failed = NSAlert()
            failed.alertStyle = .warning
            failed.messageText = L("Segue couldn't be moved")
            let reason = (error as? AppMover.Failure) == .otherCopyStillRunning
                ? L("Another Segue is open and didn't quit.") : error.localizedDescription
            failed.informativeText = L("\(reason) Drag Segue into Applications in Finder instead.")
            failed.runModal()
            return
        }
        AppMover.relaunchMoved(plan)
        #endif
    }

    private static func body(for origin: InstallPlace.Origin) -> String {
        if origin.diskImage != nil {
            return L("Segue is running from the disk image. It'll copy itself to Applications, open from there and eject the disk image.")
        }
        guard origin.pathKnown else {
            return L("Segue is running from a downloaded copy. It'll copy itself to Applications and open from there.")
        }
        let folder = FileManager.default.displayName(atPath: (origin.path as NSString).deletingLastPathComponent)
        return L("Segue is running from \(folder). It'll move itself to Applications and open from there.")
    }
}
