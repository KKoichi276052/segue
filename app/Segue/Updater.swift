import AppKit
import Sparkle

/// Updates through Sparkle: a check once a day, on from the start
/// (`SUEnableAutomaticChecks` in Info.plist, so Sparkle never asks), off in Settings › General.
/// Sparkle's own window shows what's new and installs; it checks the update's EdDSA signature
/// (`SUPublicEDKey`) and that it's signed with the same Developer ID as this copy.
///
/// Segue has no Dock icon and its switchers take the keyboard, so a check that finds an update
/// doesn't put a window in front of whatever the user is doing ("gentle reminders"): it shows
/// at once only right after launch, when nothing of Segue's is open; otherwise the menu and
/// Settings say an update is ready, and choosing it opens Sparkle's window.
@MainActor
final class Updater: NSObject {
    private var controller: SPUStandardUpdaterController!
    /// Whether a window of Segue's own is up, such as the tour or a switcher: a found update
    /// waits in the menu then.
    var isBusy: () -> Bool = { false }
    /// The update found and not yet looked at changed: the menu and Settings show it.
    var onChange: (() -> Void)?

    /// The version of an update found by a scheduled check and not yet looked at, such as
    /// "0.2.0"; nil when there's none.
    private(set) var waitingVersion: String?

    /// `start`: false for `--no-input`, the idle measurements, which shouldn't touch the network.
    init(start: Bool) {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: start, updaterDelegate: nil, userDriverDelegate: self)
    }

    /// Check for Updates…, from the menu or Settings; also the way to an update that's waiting.
    func checkNow() {
        // No Dock icon: come forward so Sparkle's window isn't behind the app in front.
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    /// Settings › General's "Check for updates automatically".
    var checksAutomatically: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }
}

extension Updater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        // Right after launch nothing is in the way; later, the update waits in the menu.
        immediateFocus && !isBusy()
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        // Sparkle shows it itself, or a check the user asked for found it: nothing to remind.
        guard !handleShowingUpdate, !state.userInitiated else { return }
        waitingVersion = update.displayVersionString
        onChange?()
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        clearWaiting()
    }

    func standardUserDriverWillFinishUpdateSession() {
        clearWaiting()
    }

    private func clearWaiting() {
        guard waitingVersion != nil else { return }
        waitingVersion = nil
        onChange?()
    }
}
