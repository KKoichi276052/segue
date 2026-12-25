import Testing
@testable import SegueCore

@Suite struct SwitcherStateTests {
    /// Windows 1–4, most recent first; 1 is focused.
    func state(delay: Int = 100) -> SwitcherState {
        var s = SwitcherState(showDelayMs: delay)
        _ = s.updateWindows([1, 2, 3, 4], focusedID: 1)
        return s
    }

    func key(_ s: inout SwitcherState, _ input: KeyInput) -> [SwitcherEffect] {
        s.handle(input, holdKeyDown: true, from: .eventTap).effects
    }

    @Test func wTwiceClosesTheSelectedWindowAndKeepsTheHold() {
        var s = state()
        _ = key(&s, .tab(backward: false))
        // Asking shows the switcher at once, so nothing is closed unseen.
        #expect(key(&s, .character("w")) == [.cancelScheduledShow, .show, .selectionChanged])
        #expect(s.asking == .close(2))
        #expect(key(&s, .character("w")) == [.closeWindow(2), .selectionChanged])
        #expect(s.asking == nil && s.phase == .holding)
        // The window goes; the selection moves to the card that takes its place.
        _ = s.updateWindows([1, 3, 4], focusedID: 1)
        #expect(s.selectedID == 3)
        // Letting go straight after does nothing: no switch to the card the selection moved to.
        #expect(s.holdKeyReleased() == [.hide])
    }

    @Test func qTwiceQuitsTheApp() {
        var s = state(delay: 0)
        _ = key(&s, .tab(backward: false))
        #expect(key(&s, .character("q")) == [.selectionChanged])
        #expect(s.asking == .quit(2))
        #expect(key(&s, .character("Q")) == [.quitApp(2), .selectionChanged])
    }

    @Test func rTwiceRestartsTheApp() {
        var s = state(delay: 0)
        _ = key(&s, .tab(backward: false))
        #expect(key(&s, .character("r")) == [.selectionChanged])
        #expect(s.asking == .restart(2))
        // Q while asked to restart asks to quit instead; R asks to restart again.
        _ = key(&s, .character("q"))
        #expect(s.asking == .quit(2))
        _ = key(&s, .character("r"))
        #expect(s.asking == .restart(2))
        #expect(key(&s, .character("R")) == [.restartApp(2), .selectionChanged])
        #expect(s.asking == nil && s.justActed)
        #expect(s.holdKeyReleased() == [.hide], "letting go right after doesn't switch")
    }

    @Test func mMinimizesAtOnceAndKeepsTheHold() {
        var s = state()
        _ = key(&s, .tab(backward: false))
        // One press, no question; before the show delay it shows, so nothing goes unseen.
        #expect(key(&s, .character("m")) == [.cancelScheduledShow, .show, .minimizeWindow(2), .selectionChanged])
        #expect(s.asking == nil && s.phase == .holding && s.justActed)
        // Clearing up: the next card, then M again.
        _ = key(&s, .tab(backward: false))
        #expect(!s.justActed && s.selectedID == 3)
        #expect(key(&s, .character("M")) == [.minimizeWindow(3), .selectionChanged])
        // Letting go straight after doesn't switch to the window just minimized.
        #expect(s.holdKeyReleased() == [.hide])
    }

    @Test func mWhileAskedTakesTheQuestionBackAndMinimizes() {
        var s = state(delay: 0)
        _ = key(&s, .tab(backward: false))
        _ = key(&s, .character("w"))
        #expect(s.asking == .close(2))
        #expect(key(&s, .character("m")) == [.minimizeWindow(2), .selectionChanged])
        #expect(s.asking == nil)
    }

    @Test func anyOtherKeyTakesTheQuestionBackAndDoesItsUsualThing() {
        var s = state(delay: 0)
        _ = key(&s, .tab(backward: false))
        _ = key(&s, .character("w"))
        // esc only takes the question back.
        #expect(key(&s, .escape) == [.selectionChanged])
        #expect(s.asking == nil && s.phase == .holding)
        // Tab takes it back and moves.
        _ = key(&s, .character("w"))
        _ = key(&s, .tab(backward: false))
        #expect(s.asking == nil && s.selectedID == 3)
        // Q while asked to close asks to quit instead.
        _ = key(&s, .character("w"))
        _ = key(&s, .character("q"))
        #expect(s.asking == .quit(3))
        // W while asked to quit asks to close instead.
        _ = key(&s, .character("w"))
        #expect(s.asking == .close(3))
    }

