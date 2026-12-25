import Foundation
import Testing
@testable import SegueCore

/// The launcher's groups and most-used ranking.
@Suite struct LauncherTests {
    let app = SearchItemID.app
    let tab = SearchItemID.tab

    @Test func groupsComeInTheOrderOfTheirBestResult() {
        // Best is an app, then a window, then a tab, then another app.
        let ranked: [WindowID] = [app(0), 7, tab(0), app(1), 8]
        #expect(SearchGroup.arrange(ranked) == [app(0), app(1), 7, 8, tab(0)])
    }

    @Test func eachGroupIsCapped() {
        let windows = (1...9).map { WindowID($0) }
        let tabs = (0..<9).map { tab($0) }
        let arranged = SearchGroup.arrange(windows + tabs)
        #expect(arranged == Array(windows.prefix(5)) + [SearchItemID.moreWindows(4)] + Array(tabs.prefix(6)))
        #expect(SearchGroup(of: 3) == .windows && SearchGroup(of: app(2)) == .apps && SearchGroup(of: tab(2)) == .tabs)
    }

    @Test func historyFadesByHalfEveryTwoWeeks() {
        var history = LaunchHistory()
        let start = Date(timeIntervalSince1970: 1_000_000)
        history.record("com.tinyspeck.slackmacgap", at: start)
        history.record("com.tinyspeck.slackmacgap", at: start)
        #expect(history.count("com.tinyspeck.slackmacgap", at: start) == 2)
        let later = start.addingTimeInterval(LaunchHistory.halfLife)
        #expect(abs(history.count("com.tinyspeck.slackmacgap", at: later) - 1) < 0.0001)
        #expect(history.count("com.apple.Safari", at: start) == 0)
    }

    @Test func boostGrowsSlowlyAndIsCapped() {
        var history = LaunchHistory()
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(history.boost("x", at: now) == 0)
        history.record("x", at: now)
        #expect(history.boost("x", at: now) == 8)
        history.record("x", at: now)
        #expect(history.boost("x", at: now) == 13)
        for _ in 0..<50 { history.record("x", at: now) }
        #expect(history.boost("x", at: now) == LaunchHistory.maxBoost)
        // Long unused, it stops counting.
        #expect(history.boost("x", at: now.addingTimeInterval(LaunchHistory.halfLife * 12)) == 0)
    }

    @Test func historyRoundTripsAndStaysSmall() throws {
        var history = LaunchHistory()
        let now = Date(timeIntervalSince1970: 1_000_000)
        for i in 0..<(LaunchHistory.capacity + 20) { history.record("app.\(i)", at: now.addingTimeInterval(Double(i))) }
        #expect(history.entries.count == LaunchHistory.capacity)
        #expect(history.entries["app.0"] == nil, "the faintest go first")
        let data = try JSONEncoder().encode(history)
        #expect(try JSONDecoder().decode(LaunchHistory.self, from: data) == history)
    }

    @Test func anAppYouUseOutranksOneYouDont() {
        let extras: [SearchIndex.Extra] = [
            .init(id: app(0), title: "Safari", subtitle: "Safari", penalty: 8),
            .init(id: app(1), title: "Slack", subtitle: "Slack", penalty: 8),
        ]
        #expect(SearchIndex(windows: [], extras: extras).search("s") == [app(0), app(1)], "a tie keeps the catalog order")
        let boosted = SearchIndex(windows: [], extras: extras, boosts: [app(1): 13])
        #expect(boosted.search("s") == [app(1), app(0)])
        // A habit beats a slightly better text match: a word start (80) + 13 beats a prefix (90).
        let near: [SearchIndex.Extra] = [
            .init(id: app(0), title: "Notes", subtitle: "Notes", penalty: 8),
            .init(id: app(1), title: "Sticky Notes", subtitle: "Sticky Notes", penalty: 8),
        ]
        #expect(SearchIndex(windows: [], extras: near, boosts: [app(1): 13]).search("notes").first == app(0), "exact (100) still wins")
        #expect(SearchIndex(windows: [], extras: near, boosts: [app(1): 13]).search("note").first == app(1))
    }
}

@Suite struct SuggestionTests {
    func window(_ id: WindowID, _ bundleID: String) -> WindowInfo {
        WindowInfo(id: id, pid: 1, appName: bundleID, bundleID: bundleID, title: "w\(id)", frame: .zero, isMinimized: false,
                   isAppHidden: false, isOnScreen: true, hasAccessibilityElement: true)
    }

