import CoreGraphics
import Foundation
import Testing
@testable import SegueCore

@Suite struct WorkspaceSwitcherStateTests {
    /// Workspaces 2, 1, 4 saved, most recently used first.
    func state(order: [Int] = [2, 1, 4], delay: Int = 100) -> WorkspaceSwitcherState {
        var s = WorkspaceSwitcherState(showDelayMs: delay)
        s.order = order
        return s
    }

    @Test func quickTapBringsBackThePreviousWorkspaceWithoutShowing() {
        var s = state()
        let start = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(start.swallow)
        #expect(start.effects == [.scheduleShow(afterMs: 100), .selectionChanged])
        #expect(s.phase == .holdPending)
        #expect(s.selected == 1, "the first card is the current workspace; a tap goes to the one before")
        #expect(s.holdKeyReleased() == [.cancelScheduledShow, .restoreWorkspace(1)])
        #expect(s.phase == .hidden)
    }

    @Test func holdShowsAfterTheDelayAndBringsBackTheSelectionOnRelease() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.showDelayElapsed() == [.show])
        #expect(s.isVisible)
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.selected == 4)
        #expect(s.holdKeyReleased() == [.hide, .restoreWorkspace(4)])
    }

    @Test func shiftTabStartsAtTheLastWorkspaceAndTabWrapsThroughTheSaveCard() {
        var s = state()
        _ = s.handle(.tab(backward: true), holdKeyDown: true)
        #expect(s.selected == 4, "a first press never lands on the save card")
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.isSaveCardSelected)
        #expect(s.selected == nil)
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.selected == 2)
        _ = s.handle(.tab(backward: true), holdKeyDown: true)
        #expect(s.isSaveCardSelected)
    }

    @Test func nClosesTheHoldAndOpensTheComposer() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.handle(.character("n"), holdKeyDown: true) == (true, [.cancelScheduledShow, .composeWorkspace]))
        #expect(s.phase == .hidden)
        #expect(s.holdKeyReleased() == [], "letting go of ⌥ afterwards brings nothing back")
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.showDelayElapsed()
        #expect(s.handle(.character("N"), holdKeyDown: true).effects == [.hide, .composeWorkspace])
    }

    @Test func zClosesTheHoldAndUndoesTheLastSwitch() {
        var s = state()
        s.canUndo = true
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.handle(.character("z"), holdKeyDown: true) == (true, [.cancelScheduledShow, .undoSwitch]))
        #expect(s.phase == .hidden)
        #expect(s.holdKeyReleased() == [], "letting go of ⌥ afterwards brings nothing back")
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.showDelayElapsed()
        #expect(s.handle(.character("Z"), holdKeyDown: true).effects == [.hide, .undoSwitch])
    }

    @Test func zWithNothingToUndoSaysSoAndKeepsTheHold() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.handle(.character("z"), holdKeyDown: true) == (true, [.nothingToUndo]))
        #expect(s.isActive)
    }

    @Test func oneWorkspaceIsSelectedAndPutBackInPlace() {
        var s = state(order: [3])
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.holdKeyReleased() == [.cancelScheduledShow, .restoreWorkspace(3)])
    }

    @Test func noWorkspacesSelectsTheSaveCardAndReleasingSaves() {
        var s = state(order: [])
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.isSaveCardSelected)
        #expect(s.showDelayElapsed() == [.show])
        #expect(s.holdKeyReleased() == [.hide, .saveNewWorkspace])
    }

    @Test func aQuickTapNeverSaves() {
        var s = state(order: [])
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.isSaveCardSelected)
        #expect(s.holdKeyReleased() == [.cancelScheduledShow], "released before the switcher showed")
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.handle(.enter, holdKeyDown: true).effects == [.cancelScheduledShow])
    }

    @Test func releasingOnTheSaveCardAfterOthersSaves() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.isSaveCardSelected)
        _ = s.showDelayElapsed()
        #expect(s.handle(.enter, holdKeyDown: true).effects == [.hide, .saveNewWorkspace])
    }

    @Test func withAllNineUsedTheSaveCardDoesNothing() {
        var s = state(order: Array(1...9))
        _ = s.handle(.tab(backward: true), holdKeyDown: true)
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.isSaveCardSelected)
        #expect(s.isFull)
        _ = s.showDelayElapsed()
        #expect(s.holdKeyReleased() == [.hide])
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.showDelayElapsed()
        #expect(s.choose(index: 9) == [.hide])
    }

    @Test func tabWithoutTheHoldKeyIsNotOurs() {
        var s = state()
        #expect(s.handle(.tab(backward: false), holdKeyDown: false) == (false, []))
        #expect(s.handle(.character("1"), holdKeyDown: true) == (false, []))
    }

    @Test func arrowsMoveAndShowAtOnce() {
        var s = state()
        s.columns = 2
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        let down = s.handle(.arrow(.down), holdKeyDown: true)
        #expect(down.effects == [.cancelScheduledShow, .show, .selectionChanged])
        #expect(s.isSaveCardSelected, "▼ from the second card in a 2-column grid: the save card")
        #expect(s.handle(.arrow(.down), holdKeyDown: true).effects.isEmpty, "nothing below the last row")
        _ = s.handle(.arrow(.left), holdKeyDown: true)
        #expect(s.selected == 4)
        _ = s.handle(.arrow(.up), holdKeyDown: true)
        #expect(s.selected == 2)
    }

    @Test func downIntoAShorterLastRowGoesToItsLastCard() {
        var s = state()
        s.columns = 3 // 2 1 4 / save
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.handle(.arrow(.right), holdKeyDown: true)
        #expect(s.selected == 4)
        _ = s.handle(.arrow(.down), holdKeyDown: true)
        #expect(s.isSaveCardSelected, "nothing under 4: the save card")
        #expect(s.handle(.arrow(.down), holdKeyDown: true).effects.isEmpty, "no edge cards below")
    }

    @Test func hjklMoveLikeTheArrows() {
        var s = state()
        s.columns = 2 // 2 1 / 4 save
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        let j = s.handle(.character("j"), holdKeyDown: true)
        #expect(j.effects == [.cancelScheduledShow, .show, .selectionChanged])
        #expect(s.isSaveCardSelected)
        _ = s.handle(.character("h"), holdKeyDown: true)
        #expect(s.selected == 4)
        _ = s.handle(.character("k"), holdKeyDown: true)
        #expect(s.selected == 2)
        _ = s.handle(.character("l"), holdKeyDown: true)
        #expect(s.selected == 1)
        #expect(s.handle(.character("s"), holdKeyDown: true).effects == [.saveWorkspace(1)], "S still saves")
    }

    @Test func escapeCancels() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.showDelayElapsed()
        #expect(s.handle(.escape, holdKeyDown: true).effects == [.hide])
        #expect(s.holdKeyReleased().isEmpty)
    }

    @Test func returnBringsBackTheSelection() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.showDelayElapsed()
        #expect(s.handle(.enter, holdKeyDown: true).effects == [.hide, .restoreWorkspace(1)])
        #expect(s.holdKeyReleased().isEmpty)
    }

    @Test func lettersAndDigitsDoNothing() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.handle(.character("4"), holdKeyDown: true) == (true, []), "a saved workspace's digit no longer brings it back")
        #expect(s.handle(.character("7"), holdKeyDown: true) == (true, []))
        #expect(s.handle(.character("a"), holdKeyDown: true) == (true, []))
        #expect(s.handle(.other, holdKeyDown: true) == (true, []))
        #expect(s.handle(.tapHotkey, holdKeyDown: true) == (true, []))
        #expect(s.phase == .holdPending)
    }

    @Test func sReplacesTheSelectedWorkspaceShowsAndKeepsHolding() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.handle(.character("s"), holdKeyDown: true).effects == [.cancelScheduledShow, .show, .saveWorkspace(1)])
        #expect(s.phase == .holding)
        #expect(s.handle(.character("S"), holdKeyDown: true).effects == [.saveWorkspace(1)], "with Shift too")
    }

    @Test func sOnTheSaveCardDoesNothing() {
        var s = state(order: [])
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.handle(.character("s"), holdKeyDown: true) == (true, []))
    }

    @Test func replacingAWorkspaceKeepsTheCardsInPlace() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        s.order = [1, 2, 4]  // workspace 1 was replaced, so it's now the most recently used
        #expect(s.items == [2, 1, 4])
        #expect(s.selected == 1)
    }

    @Test func aNewOrderKeepsTheSelectedWorkspace() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.selected == 1)
        s.order = [5, 2, 1, 4]  // saved 5 during the hold
        #expect(s.items == [5, 2, 1, 4])
        #expect(s.selected == 1)
        s.order = [5, 2, 4]
        #expect(s.selected == 4, "the selected one is gone: clamp")
    }

    @Test func aNewWorkspaceKeepsTheSaveCardSelected() {
        var s = state(order: [])
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        s.order = [3]
        #expect(s.items == [3])
        #expect(s.isSaveCardSelected)
    }

    @Test func clickChoosesAndDismissCloses() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.showDelayElapsed()
        #expect(s.choose(index: 2) == [.hide, .restoreWorkspace(4)])
        #expect(s.dismiss().isEmpty)
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.showDelayElapsed()
        #expect(s.choose(index: 3) == [.hide, .saveNewWorkspace], "the save card")
        #expect(s.choose(index: 0).isEmpty, "already closed")
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.dismiss() == [.cancelScheduledShow])
    }

    // MARK: Delete

    /// Holding with workspace 1 selected (the second card), shown.
    func holding() -> WorkspaceSwitcherState {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        _ = s.showDelayElapsed()
        return s
    }

    @Test func theFirstDeleteOnlyAsksAndShowsTheSwitcher() {
        var s = state()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.phase == .holdPending)
        #expect(s.handle(.delete, holdKeyDown: true) == (true, [.cancelScheduledShow, .show, .selectionChanged]))
        #expect(s.askingDelete == 1)
        #expect(s.isVisible, "never deleted unseen")
        #expect(s.items == [2, 1, 4])
    }

    @Test func aSecondDeleteDeletesAndKeepsTheHold() {
        var s = holding()
        _ = s.handle(.delete, holdKeyDown: true)
        #expect(s.handle(.delete, holdKeyDown: true) == (true, [.deleteWorkspace(1)]))
        #expect(s.askingDelete == nil)
        #expect(s.isVisible)
        s.order = [2, 4]  // the app deleted it
        #expect(s.items == [2, 4])
        #expect(s.selected == 4, "the card that takes its place")
        #expect(s.justDeleted)
        #expect(s.holdKeyReleased() == [.hide], "letting go right after a delete brings nothing back")
        #expect(s.justDeleted == false)
    }

    @Test func afterADeleteAnyKeyReturnsToNormal() {
        var s = holding()
        _ = s.handle(.delete, holdKeyDown: true)
        _ = s.handle(.delete, holdKeyDown: true)
        s.order = [2, 4]
        #expect(s.handle(.character("x"), holdKeyDown: true) == (true, [.selectionChanged]), "redraws the hint")
        #expect(s.justDeleted == false)
        #expect(s.holdKeyReleased() == [.hide, .restoreWorkspace(4)])

        s = holding()
        _ = s.handle(.delete, holdKeyDown: true)
        _ = s.handle(.delete, holdKeyDown: true)
        s.order = [2, 4]
        #expect(s.handle(.tab(backward: true), holdKeyDown: true).effects == [.selectionChanged])
        #expect(s.holdKeyReleased() == [.hide, .restoreWorkspace(2)])

        s = holding()
        _ = s.handle(.delete, holdKeyDown: true)
        _ = s.handle(.delete, holdKeyDown: true)
        s.order = [2, 4]
        #expect(s.handle(.enter, holdKeyDown: true).effects == [.hide, .restoreWorkspace(4)], "return is a deliberate choice")
    }

    @Test func aSecondWorkspaceCanBeDeletedInTheSameHold() {
        var s = holding()
        _ = s.handle(.delete, holdKeyDown: true)
        _ = s.handle(.delete, holdKeyDown: true)
        s.order = [2, 4]
        #expect(s.handle(.delete, holdKeyDown: true).effects == [.selectionChanged])
        #expect(s.askingDelete == 4)
        #expect(s.handle(.delete, holdKeyDown: true).effects == [.deleteWorkspace(4)])
        s.order = [2]
        #expect(s.isSaveCardSelected)
        #expect(s.holdKeyReleased() == [.hide], "never saves right after a delete either")
    }

    @Test func deletingTheLastCardSelectsTheSaveCard() {
        var s = holding()
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.selected == 4)
        _ = s.handle(.delete, holdKeyDown: true)
        #expect(s.handle(.delete, holdKeyDown: true).effects == [.deleteWorkspace(4)])
        s.order = [2, 1]
        #expect(s.isSaveCardSelected)
        #expect(s.holdKeyReleased() == [.hide], "letting go doesn't save")
    }

    @Test func deletingKeepsTheOtherCardsInPlaceAfterAReplace() {
        var s = holding()
        s.order = [4, 2, 1]  // S replaced 4, so it's now the most recently used
        #expect(s.items == [2, 1, 4])
        _ = s.handle(.delete, holdKeyDown: true)
        _ = s.handle(.delete, holdKeyDown: true)
        s.order = [4, 2]
        #expect(s.items == [2, 4], "cards keep their order until the switcher closes")
        #expect(s.selected == 4)
    }

    @Test func escTakesBackOnlyTheQuestion() {
        var s = holding()
        _ = s.handle(.delete, holdKeyDown: true)
        #expect(s.handle(.escape, holdKeyDown: true) == (true, [.selectionChanged]))
        #expect(s.askingDelete == nil)
        #expect(s.isVisible)
        #expect(s.handle(.escape, holdKeyDown: true).effects == [.hide], "a second esc cancels")
    }

    @Test func anyOtherKeyTakesItBackAndDoesItsUsualThing() {
        var s = holding()
        _ = s.handle(.delete, holdKeyDown: true)
        #expect(s.handle(.tab(backward: false), holdKeyDown: true).effects == [.selectionChanged])
        #expect(s.askingDelete == nil)
        #expect(s.selected == 4)

        _ = s.handle(.delete, holdKeyDown: true)
        #expect(s.handle(.character("s"), holdKeyDown: true).effects == [.selectionChanged, .saveWorkspace(4)])
        #expect(s.askingDelete == nil)

        _ = s.handle(.delete, holdKeyDown: true)
        #expect(s.handle(.character("x"), holdKeyDown: true) == (true, [.selectionChanged]))
        #expect(s.askingDelete == nil)
    }

    @Test func returnWhileAskedTakesItBackAndBringsTheWorkspaceBack() {
        var s = holding()
        _ = s.handle(.delete, holdKeyDown: true)
        #expect(s.handle(.enter, holdKeyDown: true).effects == [.hide, .restoreWorkspace(1)])
    }

    @Test func lettingGoWhileAskedDoesNothing() {
        var s = holding()
        _ = s.handle(.delete, holdKeyDown: true)
        #expect(s.holdKeyReleased() == [.hide], "no delete, nothing brought back")
        #expect(s.askingDelete == nil)
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.askingDelete == nil, "a new hold starts fresh")
    }

    @Test func deleteOnTheSaveCardDoesNothing() {
        var s = state(order: [])
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.handle(.delete, holdKeyDown: true) == (true, []))
        #expect(s.askingDelete == nil)
    }

    @Test func deleteOutsideAHoldIsNotOurs() {
        var s = state()
        #expect(s.handle(.delete, holdKeyDown: true) == (false, []))
    }

    @Test func noDelayShowsAtOnce() {
        var s = state(delay: 0)
        #expect(s.handle(.tab(backward: false), holdKeyDown: true).effects == [.show, .selectionChanged])
        #expect(s.phase == .holding)
    }
}