    @Test func lettingGoWhileAskedDoesNothing() {
        var s = state(delay: 0)
        _ = key(&s, .tab(backward: false))
        _ = key(&s, .character("q"))
        #expect(s.holdKeyReleased() == [.hide])
        #expect(s.asking == nil)
    }

    @Test func afterClosingAKeyReturnsToNormal() {
        var s = state(delay: 0)
        _ = key(&s, .tab(backward: false))
        _ = key(&s, .character("w"))
        _ = key(&s, .character("w"))
        _ = s.updateWindows([1, 3, 4], focusedID: 1)
        _ = key(&s, .tab(backward: false))
        #expect(!s.justActed && s.selectedID == 4)
        #expect(s.holdKeyReleased() == [.hide, .focus(4)])
    }

    @Test func aWindowThatGoesTakesItsQuestion() {
        var s = state(delay: 0)
        _ = key(&s, .tab(backward: false))
        _ = key(&s, .character("w"))
        _ = s.updateWindows([1, 3, 4], focusedID: 1)
        #expect(s.asking == nil)
    }

    @Test func deleteNoLongerClosesInTheHold() {
        // W closes, as ⌘ W does in any app (owner 2026-11-03).
        var s = state(delay: 0)
        _ = key(&s, .tab(backward: false))
        #expect(key(&s, .delete) == [])
        #expect(s.asking == nil)
    }

    @Test func deleteAndQReachTheSearchFieldInTapMode() {
        var s = state()
        _ = s.toggleTap()
        #expect(s.handle(.delete, holdKeyDown: false, from: .eventTap) == (false, []))
        #expect(s.handle(.character("q"), holdKeyDown: false, from: .panel) == (false, []))
        #expect(s.asking == nil)
    }

    @Test func quickTapSwitchesToPreviousWithoutShowing() {
        var s = state()
        let start = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(start.swallow)
        #expect(start.effects.contains(.scheduleShow(afterMs: 100)))
        #expect(s.phase == .holdPending)
        #expect(s.selectedID == 2)
        let release = s.holdKeyReleased()
        #expect(release == [.cancelScheduledShow, .focus(2)])
        #expect(!release.contains(.show))
        #expect(s.phase == .hidden)
    }

