/// Onboarding: a setup card for the permissions (control, needed; window
/// previews, optional), then six real gestures, one at a time, each noticed through Segue's
/// own code paths. Progress is kept across launches (`TourProgress`), so a restart, a quit or a
/// crash pauses the tour rather than ending it. Pure state and copy; the app feeds it what
/// happened (`TourActivity`) and what's true now (`TourEnvironment`), and draws `TourScreen`.
///
/// A step counts the gesture, not the result: a snap that macOS refuses still taught the key,
/// and the HUD already says what went wrong. Bringing a workspace back is the exception: it
/// counts once every window is in its place.
///
/// The cases are in the tour's order: a workspace saved and brought back early, then the rest
/// (owner, 2026-12-25). The raw values are what `TourProgress` keeps, so they stay as they
/// were whatever the order.
public enum TourStep: Int, CaseIterable, Sendable {
    case switchWindows = 0
    case save = 4
    case restore = 5
    case launcher = 1
    case snap = 2
    /// Snap assist: ⇧ with a snap key, then a window for the space beside.
    /// The advanced use of snapping, after the plain snap (owner, 2026-12-02).
    case fill = 3

    public var title: String {
        switch self {
        case .switchWindows: L("Switch windows")
        case .launcher: L("Find anything")
        case .snap: L("Snap a window")
        case .fill: L("Snap and fill")
        case .save: L("Save this screen")
        case .restore: L("Bring it back")
        }
    }
}

/// Something the user did that a step may be waiting for.
public enum TourActivity: Equatable, Sendable {
    /// A window was chosen with ⌘ Tab: a hold, or a quick press.
    case windowSwitched
    /// The launcher opened.
    case launcherOpened
    /// A window, app or tab was chosen in the launcher (not Segue Settings or a stash edge).
    case launcherChose
    /// A snap key moved the window in front, or the launcher's selected row.
    case snapped
    /// Snap assist opened: ⇧ with a snap key.
    case assistOpened
    /// Snap assist put a window in the space beside, or started opening an app there.
    case filledBeside
    /// A new workspace was saved (not one replaced with S).
    case workspaceSaved(Int)
    /// Workspace N is back, with every window in its place. One brought back in part, or
    /// still waiting for a window to be chosen, doesn't count.
    case workspaceRestored(Int)
}

/// A configurable key as the tour needs it.
public enum TourKey: Equatable, Sendable {
    /// Registered: its keys as shown, such as "⌥ Space".
    case ready(String)
    /// Turned off (an empty setting).
    case off
    /// The setting isn't a key Segue understands.
    case invalid(String)
    /// Registering it failed: another app may have it.
    case taken(String)
    /// Segue's keys are off while Settings records a new one.
    case paused

    /// The keys to show, when there are some.
    public var keys: String? {
        switch self {
        case .ready(let keys), .taken(let keys): keys
        default: nil
        }
    }
}

/// What the tour needs to know about Segue and the screen right now.
public struct TourEnvironment: Equatable, Sendable {
    /// Device Control and Data Access (Accessibility) is on.
    public var hasControl: Bool
    /// Windows the ⌘ Tab switcher lists.
    public var listedWindows: Int
    /// The switchers' alternatives to the arrow keys, or nil for arrows only.
    public var navigationKeys: NavigationKeys?
    public var savedWorkspaces: Set<Int>
    public var launcherKey: TourKey
    /// The first snap key that's usable, else the first one with a problem.
    public var snapKey: TourKey
    /// Where `snapKey` puts the window, such as "the left half".
    public var snapPlace: String
    /// `snapKey` cycles through ½, ⅔ and ⅓ when pressed again.
    public var snapCycles: Bool
    /// Where `snapKey` puts the window, for the card's animation.
    public var snapAction: SnapAction
    /// `snapKey` with ⇧, which snaps and opens snap assist; off when that's turned off.
    public var fillKey: TourKey
    /// Window previews (Screen Recording) are on.
    public var previewsOn: Bool
    /// Window previews were turned down (Not Now).
    public var previewsDeclined: Bool

    /// Window previews are off and haven't been turned down, so the setup card asks.
    public var offersPreviews: Bool { !previewsOn && !previewsDeclined }