    @Test func mostUsedFirstOneRowPerAppSkippingWhereYouAre() {
        // Most recent first: zed (focused), slack, zed again, notes.
        let windows = [window(1, "zed"), window(2, "slack"), window(3, "zed"), window(4, "notes")]
        let picked = Suggestions.pick(mostUsed: ["zed", "mail", "slack", "gone"], windows: windows, focusedID: 1,
                                      apps: ["mail": SearchItemID.app(5)], excluding: nil)
        // zed: its latest window that isn't focused (3); mail has no window: open the app;
        // slack: its window; gone isn't installed: skipped; notes fills in from recent windows.
        #expect(picked == [3, SearchItemID.app(5), 2, 4])
    }

    @Test func anAppWhoseOnlyWindowIsFocusedIsLeftOut() {
        let picked = Suggestions.pick(mostUsed: ["zed"], windows: [window(1, "zed")], focusedID: 1,
                                      apps: ["zed": SearchItemID.app(0)], excluding: nil)
        #expect(picked.isEmpty)
    }

    @Test func segueIsNeverSuggestedAndTheListIsCapped() {
        let windows = (1...10).map { window(WindowID($0), "app\($0)") }
        let picked = Suggestions.pick(mostUsed: ["segue"], windows: windows + [window(99, "segue")], focusedID: nil,
                                      apps: ["segue": SearchItemID.app(0)], excluding: "segue")
        #expect(picked == [1, 2, 3, 4, 5, 6])
    }

    @Test func switchesCountLessThanLauncherChoices() {
        var history = LaunchHistory()
        let now = Date(timeIntervalSince1970: 1_000_000)
        history.record("launched", at: now)
        history.record("switched", at: now, weight: LaunchHistory.switchWeight)
        history.record("switched", at: now, weight: LaunchHistory.switchWeight)
        #expect(history.mostUsed(at: now) == ["launched", "switched"])
        for _ in 0..<4 { history.record("switched", at: now, weight: LaunchHistory.switchWeight) }
        #expect(history.mostUsed(at: now) == ["switched", "launched"])
    }
}

/// ⌘ W, ⌘ Q and ⌘ R on the launcher's selected row.
@Suite struct LauncherActionTests {
    let app = SearchItemID.app
    let tab = SearchItemID.tab

    /// The launcher open over `rows`, the first selected.
    func launcher(_ rows: [WindowID]) -> SwitcherState {
        var s = SwitcherState(showDelayMs: 0)
        _ = s.updateWindows([1, 2, 3], focusedID: 1)
        _ = s.toggleTap()
        _ = s.setSuggestions(rows)
        return s
    }

    func panel(_ s: inout SwitcherState, _ input: KeyInput) -> [SwitcherEffect] {
        s.handle(input, holdKeyDown: false, from: .panel).effects
    }

    @Test func commandWTwiceClosesTheWindowAndTheLauncherStays() {
        var s = launcher([2, 3])
        #expect(panel(&s, .command(.w)) == [.selectionChanged])
        #expect(s.asking == .close(2))
        // The event tap sees ⌘ W on its way to the panel; that doesn't take it back.
        _ = s.handle(.other, holdKeyDown: false, from: .eventTap)
        #expect(s.asking == .close(2))
        #expect(panel(&s, .command(.w)) == [.closeWindow(2), .selectionChanged])
        #expect(s.asking == nil && !s.justActed && s.isLauncher)
    }

    @Test func commandMMinimizesAWindowRowAtOnceAndTheLauncherStays() {
        var s = launcher([2, 3])
        #expect(panel(&s, .command(.m)) == [.minimizeWindow(2), .selectionChanged])
        #expect(s.asking == nil && !s.justActed && s.isLauncher)
    }

    @Test func commandMOnARowThatIsntAWindowSaysSo() {
        var s = launcher([app(4), tab(1), edge(.left)])
        #expect(panel(&s, .command(.m)) == [.cantMinimize(app(4))])
        _ = panel(&s, .arrow(.down))
        #expect(panel(&s, .command(.m)) == [.cantMinimize(tab(1))])
        _ = panel(&s, .arrow(.down))
        #expect(panel(&s, .command(.m)) == [.cantMinimize(edge(.left))])
        #expect(s.isLauncher)
    }

    @Test func commandMWhileAskedTakesTheQuestionBack() {
        var s = launcher([2, 3])
        _ = panel(&s, .command(.w))
        #expect(s.asking == .close(2))
        #expect(panel(&s, .command(.m)) == [.minimizeWindow(2), .selectionChanged])
        #expect(s.asking == nil)
    }