    @Test func holdShowsAfterDelayAndSwitchesOnRelease() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(s.showDelayElapsed() == [.show])
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(s.selectedID == 3)
        #expect(s.holdKeyReleased() == [.hide, .focus(3)])
    }

    @Test func shiftTabGoesBackAndWraps() {
        var s = state()
        _ = s.handle(.tab(backward: true), holdKeyDown: true, from: .eventTap)
        #expect(s.selectedID == 4)
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(s.selectedID == 1)
        _ = s.handle(.tab(backward: true), holdKeyDown: true, from: .eventTap)
        #expect(s.selectedID == 4)
    }

    @Test func tabWithoutTheHoldKeyIsNotOurs() {
        var s = state()
        let r = s.handle(.tab(backward: false), holdKeyDown: false, from: .eventTap)
        #expect(!r.swallow)
        #expect(r.effects.isEmpty)
        #expect(s.handle(.character("a"), holdKeyDown: true, from: .eventTap).swallow == false)
    }

    @Test func arrowsMoveAndShowAtOnce() {
        var s = state()
        s.columns = 2
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        let r = s.handle(.arrow(.down), holdKeyDown: true, from: .eventTap)
        #expect(r.effects.prefix(2) == [.cancelScheduledShow, .show])
        #expect(s.phase == .holding)
        #expect(s.selectedID == 4)
        _ = s.handle(.arrow(.down), holdKeyDown: true, from: .eventTap)
        #expect(s.selectedID == 4, "▼ past the last row stays put")
        _ = s.handle(.arrow(.right), holdKeyDown: true, from: .eventTap)
        #expect(s.selectedID == 1, "◀ ▶ wrap")
    }

    @Test func downIntoAShorterLastRowGoesToItsLastCard() {
        var s = SwitcherState(showDelayMs: 100)
        _ = s.updateWindows([1, 2, 3, 4, 5], focusedID: 1)
        s.columns = 3 // 1 2 3 / 4 5
        _ = key(&s, .tab(backward: false))
        _ = key(&s, .arrow(.right))
        #expect(s.selectedID == 3)
        #expect(key(&s, .arrow(.down)).contains(.selectionChanged))
        #expect(s.selectedID == 5, "nothing under 3: the last card of the row below")
        #expect(key(&s, .arrow(.down)).isEmpty, "nothing below the last row")
        _ = key(&s, .arrow(.up))
        #expect(s.selectedID == 2, "▲ keeps the column")
        _ = key(&s, .arrow(.down))
        #expect(s.selectedID == 5)
        _ = key(&s, .arrow(.up))
        _ = key(&s, .arrow(.up))
        #expect(s.selectedID == 2, "nothing above the first row")
    }

    @Test func hjklMoveLikeTheArrowsDuringAHold() {
        var s = SwitcherState(showDelayMs: 100)
        _ = s.updateWindows([1, 2, 3, 4, 5], focusedID: 1)
        s.columns = 3 // 1 2 3 / 4 5
        _ = key(&s, .tab(backward: false))
        let j = s.handle(.character("j"), holdKeyDown: true, from: .eventTap)
        #expect(j.swallow)
        #expect(j.effects.prefix(2) == [.cancelScheduledShow, .show], "shows at once, as an arrow does")
        #expect(s.selectedID == 5)
        _ = key(&s, .character("k"))
        #expect(s.selectedID == 2)
        _ = key(&s, .character("l"))
        #expect(s.selectedID == 3)
        _ = key(&s, .character("H"))
        #expect(s.selectedID == 2, "with ⇧ too")
    }

    @Test func otherNavigationKeysMoveAndHjklThenDoNothing() {
        var s = SwitcherState(showDelayMs: 100)
        _ = s.updateWindows([1, 2, 3, 4, 5], focusedID: 1)
        s.columns = 3
        s.navigationKeys = NavigationKeys("jkl;")
        _ = key(&s, .tab(backward: false))
        _ = key(&s, .character(";"))
        #expect(s.selectedID == 3, "; is right")
        _ = key(&s, .character("k"))
        #expect(s.selectedID == 5, "k is down")
        #expect(key(&s, .character("h")).isEmpty, "h does nothing now")
        s.navigationKeys = nil
        #expect(key(&s, .character("j")).isEmpty, "off: letters do nothing")
        _ = key(&s, .arrow(.up))
        #expect(s.selectedID == 2, "the arrows still move")
    }

    @Test func hjklTakeAQuestionBackAndMove() {
        var s = state()
        _ = key(&s, .tab(backward: false))
        _ = key(&s, .character("w"))
        #expect(s.asking == .close(2))
        _ = key(&s, .character("l"))
        #expect(s.asking == nil)
        #expect(s.selectedID == 3)
    }

    @Test func hjklTypeInTheLauncher() {
        var s = state()
        _ = s.toggleTap()
        _ = s.queryChanged("a")
        _ = s.setResults([4, 2, 3])
        #expect(s.handle(.character("j"), holdKeyDown: false, from: .panel) == (false, []), "the search field gets it")
        #expect(s.handle(.character("j"), holdKeyDown: false, from: .eventTap) == (false, []))
        #expect(s.selectedID == 4)
    }

    @Test func escapeCancelsWithoutSwitching() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        _ = s.showDelayElapsed()
        #expect(s.handle(.escape, holdKeyDown: true, from: .eventTap).effects == [.hide])
        #expect(s.holdKeyReleased().isEmpty)
    }

    @Test func otherKeysAreSwallowedDuringAHold() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        let r = s.handle(.other, holdKeyDown: true, from: .eventTap)
        #expect(r.swallow)
        #expect(r.effects.isEmpty)
    }

    @Test func lettersAndDigitsDuringAHoldDoNothing() {
        // The window switcher's hold is ⌘ Tab: with ⌘ down they would be ⌘ shortcuts.
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(s.handle(.character("s"), holdKeyDown: true, from: .eventTap) == (true, []))
        #expect(s.handle(.character("1"), holdKeyDown: true, from: .eventTap) == (true, []))
        #expect(s.phase == .holdPending)
        #expect(s.holdKeyReleased() == [.cancelScheduledShow, .focus(2)])
    }

    @Test func theLauncherOpensEmptyAndStaysOpen() {
        var s = state()
        #expect(s.toggleTap() == [.suggest, .show, .takeKeyboard])
        #expect(s.phase == .open)
        #expect(s.isLauncher)
        #expect(s.items.isEmpty, "nothing listed until the app suggests")
        #expect(s.selectedID == nil)
        #expect(s.holdKeyReleased().isEmpty)
        #expect(s.handle(.enter, holdKeyDown: false, from: .panel).effects == [.hide], "return with nothing listed only closes")
        #expect(s.phase == .hidden)
    }

    @Test func theLauncherMovesThroughResultsAndOpensOne() {
        var s = state()
        _ = s.toggleTap()
        _ = s.queryChanged("a")
        _ = s.setResults([4, 2, 3])
        _ = s.handle(.arrow(.down), holdKeyDown: false, from: .panel)
        #expect(s.selectedID == 2, "▼ moves one row in the list")
        _ = s.handle(.arrow(.right), holdKeyDown: false, from: .panel)
        #expect(s.selectedID == 3)
        #expect(s.handle(.enter, holdKeyDown: false, from: .panel).effects == [.hide, .focus(3)])
        #expect(s.closedLauncher, "a launcher choice counts toward most used")
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        _ = s.holdKeyReleased()
        #expect(!s.closedLauncher, "a ⌘ Tab switch doesn't")
    }

    @Test func tapHotkeyAgainCloses() {
        var s = state()
        _ = s.toggleTap()
        #expect(s.toggleTap() == [.hide])
    }

    @Test func tapHotkeyDuringHoldOpensTheLauncher() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(s.toggleTap() == [.cancelScheduledShow, .suggest, .show, .takeKeyboard])
        #expect(s.holdKeyReleased().isEmpty)
        #expect(s.phase == .open)
        #expect(s.items.isEmpty)
    }

    @Test func searchResultsAndEscape() {
        var s = state()
        _ = s.toggleTap()
        #expect(s.queryChanged("ter") == [.search("ter")])
        _ = s.setResults([4, 2])
        #expect(s.items == [4, 2])
        #expect(s.selectedID == 4)
        // First esc clears the search, second closes.
        #expect(s.handle(.escape, holdKeyDown: false, from: .panel).effects == [.clearSearch, .suggest])
        #expect(s.items.isEmpty)
        #expect(s.selectedID == nil)
        #expect(s.handle(.escape, holdKeyDown: false, from: .panel).effects == [.hide])
    }

    @Test func clearingTheFieldEmptiesTheList() {
        var s = state()
        _ = s.toggleTap()
        _ = s.queryChanged("x")
        _ = s.setResults([])
        #expect(s.selectedID == nil)
        #expect(s.handle(.enter, holdKeyDown: false, from: .panel).effects == [.hide])
        _ = s.toggleTap()
        _ = s.queryChanged("x")
        #expect(s.queryChanged("") == [.suggest])
        #expect(s.items.isEmpty)
    }

    @Test func suggestionsShowUntilYouTypeAndComeBackWhenYouClear() {
        var s = state()
        _ = s.toggleTap()
        #expect(s.setSuggestions([3, SearchItemID.app(0)]) == [.selectionChanged])
        #expect(s.selectedID == 3, "the first suggestion is one return away")
        _ = s.handle(.arrow(.down), holdKeyDown: false, from: .panel)
        #expect(s.selectedID == SearchItemID.app(0))
        // A window change re-suggests, keeping the selection.
        #expect(s.updateWindows([1, 2, 3, 4], focusedID: 1) == [.suggest])
        _ = s.setSuggestions([4, SearchItemID.app(0)])
        #expect(s.selectedID == SearchItemID.app(0))
        _ = s.queryChanged("a")
        #expect(s.setSuggestions([4]).isEmpty, "not while searching")
        #expect(s.queryChanged("") == [.suggest])
        #expect(s.handle(.enter, holdKeyDown: false, from: .panel).effects == [.hide], "nothing selected until suggestions arrive")
        _ = s.toggleTap()
        _ = s.setSuggestions([4])
        #expect(s.handle(.enter, holdKeyDown: false, from: .panel).effects == [.hide, .focus(4)])
        #expect(s.closedLauncher)
    }

    @Test func aStashKeyInTheLauncherStashesTheSelectedRowAndCloses() {
        var s = state()
        _ = s.toggleTap()
        _ = s.setSuggestions([3, SearchItemID.app(0)])
        #expect(s.stashKeyPressed(.left, occupied: false) == [.hide, .stashOnEdge(3, .left)])
        #expect(s.phase == .hidden)
        #expect(s.stashKeyPressed(.left, occupied: false).isEmpty, "only while the launcher is open")
        _ = s.toggleTap()
        _ = s.setSuggestions([3, SearchItemID.app(0)])
        _ = s.handle(.arrow(.down), holdKeyDown: false, from: .panel)
        #expect(s.stashKeyPressed(.top, occupied: false) == [.hide, .stashOnEdge(SearchItemID.app(0), .top)], "an app row too")
    }

    @Test func aStashKeyOnAnOccupiedEdgeAsksFirst() {
        var s = state()
        _ = s.toggleTap()
        _ = s.setSuggestions([3, 4])
        #expect(s.stashKeyPressed(.left, occupied: true) == [.selectionChanged])
        #expect(s.asking == .replaceEdge(3, .left))
        #expect(s.phase == .open)
        // Another edge's key asks about that edge instead.
        _ = s.stashKeyPressed(.right, occupied: true)
        #expect(s.asking == .replaceEdge(3, .right))
        #expect(s.stashKeyPressed(.right, occupied: true) == [.hide, .stashOnEdge(3, .right)], "the same key again replaces")
        #expect(s.asking == nil)
        // Any other key takes the question back.
        _ = s.toggleTap()
        _ = s.setSuggestions([3, 4])
        _ = s.stashKeyPressed(.left, occupied: true)
        _ = s.handle(.arrow(.down), holdKeyDown: false, from: .panel)
        #expect(s.asking == nil)
        #expect(s.selectedID == 4)
        _ = s.stashKeyPressed(.left, occupied: true)
        #expect(s.handle(.escape, holdKeyDown: false, from: .panel).effects == [.selectionChanged], "esc only takes it back")
        #expect(s.asking == nil)
        #expect(s.phase == .open)
    }

    @Test func aTabRowCantBeStashed() {
        var s = state()
        _ = s.toggleTap()
        _ = s.setSuggestions([SearchItemID.tab(0)])
        #expect(s.stashKeyPressed(.left, occupied: false) == [.cantAsk(.replaceEdge(SearchItemID.tab(0), .left))])
        #expect(s.phase == .open)
    }

    @Test func aDigitInTheLauncherSearches() {
        var s = state()
        _ = s.toggleTap()
        #expect(s.queryChanged("2") == [.search("2")], "⌥ Tab brings workspaces back now")
    }

    @Test func windowChangesKeepTheSelectedWindow() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(s.selectedID == 3)
        _ = s.updateWindows([5, 1, 3, 4], focusedID: 5)
        #expect(s.selectedID == 3)
        _ = s.updateWindows([5, 1], focusedID: 5)
        #expect(s.selectedID == 1, "the selected window closed: clamp")
    }

    @Test func windowChangesInTheEmptyLauncherReSuggest() {
        var s = state()
        _ = s.toggleTap()
        #expect(s.updateWindows([5, 1, 2], focusedID: 5) == [.suggest])
        #expect(s.items.isEmpty)
    }

    @Test func noDelayShowsAtOnce() {
        var s = state(delay: 0)
        #expect(s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap).effects == [.show, .selectionChanged])
        #expect(s.phase == .holding)
    }

    @Test func noWindows() {
        var s = SwitcherState()
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(s.selectedID == nil)
        #expect(s.holdKeyReleased() == [.cancelScheduledShow])
    }

    @Test func frontmostAppWithoutWindowsSelectsTheMostRecent() {
        var s = SwitcherState()
        _ = s.updateWindows([1, 2], focusedID: nil)
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(s.selectedID == 1)
    }

    @Test func tapHotkeyAfterTheDelayTakesTheKeyboard() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        _ = s.showDelayElapsed()
        #expect(s.toggleTap() == [.suggest, .takeKeyboard])
    }

    @Test func tapHotkeyDuringAHoldComesThroughTheTap() {
        var s = state()
        #expect(s.handle(.tapHotkey, holdKeyDown: true, from: .eventTap).swallow == false, "hidden: the hotkey fires itself")
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        let r = s.handle(.tapHotkey, holdKeyDown: true, from: .eventTap)
        #expect(r.swallow)
        #expect(r.effects == [.cancelScheduledShow, .suggest, .show, .takeKeyboard])
        #expect(s.phase == .open)
        #expect(s.handle(.tapHotkey, holdKeyDown: true, from: .eventTap).swallow == false, "open: the hotkey closes it itself")
    }

    @Test func clickChooses() {
        var s = state()
        _ = s.toggleTap()
        #expect(s.choose(4) == [.hide, .focus(4)])
        #expect(s.dismiss().isEmpty)
    }
}