    public init(hasControl: Bool = true, listedWindows: Int = 1, navigationKeys: NavigationKeys? = .vim,
                savedWorkspaces: Set<Int> = [],
                launcherKey: TourKey = .ready("⌥ Space"), snapKey: TourKey = .ready("⌃⌘ H"),
                snapPlace: String = "the left half", snapCycles: Bool = true, snapAction: SnapAction = .left,
                fillKey: TourKey = .ready("⌃⇧⌘ H"),
                previewsOn: Bool = true, previewsDeclined: Bool = false) {
        self.hasControl = hasControl
        self.listedWindows = listedWindows
        self.navigationKeys = navigationKeys
        self.savedWorkspaces = savedWorkspaces
        self.launcherKey = launcherKey
        self.snapKey = snapKey
        self.snapPlace = snapPlace
        self.snapCycles = snapCycles
        self.snapAction = snapAction
        self.fillKey = fillKey
        self.previewsOn = previewsOn
        self.previewsDeclined = previewsDeclined
    }
}

/// Where a tour is, as kept between launches: written on every change,
/// read when the tour starts again, removed when it ends (End Tour, Done, the last card).
public struct TourProgress: Codable, Equatable, Sendable {
    /// The step it's on, as `TourStep.rawValue`; nil while on the setup card with no step to go back to.
    public var step: Int?
    public var completed: [Int]
    public var skipped: [Int]
    /// The workspace saved in the save step, for the restore step.
    public var savedNumber: Int?
    /// How the steps are numbered; nil from a build before there was a number (five steps).
    public var version: Int?

    /// The numbering this build writes: 2 added the fill step after the snap (2026-12-02).
    /// Not the order: that changed later (2026-12-25), with every step keeping its number.
    public static let currentVersion = 2

    public init(step: Int?, completed: [Int] = [], skipped: [Int] = [], savedNumber: Int? = nil,
                version: Int? = TourProgress.currentVersion) {
        self.step = step
        self.completed = completed
        self.skipped = skipped
        self.savedNumber = savedNumber
        self.version = version
    }

    /// In this build's numbering. Progress from before the fill step moves its save and
    /// restore steps, and the last card, up one; the fill step is left as neither done nor
    /// skipped.
    public var migrated: TourProgress {
        guard version == nil else { return self }
        func up(_ i: Int) -> Int { i >= TourStep.fill.rawValue ? i + 1 : i }
        return TourProgress(step: step.map(up), completed: completed.map(up), skipped: skipped.map(up),
                            savedNumber: savedNumber)
    }

    /// What Settings and the menu call the card it's paused on.
    public var title: String {
        migrated.step.flatMap(TourStep.init(rawValue:))?.title ?? L("Set up Segue")
    }
}

