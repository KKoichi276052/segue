import CoreGraphics
import Testing
@testable import SegueCore

/// After the focused window closes and leaves its app frontmost with no
/// window, the frontmost window on any display gets focus; otherwise nothing happens.
@Suite struct FocusAfterCloseTests {
    let finder: Int32 = 1, zed: Int32 = 2, safari: Int32 = 3

    var closed: FocusAfterClose.Closed {
        .init(id: 10, pid: finder, wasFullScreen: false)
    }

    func window(_ id: WindowID, pid: Int32) -> WindowInfo {
        WindowInfo(id: id, pid: pid, appName: "", bundleID: nil, title: "", frame: CGRect(x: 50, y: 50, width: 1000, height: 700),
                   isMinimized: false, isAppHidden: false, isOnScreen: true, hasAccessibilityElement: true)
    }

    /// Finder still frontmost with nothing, Zed then Safari behind.
    var state: FocusAfterClose.State {
        var state = FocusAfterClose.State(frontmostPID: finder)
        state.inFront = [window(20, pid: zed), window(30, pid: safari)]
        return state
    }

    @Test func focusesTheFrontmostWindow() {
        #expect(FocusAfterClose.decide(closed, state) == .focus(20))
    }

    @Test func leavesItWhenTheAppFocusedAnotherWindowOrASheet() {
        var state = state
        state.frontmostHasFocusedWindow = true
        #expect(FocusAfterClose.decide(closed, state) == .leave(.appFocusedWindow))
    }

    @Test func leavesItWhenTheAppStillHasAWindowOnScreen() {
        // A replacement window, or one on the other display.
        var state = state
        state.appUsableWindows = 1
        #expect(FocusAfterClose.decide(closed, state) == .leave(.appHasWindows))
    }

    @Test func leavesItWhenAnotherAppCameForward() {
        var state = state
        state.frontmostPID = safari
        #expect(FocusAfterClose.decide(closed, state) == .leave(.otherAppActive))
    }

    @Test func leavesItWhenTheAppQuitOrHid() {
        var quit = state
        quit.appRunning = false
        #expect(FocusAfterClose.decide(closed, quit) == .leave(.appQuit))
        var hidden = state
        hidden.appHidden = true
        #expect(FocusAfterClose.decide(closed, hidden) == .leave(.appHidden))
    }

    @Test func aKeyOrClickDuringTheWaitWins() {
        // ⌘ W then ⌘ N straight away still reaches the app that closed the window.
        var state = state
        state.inputSinceClose = true
        #expect(FocusAfterClose.decide(closed, state) == .leave(.input))
    }

    @Test func neverForAFullScreenWindowOrASpaceChange() {
        var fullScreen = closed
        fullScreen.wasFullScreen = true
        #expect(FocusAfterClose.decide(fullScreen, state) == .leave(.fullScreen))
        var moved = state
        moved.spaceChanged = true
        #expect(FocusAfterClose.decide(closed, moved) == .leave(.spaceChanged))
    }

    @Test func leavesItWhenOnlyTheDesktopIsBehind() {
        var state = state
        state.inFront = []
        #expect(FocusAfterClose.decide(closed, state) == .leave(.nothingBehind))
    }
}
