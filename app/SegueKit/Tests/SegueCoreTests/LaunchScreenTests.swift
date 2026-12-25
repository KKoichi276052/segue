import Testing
@testable import SegueCore

@Suite struct LaunchScreenTests {
    func screen(usesTour: Bool = true, control: Bool = true, pending: Bool = false, ready: Bool = false,
                paused: Bool = false, seen: Bool = false, unattended: Int = 0) -> LaunchScreen {
        LaunchScreen.choose(usesTour: usesTour, control: control, setupPending: pending, setupReady: ready,
                            tourPaused: paused, tourSeen: seen, unattendedLaunches: unattended)
    }

    @Test func theTourAsksForControlEvenOnceSeen() {
        #expect(screen(control: false, pending: true) == .tour)
        #expect(screen(control: false, pending: true, seen: true) == .tour)
    }

    @Test func aPausedTourStopsOpeningAfterThreeIgnoredLaunches() {
        #expect(screen(paused: true, unattended: 2) == .tour)
        #expect(screen(paused: true, unattended: 3) == .nothing)
        #expect(screen(pending: true, paused: true, unattended: 3) == .nothing)
        #expect(screen(paused: true, seen: true) == .nothing, "a replay waits in the menu")
    }

    @Test func previewsUndecidedOpensTheTourOnceThenTheSetupWindow() {
        #expect(screen(pending: true) == .tour)
        #expect(screen(pending: true, seen: true) == .setupWindow)
    }

    @Test func aFinishedSetupOpensNothingButTheReadyNote() {
        #expect(screen() == .nothing)
        #expect(screen(ready: true, seen: true) == .setupWindow)
    }

    /// VoiceOver, Switch Control, Full Keyboard Access and `--no-input`: the tour's panel never
    /// takes the keyboard.
    @Test func theKeyboardRouteNeverOpensTheTour() {
        for control in [false, true] { for pending in [false, true] { for ready in [false, true] {
            for paused in [false, true] { for seen in [false, true] {
                #expect(screen(usesTour: false, control: control, pending: pending, ready: ready, paused: paused, seen: seen)
                    == (pending || ready ? .setupWindow : .nothing))
            } }
        } } }
    }
}