/// Where the tour is.
public struct Tour: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// The setup card: control (needed by every step) and window previews (optional, and
        /// needing a restart, so asked before any step rather than between them).
        case setup
        case step(TourStep)
        case finished
    }

    public private(set) var phase: Phase
    public private(set) var completed: Set<TourStep> = []
    public private(set) var skipped: Set<TourStep> = []
    /// The current step's gesture happened; its check shows until `advance()`.
    public private(set) var justCompleted = false
    /// The launcher step: the launcher has opened, so the next thing is choosing a result.
    public private(set) var launcherOpened = false
    /// The fill step: snap assist has opened, so the next thing is choosing what fills the space.
    public private(set) var assistOpened = false
    /// The workspace saved in the save step, which the next step brings back.
    public private(set) var savedNumber: Int?
    /// A while has passed on this step with nothing happening: show a hint.
    public private(set) var stuck = false
    /// The setup card: System Settings was opened for control, so it's waiting on the switch.
    public private(set) var askedControl = false
    /// The setup card: System Settings was opened for previews, so it's waiting on the switch
    /// and the restart.
    public private(set) var askedPreviews = false
    /// The step the setup card leads to: a paused tour that lost control goes back to its step.
    public private(set) var resumeStep: TourStep?
    /// Picked up from saved progress: the first card says "Welcome back" until something happens.
    public private(set) var welcomeBack = false
    /// Changes with every card, so a timer started on one can't act on another.
    public private(set) var generation = 0

    /// A new tour, or one picked up from `saved`. The setup card comes first while control is
    /// off, or (for a new tour) while window previews are neither on nor turned down; a saved
    /// tour goes back to its step, or on from one it had already done.
    public init(_ env: TourEnvironment = TourEnvironment(), restoring saved: TourProgress? = nil) {
        let saved = saved?.migrated
        var target: TourStep?
        if let saved {
            completed = Set(saved.completed.compactMap(TourStep.init(rawValue:)))
            skipped = Set(saved.skipped.compactMap(TourStep.init(rawValue:)))
            savedNumber = saved.savedNumber
            target = saved.step.flatMap(TourStep.init(rawValue:))
            // Saved just after its check showed: on to the next one.
            let visited = completed.union(skipped)
            if let step = target, visited.contains(step) { target = Self.nextStep(after: step, visited: visited) }
            if saved.step != nil && target == nil {
                phase = .finished
                welcomeBack = true
                return
            }
        }
        resumeStep = target
        if !env.hasControl || (target == nil && env.offersPreviews) {
            phase = .setup
        } else {
            phase = .step(target ?? .switchWindows)
        }
        welcomeBack = saved != nil
    }

    /// What to keep, so the next launch picks up here.
    public var progress: TourProgress {
        let step: Int? = switch phase {
        case .setup: resumeStep?.rawValue
        case .step(let step): step.rawValue
        case .finished: TourStep.allCases.count
        }
        return TourProgress(step: step, completed: completed.map(\.rawValue).sorted(),
                            skipped: skipped.map(\.rawValue).sorted(), savedNumber: savedNumber)
    }

    public var step: TourStep? {
        if case .step(let step) = phase { return step }
        return nil
    }

    /// The steps done or skipped.
    private var visited: Set<TourStep> { completed.union(skipped) }

    /// How many steps came before the current one, for the dots and "Step 2 of 6"; nil off the
    /// steps. Counted rather than read off the order, so a tour begun in an older build's order
    /// still goes up by one with each step.
    public var stepIndex: Int? { step.map { visited.subtracting([$0]).count } }

    public var isFinished: Bool { phase == .finished }

    /// What the current card is called, for Settings › General; nil on the last card.
    public var title: String? {
        switch phase {
        case .setup: L("Set up Segue")
        case .step(let step): step.title
        case .finished: nil
        }
    }

    /// Whether Skip does anything: not on the setup card, which every step needs.
    public var canSkip: Bool { step != nil }

    /// Takes in something the user did. Returns true when it completed the current step.
    @discardableResult
    public mutating func handle(_ activity: TourActivity, in env: TourEnvironment) -> Bool {
        guard let step, !justCompleted else { return false }
        var done = false
        switch (step, activity) {
        case (.switchWindows, .windowSwitched), (.launcher, .launcherChose), (.snap, .snapped), (.fill, .filledBeside):
            done = true
        case (.launcher, .launcherOpened):
            if !launcherOpened {
                launcherOpened = true
                stuck = false
            }
        case (.fill, .assistOpened):
            if !assistOpened {
                assistOpened = true
                stuck = false
            }
        case (.save, .workspaceSaved(let n)):
            savedNumber = n
            done = true
        case (.restore, .workspaceRestored(let n)):
            done = restoreTarget(in: env).map { $0 == n } ?? true
        default:
            break
        }
        welcomeBack = false
        if done {
            justCompleted = true
            stuck = false
            completed.insert(step)
        }
        return done
    }

    /// Catches up with what changed outside the tour: on the setup card, once control is on
    /// and previews are on or turned down, on to the step. Returns true if the card changed.
    @discardableResult
    public mutating func sync(_ env: TourEnvironment) -> Bool {
        guard phase == .setup, env.hasControl, !env.offersPreviews || resumeStep != nil else { return false }
        let welcome = welcomeBack
        move(to: .step(resumeStep ?? .switchWindows))
        // Back from the restart previews needed: still a welcome back.
        welcomeBack = welcome
        return true
    }

    /// System Settings was opened from the setup card, or for previews from the last card.
    public mutating func markAsked(_ kind: PermissionKind) {
        guard phase == .setup || (phase == .finished && kind == .screenRecording) else { return }
        switch kind {
        case .control: askedControl = true
        case .screenRecording: askedPreviews = true
        }
        welcomeBack = false
    }

    /// The workspace the restore step asks for: the one saved in the save step, while it's still
    /// saved under that number. Nil means any workspace will do.
    public func restoreTarget(in env: TourEnvironment) -> Int? {
        guard let savedNumber, env.savedWorkspaces.contains(savedNumber) else { return nil }
        return savedNumber
    }

    /// On to the next card, after a completed step.
    public mutating func advance() {
        guard justCompleted else { return }
        next()
    }

    /// Leaves the current step without doing it.
    public mutating func skip() {
        guard let step else { return }
        if !justCompleted { skipped.insert(step) }
        next()
    }

    /// Nothing happened for a while on the step that `generation` names.
    public mutating func markStuck(generation: Int) {
        guard generation == self.generation, step != nil, !justCompleted else { return }
        stuck = true
        welcomeBack = false
    }

    private mutating func next() {
        guard let step else { return }
        move(to: Self.nextStep(after: step, visited: visited).map(Phase.step) ?? .finished)
    }

    /// The next step in the tour's order that isn't in `visited` (done or skipped), going back
    /// to the start for any left there: a tour begun in an older build's order has some. Nil
    /// when there are none.
    private static func nextStep(after step: TourStep, visited: Set<TourStep>) -> TourStep? {
        let steps = TourStep.allCases
        let after = steps.firstIndex(of: step)! + 1
        return (steps[after...] + steps[..<after]).first { $0 != step && !visited.contains($0) }
    }

    private mutating func move(to phase: Phase) {
        self.phase = phase
        justCompleted = false
        stuck = false
        launcherOpened = false
        assistOpened = false
        askedControl = false
        askedPreviews = false
        welcomeBack = false
        if phase != .setup { resumeStep = nil }
        generation += 1
    }
}

