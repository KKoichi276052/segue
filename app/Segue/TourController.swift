import AppKit
import SegueCore
import SegueSystem
import SegueUI

/// Runs onboarding: the setup card (control, then window previews, which
/// need a restart), then five real gestures one at a time. It feeds what the user does,
/// through `SwitcherCoordinator.onActivity`, into `Tour`, and shows `TourScreen` in the coach
/// panel. It reads no keys of its own and sends none; every gesture is the real one.
///
/// Progress is saved on every change (`Settings.tourProgress`), so a quit, a restart or a
/// crash pauses the tour; only End Tour, Done, Open Settings and the last card end it.
///
/// A permission is turned on the guided way (`GuidedGrant`): System Settings with the drag
/// helper beside it, the coach panel stepping aside meanwhile so there's one thing to read.
@MainActor
final class TourController {
    /// How long a step's check shows before the next step.
    private static let doneSeconds: TimeInterval = 1.8
    /// How long a step waits with nothing happening before it offers a hint.
    private static let stuckSeconds: TimeInterval = 20

    private let switcher: SwitcherCoordinator
    private let panel = TourPanel()
    private var tour: Tour?
    private var sampler: Timer?
    private var stuckTimer: Timer?
    private var advanceTimer: Timer?
    private lazy var guide: GuidedGrant = GuidedGrant(hooks: .init(
        openSettings: { PermissionsCoordinator.openSettings($0) },
        request: { PermissionsCoordinator.request($0) },
        relaunch: { PermissionsCoordinator.relaunch() },
        settingsWindowFrame: { PermissionsCoordinator.settingsWindowFrame() },
        // The helper's buttons once control is on: Add Window Previews goes on to them, as the
        // setup card's own Turn On… would; Skip turns them down.
        perform: { [weak self] action in
            switch action {
            case .addPreviews: self?.askFor(.screenRecording)
            case .skip: self?.declinePreviews()
            default: self?.guide.stop()
            }
        },
        shown: { [weak self] shown in
            if shown { self?.panel.conceal() } else { self?.panel.reveal() }
        },
        ended: { [weak self] in self?.panel.reveal() }
    ))

    /// Whether the tour is running or started, for the menu and Settings.
    var onChange: (() -> Void)?
    /// Change Keys… and Open Settings: the Settings pane with the key to change.
    var onChangeKeys: (() -> Void)?
    /// Before the tour starts: close Segue's own windows, so the keys go to the user's apps.
    var beforeStart: (() -> Void)?
    /// Control was turned on from the tour: Segue sets up its keys and event tap now, so the
    /// first ⌘ Tab is Segue's.
    var onControlGranted: (() -> Void)?

    init(switcher: SwitcherCoordinator) {
        self.switcher = switcher
        switcher.onActivity = { [weak self] activity in
            // Possibly inside the event tap's callback: take note, act afterwards.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(activity) } }
        }
        panel.onButton = { [weak self] button in self?.press(button) }
        panel.onClose = { [weak self] in self?.closePressed() }
    }

    var isRunning: Bool { tour != nil }

    /// A tour was left part way and picks up where it was.
    var isPaused: Bool { tour == nil && Settings.tourProgress != nil }

    /// What Settings › General shows.
    var settingsState: SettingsModel.TourState {
        guard let tour else { return Settings.tourProgress.map { .paused(step: $0.title) } ?? .notRunning }
        return .running(step: tour.title, canSkip: tour.canSkip)
    }

