import Foundation
import Testing
@testable import SegueCore

@Suite struct TourTests {
    let env = TourEnvironment(listedWindows: 2)

    /// The order new users get (owner, 2026-12-25), with the gesture that does each step.
    static let order: [(step: TourStep, gesture: TourActivity)] = [
        (.switchWindows, .windowSwitched), (.save, .workspaceSaved(1)), (.restore, .workspaceRestored(1)),
        (.launcher, .launcherChose), (.snap, .snapped), (.fill, .filledBeside),
    ]

    /// A tour on `step`, the steps before it done.
    func tour(at step: TourStep, env: TourEnvironment? = nil) -> Tour {
        let env = env ?? self.env
        var tour = Tour()
        for (_, gesture) in Self.order.prefix(while: { $0.step != step }) {
            tour.handle(gesture, in: env)
            tour.advance()
        }
        #expect(tour.step == step)
        return tour
    }

    @Test func theOrderIsSwitchSaveRestoreLauncherSnapFill() {
        var tour = Tour(env)
        for (i, (step, gesture)) in Self.order.enumerated() {
            #expect(tour.step == step)
            #expect(TourScreen.make(tour, env).progress == "Step \(i + 1) of 6")
            // Its check still counts as this step.
            let done = tour.handle(gesture, in: env)
            #expect(done)
            #expect(TourScreen.make(tour, env).progress == "Step \(i + 1) of 6")
            tour.advance()
        }
        #expect(tour.isFinished)
        #expect(tour.completed.count == 6)
    }

    @Test func eachStepWaitsForItsOwnGesture() {
        var tour = Tour()
        let r1 = tour.handle(.launcherChose, in: env)
        #expect(!r1)
        let r2 = tour.handle(.snapped, in: env)
        #expect(!r2)
        let r3 = tour.handle(.windowSwitched, in: env)
        #expect(r3)
        #expect(tour.justCompleted)
        #expect(tour.completed == [.switchWindows])
    }

    @Test func aGestureCountsOnceAndAdvanceMovesOn() {
        var tour = Tour()
        tour.handle(.windowSwitched, in: env)
        // The check is showing: another switch doesn't count again.
        let r4 = tour.handle(.windowSwitched, in: env)
        #expect(!r4)
        let generation = tour.generation
        tour.advance()
        #expect(tour.step == .save)
        #expect(tour.generation == generation + 1)
        // Advance does nothing until the step is done.
        tour.advance()
        #expect(tour.step == .save)
    }

    @Test func launcherOpeningIsProgressNotCompletion() {
        var tour = tour(at: .launcher)
        let r5 = tour.handle(.launcherOpened, in: env)
        #expect(!r5)
        #expect(tour.launcherOpened)
        #expect(TourScreen.make(tour, env).tone == .progress)
        let r6 = tour.handle(.launcherChose, in: env)
        #expect(r6)
    }

    @Test func skippingRecordsTheStepAndFinishesAfterTheLast() {
        var tour = Tour()
        for _ in TourStep.allCases { tour.skip() }
        #expect(tour.isFinished)
        #expect(tour.skipped == Set(TourStep.allCases))
        #expect(tour.completed.isEmpty)
        // A skip after finishing does nothing.
        tour.skip()
        #expect(tour.isFinished)
    }

    @Test func nextAfterACompletedStepIsNotASkip() {
        var tour = Tour()
        tour.handle(.windowSwitched, in: env)
        tour.skip()
        #expect(tour.step == .save)
        #expect(tour.skipped.isEmpty)
    }

    @Test func stuckOnlyForTheCurrentStep() {
        var tour = Tour()
        let old = tour.generation
        tour.skip()
        tour.markStuck(generation: old)
        #expect(!tour.stuck)
        tour.markStuck(generation: tour.generation)
        #expect(tour.stuck)
        #expect(TourScreen.make(tour, env).tone == .hint)
        tour.skip()
        #expect(!tour.stuck)
    }