    @Test func commandRTwiceRestartsAWindowOrAppRow() {
        var s = launcher([app(4), 2])
        _ = panel(&s, .command(.r))
        #expect(s.asking == .restart(app(4)))
        #expect(panel(&s, .command(.r)) == [.restartApp(app(4)), .selectionChanged])
    }

    @Test func rowsThatCantBeAskedSaySo() {
        var s = launcher([app(4), tab(1)])
        #expect(panel(&s, .command(.w)) == [.cantAsk(.close(app(4)))])
        _ = panel(&s, .arrow(.down))
        #expect(panel(&s, .command(.r)) == [.cantAsk(.restart(tab(1)))])
        #expect(s.asking == nil)
    }

    @Test func anotherKeyOrTypingTakesTheQuestionBack() {
        var s = launcher([2, 3])
        _ = panel(&s, .command(.w))
        // esc only takes it back; the launcher stays.
        #expect(panel(&s, .escape) == [.selectionChanged])
        #expect(s.asking == nil && s.isLauncher)
        // An arrow takes it back and moves.
        _ = panel(&s, .command(.r))
        _ = panel(&s, .arrow(.down))
        #expect(s.asking == nil && s.selectedID == 3)
        // ⌘ R after ⌘ W asks the other question.
        _ = panel(&s, .command(.w))
        _ = panel(&s, .command(.r))
        #expect(s.asking == .restart(3))
        // Typing takes it back.
        _ = s.queryChanged("z")
        #expect(s.asking == nil)
    }

    @Test func aClosedRowTakesItsQuestionWithIt() {
        var s = launcher([2, 3])
        _ = panel(&s, .command(.w))
        _ = s.setSuggestions([3])
        #expect(s.asking == nil)
    }
}

/// Tabs opened from the launcher, suggested while still open.
@Suite struct RecentTabsTests {
    let chrome = BrowserTabs.browsers[0], safari = BrowserTabs.browsers[1]

    func tab(_ url: String, _ browser: BrowserTabs.Browser? = nil, index: Int = 1) -> BrowserTabs.Tab {
        .init(browser: browser ?? chrome, windowID: "1", index: index, title: url, url: url)
    }

    @Test func mostRecentFirstOnlyWhileOpen() {
        var recent = RecentTabs()
        recent.record(tab("a"))
        recent.record(tab("b"))
        recent.record(tab("c"))
        recent.record(tab("a"))
        // c is closed; b is open twice; the same page in Safari is another tab.
        let open = [tab("x"), tab("b"), tab("a", safari), tab("b", index: 4), tab("a")]
        #expect(recent.pick(open: open) == [4, 1])
    }

    @Test func keepsAFewAndSuggestsFewer() {
        var recent = RecentTabs()
        for i in 0..<30 { recent.record(tab("p\(i)")) }
        #expect(recent.keys.count == RecentTabs.capacity)
        let open = (0..<30).map { tab("p\($0)") }
        #expect(recent.pick(open: open) == [29, 28, 27])
    }
}

extension LauncherActionTests {
    @Test func commandQTwiceQuitsAWindowOrAppRow() {
        var s = launcher([app(4), tab(1)])
        _ = panel(&s, .command(.q))
        #expect(s.asking == .quit(app(4)))
        #expect(panel(&s, .command(.q)) == [.quitApp(app(4)), .selectionChanged])
        _ = panel(&s, .arrow(.down))
        #expect(panel(&s, .command(.q)) == [.cantAsk(.quit(tab(1)))])
    }
}

extension LauncherActionTests {
    @Test func commandNOpensANewWindowOfAnyRowWithoutAsking() {
        var s = launcher([2, app(4), tab(1)])
        #expect(panel(&s, .command(.n)) == [.newWindow(2, isPrivate: false)])
        _ = panel(&s, .arrow(.down))
        #expect(panel(&s, .command(.n)) == [.newWindow(app(4), isPrivate: false)])
        _ = panel(&s, .arrow(.down))
        #expect(panel(&s, .command(.shiftN)) == [.newWindow(tab(1), isPrivate: true)])
        // The app closes the launcher once it knows it can; the state doesn't ask.
        #expect(s.asking == nil && s.isLauncher)
    }