@Suite struct WorkspaceOrderTests {
    func workspace(_ n: Int, saved: TimeInterval, used: TimeInterval? = nil) -> Workspace {
        var w = Workspace(number: n, slots: [], savedAt: Date(timeIntervalSince1970: saved))
        w.usedAt = used.map { Date(timeIntervalSince1970: $0) }
        return w
    }

    @Test func mostRecentlyUsedFirstWithSavingCountingAsUse() {
        let list = [workspace(1, saved: 10, used: 50), workspace(2, saved: 40), workspace(3, saved: 5, used: 60)]
        #expect(WorkspaceStore.recentFirst(list) == [3, 1, 2])
    }

    @Test func tiesGoByNumber() {
        #expect(WorkspaceStore.recentFirst([workspace(4, saved: 1), workspace(2, saved: 1)]) == [2, 4])
    }

    @Test func markUsedMovesAWorkspaceToTheFrontAndPersists() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("segue-order-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var store = WorkspaceStore(url: url)
        store.set(workspace(1, saved: 10))
        store.set(workspace(2, saved: 20))
        #expect(store.recentFirst == [2, 1])
        store.markUsed(1, at: Date(timeIntervalSince1970: 30))
        #expect(store.recentFirst == [1, 2])
        try store.save()
        #expect(WorkspaceStore(url: url).recentFirst == [1, 2])
    }

    @Test func filesSavedBeforeUsedAtStillLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("segue-old-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"[{"number":3,"savedAt":"2026-11-01T10:00:00Z","slots":[]}]"#.utf8).write(to: url)
        let store = WorkspaceStore(url: url)
        #expect(store.recentFirst == [3])
        #expect(store.workspaces[3]?.usedAt == nil)
    }
}

@Suite struct LayoutMapTests {
    @Test func aWindowsIconGoesWhereNothingInFrontCoversIt() {
        let front = CGRect(x: 20, y: 10, width: 60, height: 70)
        let parts = LayoutMap.visibleParts([front, CGRect(x: 0, y: 0, width: 60, height: 80), CGRect(x: 90, y: 0, width: 10, height: 80)])
        #expect(parts == [front, CGRect(x: 0, y: 0, width: 20, height: 80), CGRect(x: 90, y: 0, width: 10, height: 80)])
    }

    @Test func aWindowBehindSeveralKeepsAPartNoneOfThemCovers() {
        let covers = [CGRect(x: 0, y: 0, width: 50, height: 100), CGRect(x: 50, y: 0, width: 50, height: 40)]
        #expect(LayoutMap.visibleParts(covers + [CGRect(x: 0, y: 0, width: 100, height: 100)])[2]
            == CGRect(x: 50, y: 40, width: 50, height: 60))
    }

    @Test func aWindowCoveredWholeKeepsItsFrame() {
        let rect = CGRect(x: 10, y: 10, width: 20, height: 20)
        #expect(LayoutMap.visibleParts([CGRect(x: 0, y: 0, width: 100, height: 100), rect])[1] == rect)
    }

    @Test func onlyWorkspacesWithTheSameAppsNeedAWindowToTellThemApart() {
        #expect(LayoutMap.tellingWindows([
            [("Checkout", "Safari"), ("zsh", "Terminal")],
            [("zsh", "Terminal"), ("Search", "Safari")],
            [("Checkout", "Safari")],
        ]) == [0, 1, nil])
        // The same page in both, then no difference at all, then a window without a title.
        #expect(LayoutMap.tellingWindows([[("Docs", "Safari"), ("api", "Terminal")], [("Docs", "Safari"), ("web", "Terminal")]]) == [1, 1])
        #expect(LayoutMap.tellingWindows([[("Docs", "Safari")], [("Docs", "Safari")]]) == [nil, nil])
        #expect(LayoutMap.tellingWindows([[("", "Notes")], [("Trip", "Notes")]]) == [nil, 0])
        // No title is its own, but each still differs from one of the others.
        #expect(LayoutMap.tellingWindows([[("A", "Zed"), ("B", "Zed")], [("A", "Zed"), ("C", "Zed")], [("B", "Zed"), ("C", "Zed")]])
            == [0, 0, 0])
    }

    let size = CGSize(width: 160, height: 100)

    @Test func halvesFillTheMapLessTheGap() {
        let rects = LayoutMap.rects([CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)],
                                    in: size, gap: 2)
        #expect(rects == [CGRect(x: 2, y: 2, width: 76, height: 96), CGRect(x: 82, y: 2, width: 76, height: 96)])
    }

    @Test func framesOutsideTheDisplayAreClampedToIt() {
        let rects = LayoutMap.rects([CGRect(x: -0.2, y: 0.5, width: 0.7, height: 0.8)], in: size, gap: 0)
        #expect(rects == [CGRect(x: 0, y: 50, width: 80, height: 50)])
    }

    @Test func aWindowEntirelyOffTheDisplayGetsNoRect() {
        #expect(LayoutMap.rects([CGRect(x: 1.2, y: 0, width: 0.3, height: 0.3)], in: size, gap: 2) == [nil])
    }

    @Test func tinyWindowsKeepAVisibleSize() {
        let rect = LayoutMap.rects([CGRect(x: 0.5, y: 0.5, width: 0.001, height: 0.001)], in: size, gap: 2)[0]
        #expect(rect.map { $0.width >= 4 && $0.height >= 4 } == true)
    }
}