    @Test func restoreAsksForTheWorkspaceJustSaved() {
        var saved = env
        saved.savedWorkspaces = [1, 4]
        var tour = Tour()
        tour.handle(.windowSwitched, in: saved); tour.advance()
        tour.handle(.workspaceSaved(4), in: saved); tour.advance()
        #expect(tour.step == .restore)
        #expect(tour.restoreTarget(in: saved) == 4)
        let r7 = tour.handle(.workspaceRestored(1), in: saved)
        #expect(!r7)
        let r8 = tour.handle(.workspaceRestored(4), in: saved)
        #expect(r8)
        // Tab to it and let go: there's no number key to press (2026-12-11).
        #expect(TourScreen.make(tour, saved).keys == "⌥ Tab")
        #expect(TourScreen.make(tour, saved).body == "Move a window, then hold ⌥, Tab to workspace 4, let go.")
    }

    @Test func restoreTakesAnyWorkspaceWhenTheSavedOneIsGone() {
        var tour = tour(at: .restore)
        var later = env
        // Workspace 1, saved in the tour, was renumbered to 3.
        later.savedWorkspaces = [3]
        #expect(tour.restoreTarget(in: later) == nil)
        let r9 = tour.handle(.workspaceRestored(3), in: later)
        #expect(r9)
    }

    @Test func restoreWithSaveSkippedTakesAnyWorkspace() {
        var tour = tour(at: .save)
        tour.skip()
        var env = self.env
        env.savedWorkspaces = [2]
        #expect(tour.restoreTarget(in: env) == nil)
        let r10 = tour.handle(.workspaceRestored(2), in: env)
        #expect(r10)
    }

    @Test func blockedWithoutWindows() {
        var none = env
        none.listedWindows = 0
        let screen = TourScreen.make(Tour(), none)
        #expect(screen.tone == .blocked)
        #expect(screen.buttons == [.end, .skip])
    }

    @Test func blockedKeysOfferChangeKeys() {
        for key in [TourKey.off, .invalid("ctrl+?"), .taken("⌥ Space"), .paused] {
            var env = self.env
            env.launcherKey = key
            let screen = TourScreen.make(tour(at: .launcher, env: env), env)
            #expect(screen.tone == .blocked)
            #expect(screen.buttons.last == .changeKeys)
        }
        var taken = env
        taken.launcherKey = .taken("⌥ Space")
        // A key that failed to register isn't said to be another app's for certain.
        #expect(TourScreen.make(tour(at: .launcher, env: taken), taken).status.contains("may be using ⌥ Space"))
    }

    @Test func snapUsesTheConfiguredKey() {
        var env = self.env
        env.snapKey = .ready("⌃⌘ U")
        env.snapPlace = "the top-left quarter"
        env.snapCycles = false
        var tour = tour(at: .snap, env: env)
        let screen = TourScreen.make(tour, env)
        #expect(screen.keys == "⌃⌘ U")
        #expect(screen.body.contains("the top-left quarter"))
        tour.handle(.snapped, in: env)
        #expect(!TourScreen.make(tour, env).status.contains("⅔"))
    }

    @Test func saveBlockedWhenAllNineAreUsed() {
        var full = env
        full.savedWorkspaces = Set(1...9)
        let screen = TourScreen.make(tour(at: .save, env: full), full)
        #expect(screen.tone == .blocked)
        // Never suggests replacing one.
        #expect(!screen.status.contains("press S"))
    }

    @Test func restoreBlockedWithNothingSaved() {
        var tour = tour(at: .save)
        tour.skip()
        #expect(TourScreen.make(tour, env).tone == .blocked)
    }

    @Test func noControlBlocksEveryStep() {
        var lost = env
        lost.hasControl = false
        for step in TourStep.allCases {
            #expect(TourScreen.make(tour(at: step), lost).tone == .blocked)
        }
    }

    @Test func doneShowsNextAndProgress() {
        var tour = Tour()
        tour.handle(.windowSwitched, in: env)
        let screen = TourScreen.make(tour, env)
        #expect(screen.tone == .done)
        #expect(screen.buttons == [.end, .next])
        #expect(screen.progress == "Step 1 of 6")
        #expect(screen.announcement.hasPrefix("Step 1 of 6. Switch windows"))
    }

    @Test func switchHintUsesTheActiveNavigationKeys() {
        var env = self.env
        let tour = Tour(env)
        #expect(TourScreen.make(tour, env).body.contains("H ←  J ↓  K ↑  L →"))
        env.navigationKeys = NavigationKeys("axfe")
        let custom = TourScreen.make(tour, env)
        #expect(custom.body.contains("A ←  X ↓  F ↑  E →"))
        #expect(custom.announcement.contains("A ←  X ↓  F ↑  E →"))
        env.navigationKeys = nil
        #expect(TourScreen.make(tour, env).body == "Hold ⌘, tap Tab, let go.\nWhile holding ⌘, use the arrow keys to move.")
    }