    @Test func commandNTakesAQuestionBack() {
        var s = launcher([2, 3])
        _ = panel(&s, .command(.w))
        #expect(panel(&s, .command(.n)).contains(.newWindow(2, isPrivate: false)))
        #expect(s.asking == nil)
    }

    @Test func commandNDoesNothingDuringAHoldOrWithNoRows() {
        var hold = SwitcherState(showDelayMs: 0)
        _ = hold.updateWindows([1, 2], focusedID: 1)
        _ = hold.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(hold.handle(.command(.n), holdKeyDown: true, from: .eventTap).effects.isEmpty)
        var empty = launcher([])
        #expect(panel(&empty, .command(.shiftN)).isEmpty)
    }
}

/// The Segue Settings row and ⌘ , (the way back in with the menu bar item hidden).
extension LauncherActionTests {
    @Test func settingsRowIsItsOwnKindInTheAppsGroup() {
        let settings = SearchItemID.settings
        #expect(SearchItemID.kind(of: settings) == .settings)
        #expect(SearchGroup(of: settings) == .apps)
        #expect(SearchItemID.kind(of: app(0)) == .app(0) && SearchItemID.kind(of: tab(0)) == .tab(0))
    }

    @Test func commandCommaClosesTheLauncherAndOpensSettings() {
        var s = launcher([2, app(4)])
        let effects = panel(&s, .command(.comma))
        #expect(effects.last == .focus(SearchItemID.settings))
        #expect(effects.contains(.hide))
        #expect(!s.isLauncher)
    }

    @Test func settingsRowCantBeClosedQuitRestartedOrStashed() {
        let settings = SearchItemID.settings
        var s = launcher([settings])
        #expect(panel(&s, .command(.w)) == [.cantAsk(.close(settings))])
        #expect(panel(&s, .command(.q)) == [.cantAsk(.quit(settings))])
        #expect(panel(&s, .command(.r)) == [.cantAsk(.restart(settings))])
        #expect(s.stashKeyPressed(.left, occupied: false) == [.cantAsk(.replaceEdge(settings, .left))])
        #expect(panel(&s, .enter).last == .focus(settings))
    }
}

/// Stashed rows: the launcher shows the stash edges, and ⌘ ⌫ twice frees one.
extension LauncherActionTests {
    var edge: (StashEdge) -> WindowID { SearchItemID.edge }

    @Test func aStashedRowIsItsOwnKindListedAmongTheWindows() {
        for e in StashEdge.allCases {
            #expect(SearchItemID.kind(of: edge(e)) == .edge(e))
            #expect(SearchGroup(of: edge(e)) == .windows)
        }
        #expect(Set(StashEdge.allCases.map(edge)).count == 4)
        #expect(SearchItemID.kind(of: 1) == .window && SearchItemID.kind(of: 3_000_000) == .window)
        #expect(SearchItemID.kind(of: SearchItemID.settings) == .settings && SearchItemID.kind(of: app(0)) == .app(0))
    }

    @Test func commandDeleteTwiceFreesTheEdgeAndTheLauncherStays() {
        var s = launcher([2, edge(.left)])
        _ = panel(&s, .arrow(.down))
        #expect(s.takesCommand(.delete))
        #expect(panel(&s, .command(.delete)) == [.selectionChanged])
        #expect(s.asking == .free(edge(.left)))
        #expect(panel(&s, .command(.delete)) == [.freeEdge(.left), .selectionChanged])
        #expect(s.asking == nil && !s.justActed && s.isLauncher)
    }

    @Test func commandDeleteElsewhereIsTheSearchFields() {
        var s = launcher([2, app(4), tab(0), SearchItemID.settings])
        for _ in 0..<4 {
            #expect(!s.takesCommand(.delete))
            #expect(s.handle(.command(.delete), holdKeyDown: false, from: .panel) == (false, []))
            #expect(s.asking == nil)
            _ = panel(&s, .arrow(.down))
        }
        #expect(s.takesCommand(.w) && s.takesCommand(.comma), "the other ⌘ keys are always the launcher's")
        var empty = launcher([])
        #expect(!empty.takesCommand(.delete))
        #expect(empty.handle(.command(.delete), holdKeyDown: false, from: .panel) == (false, []))
    }

    @Test func anyOtherKeyTakesTheFreeQuestionBack() {
        var s = launcher([edge(.top), 2])
        _ = panel(&s, .command(.delete))
        #expect(panel(&s, .escape) == [.selectionChanged], "esc only takes it back")
        #expect(s.asking == nil && s.isLauncher)
        _ = panel(&s, .command(.delete))
        _ = panel(&s, .arrow(.down))
        #expect(s.asking == nil && s.selectedID == 2)
        _ = panel(&s, .arrow(.up))
        _ = panel(&s, .command(.delete))
        _ = s.queryChanged("n")
        #expect(s.asking == nil, "typing takes it back")
    }