/// Stashed windows aren't in the workspace switcher: the launcher shows them
/// (2026-11-10). The grid is the workspaces and the save card, and nothing comes after it.
@Suite struct NoStashCardsTests {
    func state() -> WorkspaceSwitcherState {
        var s = WorkspaceSwitcherState(showDelayMs: 100)
        s.order = [2, 1, 4]
        return s
    }

    @Test func deleteOnTheSaveCardAndAClickPastItDoNothing() {
        var s = state()
        _ = s.handle(.tab(backward: true), holdKeyDown: true)
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        #expect(s.isSaveCardSelected)
        #expect(s.handle(.delete, holdKeyDown: true) == (true, []))
        #expect(s.choose(index: 4).isEmpty)
    }
}

@Suite struct RenumberTests {
    @Test func theStoreSwapsAndKeepsWindowsAndRecency() {
        var store = WorkspaceStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("segue-renumber-\(UUID()).json"))
        let slot = Workspace.Slot(bundleID: "a", appPath: "/A.app", appName: "A", title: "", unitFrame: .zero, display: "")
        store.set(Workspace(number: 1, slots: [slot], savedAt: Date(timeIntervalSince1970: 100)))
        store.set(Workspace(number: 2, slots: [], savedAt: Date(timeIntervalSince1970: 200)))
        #expect(store.recentFirst == [2, 1])
        let swapped = store.renumber(1, to: 2)
        #expect(swapped)
        #expect(store.workspaces[2]?.slots == [slot] && store.workspaces[2]?.number == 2)
        #expect(store.workspaces[1]?.slots == [] && store.workspaces[1]?.number == 1)
        #expect(store.recentFirst == [1, 2], "recency follows the windows, not the number")
        let moved = store.renumber(2, to: 5)
        #expect(moved)
        #expect(store.numbers == [1, 5])
        let fromNothing = store.renumber(3, to: 4)
        let outOfRange = store.renumber(1, to: 10)
        #expect(!fromNothing, "nothing at 3")
        #expect(!outOfRange)
    }
}