    @Test func stepCardsKeepInstructionsShort() {
        var env = self.env
        env.savedWorkspaces = [1]
        for step in TourStep.allCases {
            let screen = TourScreen.make(tour(at: step, env: env), env)
            let lines = screen.body.components(separatedBy: "\n")
            #expect(lines.count == (step == .switchWindows ? 2 : 1))
            for line in lines { #expect(line.count <= 60, "\(step): \(line)") }
        }
    }

    @Test func lastCardIsShort() {
        var tour = Tour()
        for _ in TourStep.allCases { tour.skip() }
        let screen = TourScreen.make(tour, env)
        #expect(screen.title == "You're set")
        #expect(screen.progress == nil)
        #expect(screen.status.contains("updates"))
        #expect(screen.tone == .info)
        #expect(screen.buttons == [.openKeys, .done])
        #expect(screen.body.contains("Settings › General"))

        var all = Tour()
        for (_, gesture) in Self.order {
            all.handle(gesture, in: env)
            all.advance()
        }
        #expect(all.isFinished)
        #expect(TourScreen.make(all, env).body == "Every key can be changed in Settings.")
    }

    // MARK: Snap and fill

    @Test func fillComesAfterTheSnapAndWaitsForAWindowInTheSpace() {
        var tour = tour(at: .snap)
        tour.handle(.snapped, in: env)
        tour.advance()
        #expect(tour.step == .fill)
        var screen = TourScreen.make(tour, env)
        #expect(screen.title == "Snap and fill")
        #expect(screen.keys == "⌃⇧⌘ H")
        #expect(screen.status == "Waiting for ⌃⇧⌘ H…")
        // ⇧ with a snap key also snaps: that's not the fill.
        let snapped = tour.handle(.snapped, in: env)
        #expect(!snapped)
        let opened = tour.handle(.assistOpened, in: env)
        #expect(!opened)
        screen = TourScreen.make(tour, env)
        #expect(screen.tone == .progress)
        #expect(screen.status == "Now type a window or app and press Return.")
        let filled = tour.handle(.filledBeside, in: env)
        #expect(filled)
        #expect(TourScreen.make(tour, env).status.hasPrefix("Filled."))
        // It never teaches saving from snap assist: the save step does that, with ⌥ Tab.
        #expect(!TourScreen.make(tour, env).status.contains("⌘"))
        tour.advance()
        #expect(tour.isFinished)
    }

    @Test func fillIsBlockedWhenShiftIsOff() {
        var env = self.env
        env.fillKey = .off
        let blocked = TourScreen.make(tour(at: .fill, env: env), env)
        #expect(blocked.keys == nil)
        #expect(blocked.tone == .blocked)
        #expect(blocked.buttons.contains(.changeKeys))
    }

    @Test func fillShowsAPartThatLeavesRoom() {
        var env = self.env
        env.snapAction = .full
        #expect(TourScreen.make(tour(at: .fill, env: env), env).scene == .fill(.left))
    }

    // MARK: Progress from older builds

    /// Skips through a tour resumed from `json`: the steps it shows, in order. Each must be
    /// "Step n of 6" with n going up to 6, so none is missed or shown twice.
    func stepsLeft(resuming json: String) throws -> [TourStep] {
        var tour = Tour(env, restoring: try JSONDecoder().decode(TourProgress.self, from: Data(json.utf8)))
        var shown: [TourStep] = []
        while let step = tour.step, shown.count < 10 {
            shown.append(step)
            let left = TourStep.allCases.count - tour.completed.count - tour.skipped.count
            #expect(TourScreen.make(tour, env).progress == "Step \(7 - left) of 6")
            tour.skip()
        }
        #expect(tour.isFinished)
        #expect(tour.completed.union(tour.skipped) == Set(TourStep.allCases))
        return shown
    }

    /// Paused on each step of the order before 2026-12-25 (launcher, snap, fill, save, restore
    /// after the switch), with some steps skipped: only what was left, each once.
    @Test(arguments: [
        (#"{"step":0,"completed":[],"skipped":[],"version":2}"#, [.switchWindows, .save, .restore, .launcher, .snap, .fill]),
        (#"{"step":1,"completed":[0],"skipped":[],"version":2}"#, [.launcher, .snap, .fill, .save, .restore]),
        (#"{"step":2,"completed":[0],"skipped":[1],"version":2}"#, [.snap, .fill, .save, .restore]),
        (#"{"step":3,"completed":[0,2],"skipped":[1],"version":2}"#, [.fill, .save, .restore]),
        (#"{"step":4,"completed":[0,1,2],"skipped":[3],"version":2}"#, [.save, .restore]),
        (#"{"step":5,"completed":[0,1,2,3,4],"skipped":[],"savedNumber":1,"version":2}"#, [.restore]),
        // Quit while a step's check showed: on from it.
        (#"{"step":2,"completed":[0,1,2],"skipped":[],"version":2}"#, [.fill, .save, .restore]),
        (#"{"step":5,"completed":[0,1,2,3,4,5],"skipped":[],"savedNumber":1,"version":2}"#, []),
        // The last card.
        (#"{"step":6,"completed":[0,1,2,3,4],"skipped":[5],"version":2}"#, []),
    ] as [(String, [TourStep])])
    func aTourInTheOldOrderShowsOnlyWhatWasLeft(json: String, left: [TourStep]) throws {
        #expect(try stepsLeft(resuming: json) == left)
    }

    /// The same from a build with five steps (no version): switch, launcher, snap, save,
    /// restore, numbered 0 to 4. The fill step is new to it, so it comes too.
    @Test(arguments: [
        (#"{"step":0,"completed":[],"skipped":[]}"#, [.switchWindows, .save, .restore, .launcher, .snap, .fill]),
        (#"{"step":1,"completed":[],"skipped":[0]}"#, [.launcher, .snap, .fill, .save, .restore]),
        (#"{"step":2,"completed":[0,1],"skipped":[]}"#, [.snap, .fill, .save, .restore]),
        (#"{"step":3,"completed":[0,1,2],"skipped":[],"savedNumber":null}"#, [.save, .restore, .fill]),
        (#"{"step":4,"completed":[0,1,3],"skipped":[2],"savedNumber":1}"#, [.restore, .fill]),
    ] as [(String, [TourStep])])
    func aFiveStepTourShowsWhatWasLeftAndTheFillStep(json: String, left: [TourStep]) throws {
        #expect(try stepsLeft(resuming: json) == left)
    }

    @Test func aFiveStepTourKeepsItsPlaceAndItsRecap() throws {
        let old = Data(#"{"step":3,"completed":[0,1],"skipped":[2],"savedNumber":null}"#.utf8)
        let decoded = try JSONDecoder().decode(TourProgress.self, from: old)
        #expect(decoded.version == nil)
        #expect(decoded.title == "Save this screen")
        let tour = Tour(env, restoring: decoded)
        #expect(tour.step == .save)
        #expect(tour.completed == [.switchWindows, .launcher])
        #expect(tour.skipped == [.snap])
        #expect(tour.progress == TourProgress(step: 4, completed: [0, 1], skipped: [2], version: 2))
        // Finished in a five-step build: still finished, not brought back for the fill step.
        let done = Data(#"{"step":5,"completed":[0,1,2,3,4],"skipped":[]}"#.utf8)
        #expect(Tour(env, restoring: try JSONDecoder().decode(TourProgress.self, from: done)).isFinished)
    }

    @Test func aTourInTheOldOrderKeepsTheWorkspaceItSaved() throws {
        var env = self.env
        env.savedWorkspaces = [2, 5]
        let old = Data(#"{"step":4,"completed":[0,1,2,3],"skipped":[],"savedNumber":5}"#.utf8)
        var tour = Tour(env, restoring: try JSONDecoder().decode(TourProgress.self, from: old))
        #expect(tour.step == .restore)
        let other = tour.handle(.workspaceRestored(2), in: env)
        #expect(!other)
        let saved = tour.handle(.workspaceRestored(5), in: env)
        #expect(saved)
    }

    // MARK: The setup card

    @Test func withoutControlItStartsOnTheSetupCard() {
        var none = env
        none.hasControl = false
        var tour = Tour(none)
        #expect(tour.phase == .setup)
        #expect(!tour.canSkip)
        let screen = TourScreen.make(tour, none)
        #expect(screen.title == "Command your workspace from the keyboard")
        #expect(screen.stepIndex == nil)
        #expect(screen.buttons == [.later])
        #expect(screen.checklist.map(\.kind) == [.control, .screenRecording])
        let control = screen.checklist[0]
        #expect(control.state == .off)
        #expect(control.buttons == [.turnOnControl])
        #expect(control.isNext)
        // Previews are on in this environment: nothing to do on their row.
        #expect(screen.checklist[1].state == .on)
        #expect(screen.checklist[1].buttons.isEmpty)
        // Gestures and skips don't get past it; only the grant does.
        let r = tour.handle(.windowSwitched, in: none)
        #expect(!r)
        tour.skip()
        #expect(tour.phase == .setup)
        tour.markAsked(.control)
        #expect(TourScreen.make(tour, none).checklist[0].state == .waiting)
        #expect(TourScreen.make(tour, none).checklist[0].detail == "Waiting for Segue's switch…")
        let unchanged = tour.sync(none)
        #expect(!unchanged)
        let changed = tour.sync(env)
        #expect(changed)
        #expect(tour.step == .switchWindows)
        #expect(!tour.askedControl)
    }

    @Test func previewsAreAskedOnTheSetupCardBeforeAnyStep() {
        var off = env
        off.previewsOn = false
        var tour = Tour(off)
        #expect(tour.phase == .setup)
        var screen = TourScreen.make(tour, off)
        #expect(screen.checklist[0].state == .on)
        // The tick says it's on; only VoiceOver hears it in words.
        #expect(screen.checklist[0].detail.isEmpty)
        #expect(screen.checklist[0].spoken == "Control windows. On")
        let previews = screen.checklist[1]
        #expect(previews.state == .off)
        #expect(previews.buttons == [.notNow, .turnOnPreviews])
        #expect(previews.isNext)
        #expect(screen.status.contains("restart"))
        #expect(screen.scene == .previews)
        // Turned on: waiting for the switch and the restart, which Segue can do itself.
        tour.markAsked(.screenRecording)
        screen = TourScreen.make(tour, off)
        #expect(screen.checklist[1].state == .waiting)
        #expect(screen.checklist[1].buttons == [.notNow, .restart])
        // Turned down: on to step 1.
        var declined = off
        declined.previewsDeclined = true
        let moved = tour.sync(declined)
        #expect(moved)
        #expect(tour.step == .switchWindows)
        // And never between steps.
        tour.handle(.windowSwitched, in: off)
        tour.advance()
        #expect(tour.step == .save)
    }

    @Test func controlFirstThenPreviews() {
        var neither = env
        neither.hasControl = false
        neither.previewsOn = false
        var tour = Tour(neither)
        var screen = TourScreen.make(tour, neither)
        #expect(screen.checklist[0].isNext)
        #expect(!screen.checklist[1].isNext)
        #expect(screen.scene == .allow)
        // Control on, previews still to decide: the card stays, with previews next.
        var control = neither
        control.hasControl = true
        let moved = tour.sync(control)
        #expect(!moved)
        screen = TourScreen.make(tour, control)
        #expect(screen.checklist[0].state == .on)
        #expect(screen.checklist[1].isNext)
        #expect(screen.scene == .previews)
    }

    @Test func noSetupCardWhenThereIsNothingToSetUp() {
        #expect(Tour(env).step == .switchWindows)
        var declined = env
        declined.previewsOn = false
        declined.previewsDeclined = true
        #expect(Tour(declined).step == .switchWindows)
        // Declined previews show as off, with a way to turn them on, if control is what's missing.
        declined.hasControl = false
        let row = TourScreen.make(Tour(declined), declined).checklist[1]
        #expect(row.state == .declined)
        #expect(row.buttons == [.turnOnPreviews])
        #expect(!row.isNext)
    }

    // MARK: Saved progress

    @Test func progressRoundTrips() throws {
        var saved = env
        saved.savedWorkspaces = [3]
        var tour = Tour()
        tour.skip()
        tour.handle(.workspaceSaved(3), in: saved); tour.advance()
        #expect(tour.step == .restore)
        let progress = tour.progress
        // The numbers older builds wrote, whatever the order.
        #expect(progress == TourProgress(step: 5, completed: [4], skipped: [0], savedNumber: 3, version: 2))
        let data = try JSONEncoder().encode(progress)
        let decoded = try JSONDecoder().decode(TourProgress.self, from: data)
        let back = Tour(saved, restoring: decoded)
        #expect(back.step == .restore)
        #expect(back.completed == [.save])
        #expect(back.skipped == [.switchWindows])
        #expect(back.restoreTarget(in: saved) == 3)
        #expect(back.welcomeBack)
    }

    @Test func aRestartPausesInsteadOfEnding() {
        var tour = tour(at: .snap)
        let restored = Tour(env, restoring: tour.progress)
        #expect(restored.step == .snap)
        let screen = TourScreen.make(restored, env)
        #expect(screen.status.hasPrefix("Welcome back."))
        #expect(screen.status.contains("⌃⌘ H"))
        #expect(screen.progress == "Step 5 of 6")
        // The welcome goes with the first thing that happens.
        tour = restored
        tour.handle(.windowSwitched, in: env)
        #expect(!TourScreen.make(tour, env).status.hasPrefix("Welcome back."))
    }

    /// Quit on each step, and again while its check shows: the same step, then the next, with
    /// everything before kept.
    @Test func itPicksUpAfterARestartOnEveryStep() throws {
        func relaunch(_ tour: Tour) throws -> Tour {
            Tour(env, restoring: try JSONDecoder().decode(TourProgress.self, from: JSONEncoder().encode(tour.progress)))
        }
        for skips in [false, true] {
            var tour = Tour(env)
            for (i, (step, gesture)) in Self.order.enumerated() {
                tour = try relaunch(tour)
                #expect(tour.step == step)
                #expect(TourScreen.make(tour, env).progress == "Step \(i + 1) of 6")
                #expect((skips ? tour.skipped : tour.completed) == Set(Self.order.prefix(i).map(\.step)))
                if skips { tour.skip() } else { tour.handle(gesture, in: env) }
            }
            tour = try relaunch(tour)
            #expect(tour.isFinished)
            #expect((skips ? tour.skipped : tour.completed).count == 6)
        }
    }

    @Test func savedJustAfterACheckPicksUpAtTheNextStep() {
        var tour = tour(at: .launcher)
        tour.handle(.launcherChose, in: env)
        #expect(tour.justCompleted)
        #expect(Tour(env, restoring: tour.progress).step == .snap)
        // The last step done: the last card.
        var last = self.tour(at: .fill)
        last.handle(.filledBeside, in: env)
        #expect(Tour(env, restoring: last.progress).isFinished)
    }

    @Test func aSavedTourWithoutControlGoesBackToItsStepAfterTheGrant() {
        var none = env
        none.hasControl = false
        var tour = Tour(none, restoring: TourProgress(step: 2, completed: [0, 1]))
        #expect(tour.phase == .setup)
        #expect(tour.progress.step == 2)
        let moved = tour.sync(env)
        #expect(moved)
        #expect(tour.step == .snap)
        // Previews still off don't hold up a tour that's already past the setup card.
        var off = env
        off.previewsOn = false
        #expect(Tour(off, restoring: TourProgress(step: 2, completed: [0, 1])).step == .snap)
    }

    @Test func backFromThePreviewsRestart() {
        var off = env
        off.previewsOn = false
        let before = Tour(off)
        #expect(before.progress == TourProgress(step: nil))
        // Relaunched with previews on: straight to step 1, welcomed back.
        let after = Tour(env, restoring: before.progress)
        #expect(after.step == .switchWindows)
        #expect(TourScreen.make(after, env).status.hasPrefix("Welcome back."))
        // Relaunched with them still off: the setup card again.
        let still = Tour(off, restoring: before.progress)
        #expect(still.phase == .setup)
        #expect(TourScreen.make(still, off).status.hasPrefix("Welcome back."))
    }

    @Test func pausedTitleNamesTheCard() {
        #expect(TourProgress(step: nil).title == "Set up Segue")
        #expect(TourProgress(step: 1).title == "Find anything")
    }

    @Test func eachCardHasItsScene() {
        var env = self.env
        env.snapAction = .topRight
        env.savedWorkspaces = [1]
        var none = env
        none.hasControl = false
        #expect(TourScreen.make(Tour(none), none).scene == .allow)
        #expect(TourScreen.make(tour(at: .switchWindows, env: env), env).scene == .switchWindows)
        #expect(TourScreen.make(tour(at: .launcher, env: env), env).scene == .launcher)
        #expect(TourScreen.make(tour(at: .snap, env: env), env).scene == .snap(.topRight))
        #expect(TourScreen.make(tour(at: .fill, env: env), env).scene == .fill(.topRight))
        #expect(TourScreen.make(tour(at: .save, env: env), env).scene == .save)
        // Workspace 1 was saved on the way: the animation uses its number.
        #expect(TourScreen.make(tour(at: .restore, env: env), env).scene == .restore(number: 1))

        var off = env
        off.previewsOn = false
        #expect(TourScreen.make(Tour(off), off).scene == .previews)

        var done = Tour()
        for _ in TourStep.allCases { done.skip() }
        guard case .finished(let recap, let snap) = TourScreen.make(done, env).scene else {
            Issue.record("The last card has no recap")
            return
        }
        #expect(snap == .topRight)
        #expect(recap.map(\.step) == Self.order.map(\.step))
        #expect(recap.allSatisfy { !$0.done })
    }

    @Test func theRecapTicksOffWhatWasDoneWithYourKeys() {
        var env = self.env
        env.launcherKey = .off
        var tour = Tour()
        tour.handle(.windowSwitched, in: env)
        tour.advance()
        while !tour.isFinished { tour.skip() }
        guard case .finished(let recap, _) = TourScreen.make(tour, env).scene else {
            Issue.record("The last card has no recap")
            return
        }
        #expect(recap.map(\.done) == [true, false, false, false, false, false])
        #expect(recap[0].keys == "⌘ Tab")
        #expect(recap.map(\.keys) == ["⌘ Tab", "⌥ Tab", "⌥ Tab", nil, "⌃⌘ H", "⌃⇧⌘ H"])
        #expect(recap[0].spoken == "Switch windows, ⌘ Tab")
        #expect(recap[3].spoken == "Find anything, Skipped")
    }

    @Test func aBlockedOrFinishedStepKeepsItsScene() {
        var none = env
        none.listedWindows = 0
        #expect(TourScreen.make(Tour(), none).tone == .blocked)
        #expect(TourScreen.make(Tour(), none).scene == .switchWindows)
        var tour = Tour()
        tour.handle(.windowSwitched, in: env)
        #expect(TourScreen.make(tour, env).scene == .switchWindows)
    }

    @Test func quietButtonsAreTheWayOut() {
        #expect(TourScreen.Button.skip.isQuiet)
        #expect(TourScreen.Button.later.isQuiet)
        #expect(!TourScreen.Button.next.isQuiet)
        #expect(!TourScreen.Button.turnOnControl.isQuiet)
        #expect(!TourScreen.Button.restart.isQuiet)
    }

    // MARK: Window previews after the setup card

    @Test func theLastCardOffersPreviewsWhileTheyreOff() {
        var off = env
        off.previewsOn = false
        off.previewsDeclined = true
        var tour = Tour(off)
        for _ in TourStep.allCases { tour.skip() }
        #expect(tour.isFinished)
        var screen = TourScreen.make(tour, off)
        #expect(screen.checklist.map(\.kind) == [.screenRecording])
        #expect(screen.checklist[0].buttons == [.turnOnPreviews])
        // Done stays the one to press.
        #expect(!screen.checklist[0].isNext)
        #expect(screen.buttons == [.openKeys, .done])
        tour.markAsked(.screenRecording)
        screen = TourScreen.make(tour, off)
        #expect(screen.checklist[0].state == .waiting)
        #expect(screen.checklist[0].buttons == [.restart])
        // With previews on, the last card is as before.
        var on = Tour()
        for _ in TourStep.allCases { on.skip() }
        #expect(TourScreen.make(on, env).checklist.isEmpty)
    }

    @Test func theSwitcherNoteShowsAFewTimesOnly() {
        #expect(PreviewsNote.shows(previewsOn: false, timesShown: 0, launcher: false, tourRunning: false))
        #expect(PreviewsNote.shows(previewsOn: false, timesShown: 2, launcher: false, tourRunning: false))
        #expect(!PreviewsNote.shows(previewsOn: false, timesShown: 3, launcher: false, tourRunning: false))
        #expect(!PreviewsNote.shows(previewsOn: true, timesShown: 0, launcher: false, tourRunning: false))
        #expect(!PreviewsNote.shows(previewsOn: false, timesShown: 0, launcher: true, tourRunning: false))
        #expect(!PreviewsNote.shows(previewsOn: false, timesShown: 0, launcher: false, tourRunning: true))
        #expect(PreviewsNote.text.contains("Settings › Switcher"))
    }
}