/// What a card's small animation shows: a sketch of the gesture and what
/// it does, with the card's own keys. The panel draws it; it has no text to translate.
public enum TourScene: Equatable, Sendable {
    /// Segue's icon goes into System Settings' list, and its switch turns on (the setup card,
    /// while control is off).
    case allow
    /// The switcher's cards turn from app icons into pictures of the windows (the setup card,
    /// while previews are the one thing left).
    case previews
    /// ⌘ held, Tab tapped: the switcher shows, and letting go brings the other window forward.
    case switchWindows
    /// The launcher key, a few letters, then Return: the window found comes forward.
    case launcher
    /// The snap key moves the front window to the action's place.
    case snap(SnapAction)
    /// Snap assist: the space beside the window is outlined with a search, and ↩ puts another
    /// window there, after ⇧ with the snap key snaps the window.
    case fill(SnapAction)
    /// ⌥ Tab and ＋ Save this screen: the windows are saved as a workspace.
    case save
    /// ⌥ Tab and a number: windows that were moved go back where the workspace saved them.
    case restore(number: Int?)
    /// The last card: a tile for each step with its keys, ticked off if it was done. Plays
    /// once, then holds.
    case finished([TourRecap], snap: SnapAction)
}

/// One step on the last card's recap.
public struct TourRecap: Equatable, Sendable {
    public var step: TourStep
    /// The keys, such as "⌥ Tab"; nil when the key is off.
    public var keys: String?
    public var done: Bool

    public init(step: TourStep, keys: String?, done: Bool) {
        self.step = step
        self.keys = keys
        self.done = done
    }

    /// What VoiceOver hears for this tile: "Snap a window, ⌃⌘ H" or "…, Skipped".
    public var spoken: String {
        [step.title, keys, done ? nil : L("Skipped")].compactMap { $0 }.joined(separator: ", ")
    }

    static func make(_ tour: Tour, _ env: TourEnvironment) -> [TourRecap] {
        TourStep.allCases.map { step in
            let keys: String? = switch step {
            case .switchWindows: "⌘ Tab"
            case .launcher: env.launcherKey.keys
            case .snap: env.snapKey.keys
            case .fill: env.fillKey.keys
            case .save: "⌥ Tab"
            case .restore: "⌥ Tab"
            }
            return TourRecap(step: step, keys: keys, done: tour.completed.contains(step))
        }
    }
}