struct NavigationKeysTests {
    @Test func editingDirectionsPreservesEmptySlotsAndValidatesTheWholeMapping() {
        var draft = NavigationKeyDraft("hjkl")
        draft[1] = ""
        #expect(draft[2] == "k")
        #expect(draft.problem != nil)
        draft[1] = "H"
        #expect(draft.problem != nil)
        draft[1] = "W"
        #expect(draft.problem != nil)
        draft[1] = "A"
        draft[0] = "hx"
        draft[3] = "el"
        #expect(draft.text == "xake")
        #expect(draft.problem == nil)
        for index in 0..<4 { draft[index] = "" }
        #expect(draft == NavigationKeyDraft(""))
        #expect(draft.text == "")
        #expect(draft.problem == nil)
    }

    @Test func readsLeftDownUpRight() {
        let keys = NavigationKeys("hjkl")
        #expect(keys == .vim)
        #expect(keys?.direction(for: "h") == .left)
        #expect(keys?.direction(for: "J") == .down)
        #expect(keys?.direction(for: "k") == .up)
        #expect(keys?.direction(for: "l") == .right)
        #expect(keys?.direction(for: "x") == nil)
        #expect(NavigationKeys("IJKL")?.text == "ijkl", "saved in lowercase")
    }

    @Test func saysWhatsWrong() {
        #expect(NavigationKeys.problem("") == nil, "empty turns them off")
        #expect(NavigationKeys.problem("hjk") != nil)
        #expect(NavigationKeys.problem("hjkll") != nil)
        #expect(NavigationKeys.problem("hhkl") == L("Use four different keys"))
        #expect(NavigationKeys.problem("wasd") == L("\("W") is already used by the switcher"))
        #expect(NavigationKeys.problem("mnop") == L("\("M") is already used by the switcher"))
        #expect(NavigationKeys.problem("dfgh") == L("\("D") is already used by the switcher"))
        #expect(NavigationKeys.problem("1234") == nil, "digits no longer do anything during a hold")
        #expect(NavigationKeys.problem("h kl") != nil)
        #expect(NavigationKeys.problem("hjkä") != nil)
        #expect(NavigationKeys.problem("jkl;") == nil)
        #expect(NavigationKeys("wasd") == nil)
        #expect(NavigationKeys("dfgh") == nil)
        #expect(NavigationKeys("zxcv") == nil, "Z undoes a workspace switch")
    }
}