    @Test func returnOnAStashedRowChoosesIt() {
        var s = launcher([edge(.right)])
        #expect(panel(&s, .enter) == [.hide, .focus(edge(.right))])
        #expect(s.closedLauncher)
    }

    @Test func aStashedRowActsAsItsWindowForCloseQuitAndRestart() {
        var s = launcher([edge(.left)])
        #expect(panel(&s, .command(.w)) == [.selectionChanged])
        #expect(panel(&s, .command(.w)) == [.closeWindow(edge(.left)), .selectionChanged])
        _ = panel(&s, .command(.q))
        #expect(panel(&s, .command(.q)) == [.quitApp(edge(.left)), .selectionChanged])
        _ = panel(&s, .command(.r))
        #expect(panel(&s, .command(.r)) == [.restartApp(edge(.left)), .selectionChanged])
    }

    @Test func aStashKeyOnAStashedRowMovesItOrAsks() {
        var s = launcher([edge(.left)])
        #expect(s.stashKeyPressed(.left, occupied: false) == [.hide, .stashOnEdge(edge(.left), .left)], "its own edge: in or out")
        var t = launcher([edge(.left)])
        #expect(t.stashKeyPressed(.top, occupied: true) == [.selectionChanged])
        #expect(t.asking == .replaceEdge(edge(.left), .top))
        #expect(t.stashKeyPressed(.top, occupied: true) == [.hide, .stashOnEdge(edge(.left), .top)])
    }
}

/// The Quit Apps With No Windows row: return asks, return again quits them and closes.
extension LauncherActionTests {
    var quitRow: WindowID { SearchItemID.quitWindowless }

    @Test func quitRowIsItsOwnKindInTheAppsGroup() {
        #expect(SearchItemID.kind(of: quitRow) == .quitWindowless)
        #expect(SearchGroup(of: quitRow) == .apps)
        #expect(SearchItemID.kind(of: SearchItemID.newWorkspace) == .newWorkspace, "doesn't take another row's ID")
    }

    @Test func returnAsksThenReturnAgainQuitsThemAndCloses() {
        var s = launcher([quitRow, 2])
        #expect(panel(&s, .enter) == [.selectionChanged])
        #expect(s.asking == .quit(quitRow) && s.isLauncher)
        let effects = panel(&s, .enter)
        #expect(effects.last == .quitWindowlessApps)
        #expect(effects.contains(.hide))
        #expect(!s.isLauncher && s.asking == nil)
    }

    @Test func commandQAsksAndConfirmsToo() {
        var s = launcher([quitRow])
        #expect(panel(&s, .command(.q)) == [.selectionChanged])
        #expect(panel(&s, .command(.q)).last == .quitWindowlessApps)
    }

    @Test func anotherKeyTakesTheQuestionBack() {
        var s = launcher([quitRow, 2])
        _ = panel(&s, .enter)
        _ = panel(&s, .arrow(.down))
        #expect(s.asking == nil)
        #expect(panel(&s, .enter).last == .focus(2), "return on the next row switches, as usual")
        var e = launcher([quitRow])
        _ = panel(&e, .enter)
        #expect(panel(&e, .escape) == [.selectionChanged])
        #expect(e.asking == nil && e.isLauncher)
    }

    @Test func withEveryAppWindowedItSaysSoAndDoesntAsk() {
        var s = launcher([quitRow])
        s.hasWindowlessApps = false
        #expect(panel(&s, .enter) == [.cantAsk(.quit(quitRow))])
        #expect(panel(&s, .command(.q)) == [.cantAsk(.quit(quitRow))])
        #expect(s.asking == nil && s.isLauncher)
    }

    @Test func quitRowCantBeClosedRestartedMinimizedOrStashed() {
        var s = launcher([quitRow])
        #expect(panel(&s, .command(.w)) == [.cantAsk(.close(quitRow))])
        #expect(panel(&s, .command(.r)) == [.cantAsk(.restart(quitRow))])
        #expect(panel(&s, .command(.m)) == [.cantMinimize(quitRow)])
        #expect(s.stashKeyPressed(.left, occupied: false) == [.cantAsk(.replaceEdge(quitRow, .left))])
    }
}