    /// Starts the tour, or picks up a paused one where it was: on the setup card while control
    /// is off. Shows the panel again if it's already running. `atLaunch`: opened by Segue, not
    /// by the user, which counts toward giving up on opening it at launch.
    func start(atLaunch: Bool = false) {
        beforeStart?()
        Settings.tourUnattendedLaunches = atLaunch ? Settings.tourUnattendedLaunches + 1 : 0
        if tour == nil {
            let saved = Settings.tourProgress
            let tour = Tour(environment(), restoring: saved)
            self.tour = tour
            controlSeen = AXIsProcessTrusted()
            let card = tour.title ?? "the last card"
            Log.app.notice("tour \(saved == nil ? "started" : "resumed", privacy: .public) on \(card, privacy: .public)\(self.controlSeen ? "" : " without control", privacy: .public)")
            save()
            sampler = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            }
            stepStarted()
            onChange?()
        }
        // Hand the keyboard back to the app that was in front before Segue's window.
        NSApp.deactivate()
        render()
        // On the main display (the one with the menu bar, "Use as: Main display" in System
        // Settings), so it's always in the same place. NSScreen.main is the one with the key
        // window instead; screens.first is the main display.
        if !guide.isActive { panel.show(on: NSScreen.screens.first) }
    }

    /// Skip, from the panel or Settings.
    func skip() {
        guard let tour, tour.canSkip else { return }
        self.tour?.skip()
        cardChanged()
    }

    /// End Tour, Done or Open Settings, from the panel or Settings: the tour is seen, so it isn't
    /// offered or opened at launch again, and its progress goes. Also ends a paused tour.
    func end() {
        if let tour {
            Log.app.notice("tour ended: \(tour.completed.count) done, \(tour.skipped.count) skipped\(tour.isFinished ? "" : ", before the end", privacy: .public)")
        }
        Settings.tourSeen = true
        Settings.tourProgress = nil
        Settings.tourUnattendedLaunches = 0
        close()
    }

    /// ✕ or Later, or control lost: the panel goes and the tour waits, saved, for the next
    /// launch, Continue Tour in the menu, or Settings › General.
    func pause() {
        guard let tour else { return }
        Log.app.notice("tour paused on \(tour.title ?? "the last card", privacy: .public)")
        save()
        close()
    }

    private func close() {
        tour = nil
        lastSaved = nil
        for timer in [sampler, stuckTimer, advanceTimer] { timer?.invalidate() }
        sampler = nil
        stuckTimer = nil
        advanceTimer = nil
        panel.hide()
        guide.stop()
        onChange?()
    }

    private func closePressed() {
        pause()
    }

    private func press(_ button: TourScreen.Button) {
        Settings.tourUnattendedLaunches = 0
        switch button {
        case .next: advance()
        case .skip: skip()
        case .end, .done: end()
        case .later: pause()
        case .changeKeys: onChangeKeys?()
        case .openKeys:
            end()
            onChangeKeys?()
        case .turnOnControl: askFor(.control)
        case .turnOnPreviews: askFor(.screenRecording)
        case .notNow: declinePreviews()
        case .restart:
            save()
            PermissionsCoordinator.relaunch()
        }
    }

    /// System Settings on the permission's pane, the helper beside it. Progress is already
    /// saved, so a relaunch from macOS's own Quit & Reopen picks up here too.
    private func askFor(_ kind: PermissionKind) {
        guard tour != nil else { return }
        if kind == .screenRecording { Settings.screenRecordingSkipped = false }
        tour?.markAsked(kind)
        save()
        render()
        guide.open(kind, granted: false)
    }

    /// Not Now on previews: turned down, so the setup card moves on once control is on.
    private func declinePreviews() {
        Settings.screenRecordingSkipped = true
        guide.stop()
        render()
    }

    private func receive(_ activity: TourActivity) {
        guard var tour else { return }
        Settings.tourUnattendedLaunches = 0
        let done = tour.handle(activity, in: environment())
        self.tour = tour
        render()
        guard done else { return }
        stuckTimer?.invalidate()
        let generation = tour.generation
        advanceTimer?.invalidate()
        advanceTimer = Timer.scheduledTimer(withTimeInterval: Self.doneSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance(generation: generation) }
        }
    }

    /// On to the next card once the check has shown, but not while a switcher is open: the
    /// next step's keys would arrive mid-gesture.
    private func advance(generation: Int? = nil) {
        guard let tour, tour.justCompleted, generation.map({ $0 == tour.generation }) ?? true else { return }
        if switcher.isInteracting {
            advanceTimer?.invalidate()
            advanceTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.advance(generation: tour.generation) }
            }
            return
        }
        self.tour?.advance()
        cardChanged()
    }

    private func cardChanged() {
        stepStarted()
        render()
        onChange?()
    }

    /// The progress last written, so the once-a-second render doesn't write it again.
    private var lastSaved: TourProgress?
    /// Whether control was on at the last render, to notice the grant.
    private var controlSeen = false

    /// Keeps where the tour is for the next launch; the last card means it's done with.
    private func save() {
        guard let tour else { return }
        if tour.isFinished {
            Settings.tourProgress = nil
            return
        }
        let progress = tour.progress
        guard progress != lastSaved else { return }
        lastSaved = progress
        Settings.tourProgress = progress
    }

    /// A new card: restart the hint timer for a step.
    private func stepStarted() {
        advanceTimer?.invalidate()
        stuckTimer?.invalidate()
        guard let tour else { return }
        if tour.isFinished {
            // The last card: the tour has been seen, even if the panel is left open.
            Settings.tourSeen = true
            Settings.tourProgress = nil
            return
        }
        guard tour.step != nil else { return }
        let generation = tour.generation
        stuckTimer = Timer.scheduledTimer(withTimeInterval: Self.stuckSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tour?.markStuck(generation: generation)
                self?.render()
            }
        }
    }

    /// Draws the current card, after catching up with permissions changed meanwhile.
    private func render() {
        guard var tour else { return }
        let env = environment()
        if !env.hasControl {
            controlSeen = false
        } else if !controlSeen {
            controlSeen = true
            Log.app.notice("tour: control turned on")
            onControlGranted?()
            // Granted: the helper has done its job, and the panel comes back. Previews still
            // to decide keep the setup card; otherwise `sync` moves on to the step.
            if guide.kind == .control { guide.stop() }
        }
        if tour.sync(env) {
            self.tour = tour
            guide.stop()
            stepStarted()
            onChange?()
        }
        save()
        panel.update(TourScreen.make(tour, env))
    }

    // MARK: What's true now

    private func environment() -> TourEnvironment {
        let snap = snapKey()
        return TourEnvironment(
            hasControl: AXIsProcessTrusted(),
            listedWindows: switcher.listedWindowCount,
            navigationKeys: switcher.navigationKeys,
            savedWorkspaces: switcher.savedWorkspaceNumbers,
            launcherKey: key(switcher.hotkeys.tap, text: Settings.tapHotkeyText),
            snapKey: snap.key,
            snapPlace: snap.place,
            snapCycles: snap.cycles,
            snapAction: snap.action,
            fillKey: fillKey(for: snap.action),
            previewsOn: SnapshotService.isAllowed,
            previewsDeclined: Settings.screenRecordingSkipped)
    }

    private func key(_ service: HotkeyService, text: String) -> TourKey {
        switch service.status {
        case .registered(let spec): return .ready(spec.description)
        case .failed(let spec, _): return .taken(spec.description)
        case .notRegistered:
            if switcher.inputSuspended { return .paused }
            if text.isEmpty { return .off }
            return .invalid(text)
        }
    }

    /// ⇧ with the snap key the snap step shows (or the left half's, when that's the whole
    /// screen), for the fill step; off while ⇧ with a snap key is turned off or has no key.
    private func fillKey(for action: SnapAction) -> TourKey {
        guard Settings.shiftSnapFills else { return .off }
        let wanted = action.leavesRoom ? action : .left
        guard let service = switcher.hotkeys.snapFill.first(where: { $0.action == wanted })?.service else { return .off }
        return key(service, text: "")
    }

    /// The first snap key that works, in the menu's order; else the first one that's set but
    /// has a problem; else off.
    private func snapKey() -> (key: TourKey, place: String, cycles: Bool, action: SnapAction) {
        let places: [SnapAction: String] = [
            .left: L("the left half"), .right: L("the right half"), .full: L("the whole screen"),
            .topLeft: L("the top-left quarter"), .topRight: L("the top-right quarter"),
            .bottomLeft: L("the bottom-left quarter"), .bottomRight: L("the bottom-right quarter"),
        ]
        let keys = switcher.hotkeys.snap.map { ($0.action, key($0.service, text: Settings.snapHotkeyText($0.action))) }
        let pick = keys.first { if case .ready = $0.1 { true } else { false } }
            ?? keys.first { $0.1 != .off }
            ?? keys.first
        guard let (action, key) = pick else { return (.off, L("the left half"), false, .left) }
        return (key, places[action] ?? L("the left half"), action.cycles, action)
    }
}
