import CoreGraphics
import Testing
@testable import SegueCore

/// More windows match than a search lists at first: the rest are one row
/// away in the launcher, the workspace composer and snap assist.
@Suite struct SearchOverflowTests {
    static let chrome = (1...7).map {
        WindowInfo(id: WindowID($0), pid: 1, appName: "Google Chrome", bundleID: nil, title: "Page \($0)", frame: .zero,
                   isMinimized: false, isAppHidden: false, isOnScreen: true, hasAccessibilityElement: true)
    }
    let index = SearchIndex(windows: chrome, extras: [.init(id: SearchItemID.app(0), title: "Chrome Remote Desktop", subtitle: "", penalty: 8)])
    let more = SearchItemID.moreWindows(2)

    func rows(_ showsAll: Bool, without placed: Set<WindowID> = []) -> [WindowID] {
        SearchGroup.arrange(index.search("chrome", limit: .max), showsAllWindows: showsAll, excluding: placed)
            .filter { SearchGroup(of: $0) == .windows }
    }

    func launcher() -> SwitcherState {
        var s = SwitcherState()
        _ = s.toggleTap()
        #expect(s.queryChanged("chrome") == [.search("chrome")])
        _ = s.setResults(rows(s.showsAllWindows))
        return s
    }

    @Test func fiveWindowsShowFirstThenARowForTheRest() {
        #expect(rows(false) == [1, 2, 3, 4, 5, more])
        #expect(rows(true) == [1, 2, 3, 4, 5, 6, 7])
        #expect(SearchGroup.arrange([1, 2, 3, 4, 5]) == [1, 2, 3, 4, 5], "nothing left out, no row")
    }

    @Test func otherGroupsKeepTheirPlaceAndLimit() {
        let apps = (0..<7).map(SearchItemID.app), tabs = (0..<8).map(SearchItemID.tab)
        let windows = (1...7).map(WindowID.init)
        #expect(SearchGroup.arrange(apps + windows + tabs, showsAllWindows: true)
            == Array(apps.prefix(5)) + windows + Array(tabs.prefix(6)))
    }

    @Test func returnOnTheRowListsTheRestInTheLauncher() {
        var s = launcher()
        for _ in 0..<5 { _ = s.handle(.arrow(.down), holdKeyDown: false, from: .panel) }
        #expect(s.selectedID == more)
        #expect(s.handle(.enter, holdKeyDown: false, from: .panel).effects == [.search("chrome")])
        _ = s.setResults(rows(s.showsAllWindows))
        #expect(s.phase == .open)
        #expect(s.selectedID == 6, "the first window that was left out")
        _ = s.handle(.arrow(.down), holdKeyDown: false, from: .panel)
        #expect(s.handle(.enter, holdKeyDown: false, from: .panel).effects == [.hide, .focus(7)])
    }

    @Test func clickingTheRowListsTheRestInTheLauncher() {
        var s = launcher()
        #expect(s.choose(more) == [.search("chrome")])
        _ = s.setResults(rows(s.showsAllWindows))
        #expect(s.items == [1, 2, 3, 4, 5, 6, 7] && s.selectedID == 6)
    }

    @Test func anotherSearchStartsWithFiveAgain() {
        var s = launcher()
        _ = s.choose(more)
        _ = s.queryChanged("chrom")
        #expect(!s.showsAllWindows)
        s = launcher()
        _ = s.choose(more)
        _ = s.dismiss()
        _ = s.toggleTap()
        #expect(!s.showsAllWindows)
    }

    /// The selection was far down the full list; the new search has fewer rows.
    @Test func anotherSearchSelectsItsBestMatch() {
        var s = launcher()
        _ = s.choose(more)
        _ = s.setResults(rows(s.showsAllWindows))
        #expect(s.selectedIndex == 5)
        _ = s.queryChanged("chrome 3")
        _ = s.setResults([3, 4])
        #expect(s.selectedIndex == 0 && s.selectedID == 3)

        var assist = AssistState()
        let pick = ComposerPick(source: .window(9), bundleID: "dev.zed.Zed", appPath: "", appName: "Zed", title: "")
        _ = assist.open(from: pick, window: 9, frame: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        _ = assist.queryChanged("chrome")
        _ = assist.setResults(rows(false))
        _ = assist.choose(index: 5)
        _ = assist.setResults(rows(assist.showsAllWindows))
        #expect(assist.selectedID == 6)
        _ = assist.queryChanged("chrome 3")
        #expect(!assist.showsAllWindows)
        _ = assist.setResults([3, 4])
        #expect(assist.selectedID == 3)
        // Clearing the text lists the suggestions from the top.
        _ = assist.handleSearch(.arrow(.down))
        _ = assist.handleSearch(.escape)
        _ = assist.setResults([1, 2, 3])
        #expect(assist.selectedID == 1)
    }

    @Test func windowKeysDoNothingToTheRow() {
        var s = launcher()
        _ = s.handle(.tab(backward: true), holdKeyDown: false, from: .panel)
        #expect(s.selectedID == more)
        #expect(s.handle(.command(.w), holdKeyDown: false, from: .panel).effects == [.cantAsk(.close(more))])
        #expect(s.handle(.command(.q), holdKeyDown: false, from: .panel).effects == [.cantAsk(.quit(more))])
        #expect(s.handle(.command(.m), holdKeyDown: false, from: .panel).effects == [.cantMinimize(more)])
        #expect(s.stashKeyPressed(.left, occupied: false) == [.cantAsk(.replaceEdge(more, .left))])
        #expect(s.phase == .open && s.items.count == 6)
    }

    @Test func theComposerListsTheRestAndAddsOne() {
        var s = ComposerState()
        _ = s.open()
        _ = s.queryChanged("chrome")
        _ = s.setResults(rows(s.showsAllWindows))
        for _ in 0..<5 { _ = s.handleSearch(.arrow(.down)) }
        #expect(s.handleSearch(.enter) == [.search("chrome")])
        _ = s.setResults(rows(s.showsAllWindows))
        #expect(s.items == [1, 2, 3, 4, 5, 6, 7])
        #expect(s.handleSearch(.enter) == [.pick(6)])
        // The windows changed: the row stays selected.
        _ = s.setResults(rows(s.showsAllWindows))
        #expect(s.selectedID == 6)
        _ = s.queryChanged("chrom")
        #expect(!s.showsAllWindows)
        _ = s.setResults(rows(s.showsAllWindows))
        #expect(s.selectedID == 1)
    }

    @Test func snapAssistListsTheRestWithoutThePlacedWindow() {
        var s = AssistState()
        let pick = ComposerPick(source: .window(2), bundleID: "com.google.Chrome", appPath: "", appName: "Google Chrome", title: "Page 2")
        _ = s.open(from: pick, window: 2, frame: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        _ = s.queryChanged("chrome")
        _ = s.setResults(rows(s.showsAllWindows, without: s.memberWindows))
        #expect(s.items == [1, 3, 4, 5, 6, SearchItemID.moreWindows(1)], "five, not counting the one placed")
        for _ in 0..<5 { _ = s.handleSearch(.arrow(.down)) }
        #expect(s.handleSearch(.command(.enter)) == [.search("chrome")], "nothing is placed or saved")
        _ = s.setResults(rows(s.showsAllWindows, without: s.memberWindows))
        #expect(s.selectedID == 7)
        #expect(s.handleSearch(.enter) == [.pick(7)])
    }
}