/// One row of the setup card: a permission, whether it's on, and what to do about it.
public struct TourSetupRow: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// Not on yet.
        case off
        /// System Settings is open for it: waiting on Segue's switch (and, for previews, the restart).
        case waiting
        case on
        /// Previews turned down with Not Now.
        case declined
    }

    public var kind: PermissionKind
    public var title: String
    /// Empty once it's on: the tick says so.
    public var detail: String
    public var state: State
    /// Quiet ones on the left of the row's buttons, as on the card.
    public var buttons: [TourScreen.Button]
    /// The row to do now: its last button is the tinted one.
    public var isNext: Bool

    /// What VoiceOver hears for the row: its state too, which sighted users get from the tick.
    public var spoken: String {
        let state = state == .on ? L("On") : ""
        return [title, state, detail].filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

/// What the tour's panel shows: a picture, a title, the keys, brief instructions and a status;
/// on the setup card, a row for each permission instead of the keys.
public struct TourScreen: Equatable, Sendable {
    public enum Button: Equatable, Sendable {
        case next, skip, end, changeKeys, done, later, notNow, openKeys
        /// The setup card's Turn On…: System Settings with the drag helper.
        case turnOnControl, turnOnPreviews
        /// Previews switched on: Segue restarts to use them, and the tour picks up after.
        case restart

        public var title: String {
            switch self {
            case .next: L("Next")
            case .skip: L("Skip")
            case .end: L("End Tour")
            case .changeKeys: L("Change Keys…")
            case .done: L("Done")
            case .later: L("Later")
            case .turnOnControl, .turnOnPreviews: L("Turn On…")
            case .notNow: L("Not Now")
            case .openKeys: L("Open Settings")
            case .restart: L("Restart Segue")
            }
        }

        /// Drawn as a plain text button, on the left; the rest are push buttons, the last
        /// one tinted.
        public var isQuiet: Bool {
            switch self {
            case .skip, .end, .later, .notNow: true
            default: false
            }
        }
    }

    /// How the status line reads.
    public enum Tone: Equatable, Sendable {
        /// Waiting for the gesture.
        case waiting
        /// Part of the gesture happened.
        case progress
        /// The step is done.
        case done
        /// The step can't be done as things are; it says why.
        case blocked
        /// Nothing happened for a while; a hint.
        case hint
        /// Something worth knowing, not waiting on anything.
        case info
    }

    /// 0-based step; nil on the cards that aren't steps (allow, previews, the last).
    public var stepIndex: Int?
    public var stepCount: Int
    public var title: String
    /// The keys to press, such as "⌘ Tab".
    public var keys: String?
    /// One short instruction, plus a navigation hint on the first step.
    public var body: String
    /// Empty when there's nothing to report.
    public var status: String
    public var tone: Tone
    public var buttons: [Button]
    /// The card's animation.
    public var scene: TourScene?
    /// The setup card's rows; empty on every other card.
    public var checklist: [TourSetupRow] = []

    /// "Step 2 of 6", for VoiceOver; the panel shows dots.
    public var progress: String? { stepIndex.map { L("Step \($0 + 1) of \(stepCount)") } }

    /// What VoiceOver says when the screen changes.
    public var announcement: String {
        ([progress, title, keys, body] + checklist.map(\.spoken) + [status])
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    public static func make(_ tour: Tour, _ env: TourEnvironment) -> TourScreen {
        let count = TourStep.allCases.count
        switch tour.phase {
        case .setup:
            return setup(tour, env)
        case .finished:
            var screen = TourScreen(
                stepIndex: nil, stepCount: count, title: L("You're set"), keys: nil,
                body: tour.completed.count == count ? L("Every key can be changed in Settings.")
                    : L("Every key can be changed in Settings. The tour is in Settings › General."),
                // Updates are checked from the start; say so once.
                status: L("Segue checks for updates once a day. Settings › General turns it off."),
                tone: .info, buttons: [.openKeys, .done],
                scene: .finished(TourRecap.make(tour, env), snap: env.snapAction))
            // Previews still off, now that the switchers have been seen with icons: one more
            // chance, quietly (Done stays the button to press).
            if !env.previewsOn {
                screen.checklist = [TourSetupRow(
                    kind: .screenRecording, title: L("Window previews"),
                    detail: tour.askedPreviews ? L("Turn on Segue's switch, then choose Quit & Reopen.")
                        : L("Off. Pictures of your windows instead of app icons; Segue restarts once."),
                    state: tour.askedPreviews ? .waiting : .off,
                    buttons: tour.askedPreviews ? [.restart] : [.turnOnPreviews], isNext: false)]
            }
            return screen
        case .step(let step):
            return make(step, tour, env)
        }
    }

    /// The setup card: control first (every step needs it), then previews, which need a
    /// restart, so they're asked here, before any step, and the tour picks up after it.
    private static func setup(_ tour: Tour, _ env: TourEnvironment) -> TourScreen {
        let control = TourSetupRow(
            kind: .control, title: L("Control windows"),
            detail: env.hasControl ? ""
                : tour.askedControl ? L("Waiting for Segue's switch…")
                : L("Needed for every key. Lets Segue switch, move and arrange windows."),
            state: env.hasControl ? .on : tour.askedControl ? .waiting : .off,
            buttons: env.hasControl ? [] : [.turnOnControl], isNext: !env.hasControl)
        let previewsState: TourSetupRow.State = env.previewsOn ? .on
            : tour.askedPreviews ? .waiting : env.previewsDeclined ? .declined : .off
        let previewsDetail: String = switch previewsState {
        case .on: ""
        case .waiting: L("Turn on Segue's switch, then choose Quit & Reopen.")
        case .declined: L("Off. Turn them on any time from the menu bar.")
        case .off: L("Pictures of your windows in the switchers, kept in memory only.")
        }
        let previewsButtons: [Button] = switch previewsState {
        case .on: []
        case .waiting: [.notNow, .restart]
        case .declined: [.turnOnPreviews]
        case .off: [.notNow, .turnOnPreviews]
        }
        let previews = TourSetupRow(
            kind: .screenRecording, title: L("Window previews (optional)"), detail: previewsDetail, state: previewsState,
            buttons: previewsButtons, isNext: env.hasControl && (previewsState == .off || previewsState == .waiting))
        var screen = TourScreen(
            stepIndex: nil, stepCount: TourStep.allCases.count, title: L("Command your workspace from the keyboard"), keys: nil,
            body: "",
            status: "", tone: .info, buttons: [.later],
            scene: env.hasControl ? (env.previewsOn ? nil : .previews) : .allow)
        screen.checklist = [control, previews]
        if tour.welcomeBack {
            screen.status = L("Welcome back. Pick up where you left off.")
        } else if previewsState == .off || previewsState == .waiting {
            screen.status = L("Previews need Segue to restart once.")
        }
        return screen
    }

    private static func make(_ step: TourStep, _ tour: Tour, _ env: TourEnvironment) -> TourScreen {
        var screen = TourScreen(stepIndex: tour.stepIndex, stepCount: TourStep.allCases.count, title: step.title,
                                keys: nil, body: "", status: "", tone: .waiting, buttons: [.end, .skip],
                                scene: nil)
        let launcher = env.launcherKey.keys ?? L("the launcher key")
        let snap = env.snapKey.keys ?? L("a snap key")
        switch step {
        case .switchWindows:
            screen.keys = "⌘ Tab"
            screen.scene = .switchWindows
            let hint: String
            if let navigation = env.navigationKeys {
                let pairs = zip(navigation.keys, "←↓↑→").map { "\($0.uppercased()) \($1)" }
                let keys = pairs.joined(separator: "  ")
                hint = L("While holding ⌘, use the arrow keys or \(keys).")
            } else {
                hint = L("While holding ⌘, use the arrow keys to move.")
            }
            screen.body = L("Hold ⌘, tap Tab, let go.") + "\n" + hint
            screen.status = L("Waiting for ⌘ Tab…")
        case .launcher:
            screen.keys = env.launcherKey.keys
            screen.scene = .launcher
            screen.body = L("Press it, type a name, then Return.")
            screen.status = tour.launcherOpened ? L("Now type a name and press Return.") : L("Waiting for \(launcher)…")
            if tour.launcherOpened { screen.tone = .progress }
        case .snap:
            screen.keys = env.snapKey.keys
            screen.scene = .snap(env.snapAction)
            screen.body = L("Moves the front window to \(env.snapPlace).")
            screen.status = L("Waiting for \(snap)…")
        case .fill:
            screen.keys = env.fillKey.keys
            screen.scene = .fill(env.snapAction.leavesRoom ? env.snapAction : .left)
            screen.body = L("Press it, then choose a window for the remaining space.")
            screen.status = tour.assistOpened ? L("Now type a window or app and press Return.")
                : L("Waiting for \(env.fillKey.keys ?? L("snap assist"))…")
            if tour.assistOpened { screen.tone = .progress }
        case .save:
            screen.keys = "⌥ Tab"
            screen.scene = .save
            screen.body = env.savedWorkspaces.isEmpty
                ? L("Hold ⌥, tap Tab, let go on ＋ Save this screen.")
                : L("Hold ⌥, tap Tab to ＋ Save this screen, let go.")
            screen.status = L("Waiting for ⌥ Tab…")
        case .restore:
            screen.scene = .restore(number: tour.restoreTarget(in: env))
            screen.keys = "⌥ Tab"
            screen.body = tour.restoreTarget(in: env).map { L("Move a window, then hold ⌥, Tab to workspace \($0), let go.") }
                ?? L("Hold ⌥, Tab to a workspace, let go.")
            screen.status = L("Waiting for ⌥ Tab…")
        }
        if tour.justCompleted {
            screen.tone = .done
            screen.status = doneText(step, tour, env)
            screen.buttons = [.end, .next]
        } else if let blocked = blocker(step, tour, env) {
            screen.tone = .blocked
            screen.status = blocked.reason
            screen.buttons = blocked.keyFixes ? [.end, .skip, .changeKeys] : [.end, .skip]
        } else if tour.stuck {
            screen.tone = .hint
            screen.status = hint(step, tour, env)
            if step == .launcher && !tour.launcherOpened { screen.buttons = [.end, .skip, .changeKeys] }
        } else if tour.welcomeBack {
            screen.status = L("Welcome back. \(screen.status)")
        }
        return screen
    }

    private static func doneText(_ step: TourStep, _ tour: Tour, _ env: TourEnvironment) -> String {
        switch step {
        case .switchWindows: L("That's it.")
        case .launcher: L("Found it. It finds browser tabs too.")
        case .snap: env.snapCycles ? L("Snapped. Press again for ⅔, then ⅓.") : L("Snapped.")
        case .fill: L("Filled. It ends once the display is full, or with esc.")
        case .save: tour.savedNumber.map { L("Saved as workspace \($0).") } ?? L("Saved.")
        case .restore: L("Back where they were.")
        }
    }

    /// Why the step can't be done now, and whether changing a key would fix it.
    private static func blocker(_ step: TourStep, _ tour: Tour, _ env: TourEnvironment) -> (reason: String, keyFixes: Bool)? {
        guard env.hasControl else {
            return (L("Segue's permission is off. Open Segue again to turn it back on."), false)
        }
        switch step {
        case .switchWindows:
            if env.listedWindows == 0 { return (L("Open a window first, or skip."), false) }
        case .launcher:
            if let reason = keyProblem(env.launcherKey, name: L("launcher")) { return (reason, true) }
        case .snap:
            if let reason = keyProblem(env.snapKey, name: L("snap")) { return (reason, true) }
            if env.listedWindows == 0 { return (L("Open a window first, or skip."), false) }
        case .fill:
            if let reason = keyProblem(env.fillKey, name: L("snap assist")) { return (reason, true) }
            if env.listedWindows == 0 { return (L("Open a window first, or skip."), false) }
        case .save:
            if env.savedWorkspaces.count >= 9 {
                return (L("All 9 workspaces are in use. Skip, or delete one in Settings › Workspaces."), false)
            }
        case .restore:
            if env.savedWorkspaces.isEmpty {
                return (L("No saved workspace yet. Save one with ⌥ Tab, or skip."), false)
            }
        }
        return nil
    }

    private static func keyProblem(_ key: TourKey, name: String) -> String? {
        switch key {
        case .ready: nil
        case .off: L("The \(name) key is off. Set one in Settings, or skip.")
        case .invalid(let text): L("“\(text)” isn't a key Segue understands. Choose another, or skip.")
        case .taken(let keys): L("Another app may be using \(keys). Choose another, or skip.")
        case .paused: L("Segue's keys are off while Settings records a new one.")
        }
    }

    private static func hint(_ step: TourStep, _ tour: Tour, _ env: TourEnvironment) -> String {
        let launcher = env.launcherKey.keys ?? L("the launcher key")
        switch step {
        case .switchWindows:
            return L("Keep ⌘ held while you press Tab. With more windows open, Tab moves between them.")
        case .launcher:
            return tour.launcherOpened
                ? L("Type a few letters of an app's name, then press Return. esc closes the launcher.")
                : L("Nothing opening? Another app may be catching \(launcher). You can choose another key.")
        case .snap:
            return L("Click a window that isn't Segue's, so it's in front, then press \(env.snapKey.keys ?? L("the snap key")).")
        case .fill:
            if tour.assistOpened {
                return L("Type a few letters of a window or app, then press Return. Tab picks another space.")
            }
            return L("Click a window that isn't Segue's, so it's in front, then press \(env.fillKey.keys ?? L("snap assist")).")
        case .save:
            return L("Keep ⌥ held until the cards appear, then let go on ＋ Save this screen. The windows you can see are saved.")
        case .restore:
            return L("Keep ⌥ held: Tab moves between workspaces. Let go on the one to bring back.")
        }
    }
}
