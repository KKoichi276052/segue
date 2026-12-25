import CoreGraphics
import Testing
@testable import SegueCore

private let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
private let external = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
private let old = CGRect(x: 100, y: 120, width: 600, height: 400)
private let place = CGRect(x: 0, y: 38, width: 756, height: 944)

private func moved(_ id: WindowID, pid: Int32 = 100, from frame: CGRect = old, minimized: Bool = false,
                   to target: CGRect = place, landed: CGRect? = place) -> SwitchUndo.Window {
    .init(window: LiveWindow(id: id, pid: pid), name: "Window \(id)", frame: frame, wasMinimized: minimized, target: target, landed: landed)
}

private func started(focused: LiveWindow? = nil) -> LastSwitch {
    var last = LastSwitch()
    last.start(focused: focused, displays: [display, external])
    return last
}

/// Which windows Z puts back.
@Suite struct SwitchUndoTests {
    @Test func aWindowWhereTheSwitchLeftItGoesBack() {
        #expect(moved(1).fate(.at(place, isMinimized: false)) == .goesBack)
        #expect(moved(1).fate(.at(place.offsetBy(dx: 1, dy: -1), isMinimized: false)) == .goesBack, "rounding isn't a move")
    }

    @Test func aWindowMovedResizedOrMinimizedSinceStays() {
        #expect(moved(1).fate(.at(place.offsetBy(dx: 30, dy: 0), isMinimized: false)) == .stays)
        #expect(moved(1).fate(.at(CGRect(x: 0, y: 38, width: 500, height: 944), isMinimized: false)) == .stays)
        #expect(moved(1).fate(.at(place, isMinimized: true)) == .stays)
    }

    /// Its app kept it bigger than asked, or reported its old frame for a moment after the move.
    @Test func aWindowThatLandedElsewhereThanAskedIsntTakenForMoved() {
        let bigger = CGRect(x: 0, y: 38, width: 900, height: 944)
        #expect(moved(1, landed: bigger).fate(.at(bigger, isMinimized: false)) == .goesBack)
        #expect(moved(1, landed: old.offsetBy(dx: 9, dy: 9)).fate(.at(place, isMinimized: false)) == .goesBack)
        #expect(moved(1, landed: nil).fate(.at(place, isMinimized: false)) == .goesBack)
    }

    @Test func closedFullScreenAndUnreachableWindowsAreLeftAlone() {
        #expect(moved(1).fate(.closed) == .cant(.missing))
        #expect(moved(1).fate(.fullScreen) == .cant(.fullScreen))
        #expect(moved(1).fate(.elsewhere) == .cant(.elsewhere))
        #expect(moved(1).fate(.unreadable) == .cant(.inaccessible))
    }

    @Test func onlyWindowsTheSwitchChangedArePutBack() {
        var last = started()
        last.undo?.record(moved(1))
        last.undo?.record(moved(2, from: place))
        last.undo?.record(moved(3, from: place, minimized: true))
        last.undo?.record(moved(4, from: old.offsetBy(dx: external.minX, dy: 0)))
        #expect(last.undo?.changed.map(\.window.id) == [1, 3, 4])
    }

    @Test func aSwitchThatOnlyHidAnAppCanBeUndone() {
        var last = started()
        #expect(!last.canUndo)
        last.undo?.recordHidden([20])
        #expect(last.canUndo)
        #expect(last.take()?.hidden == [20])
    }

    /// A question answered later refits the windows already placed.
    @Test func aWindowPlacedTwiceKeepsWhereItWasBeforeTheSwitch() {
        var last = started()
        let narrower = CGRect(x: 0, y: 38, width: 600, height: 944)
        last.undo?.record(moved(1, minimized: true))
        last.undo?.record(moved(1, from: place, to: narrower, landed: narrower))
        #expect(last.undo?.changed == [moved(1, minimized: true, to: narrower, landed: narrower)])
    }

    @Test func anAppIsHiddenAgainUnlessOneOfItsWindowsStays() {
        var last = started()
        last.undo?.recordUnhidden(100)
        last.undo?.recordUnhidden(200)
        #expect(last.undo?.appsToHide(staying: []) == [100, 200])
        #expect(last.undo?.appsToHide(staying: [LiveWindow(id: 1, pid: 200)]) == [100])
    }

    @Test func theNoteNamesOnlyWindowsThatCouldntGoBack() {
        #expect(SwitchUndo.text([]) == nil)
        let text = SwitchUndo.text([("Notes", .missing), ("Movie", .fullScreen), ("Mail", .failed), ("Draft", .inaccessible)])
        for name in ["Notes", "Movie", "Mail", "Draft"] { #expect(text?.contains(name) == true) }
    }
}

/// How long a switch can be undone.
@Suite struct LastSwitchTests {
    @Test func onlyASwitchThatChangedSomethingCanBeUndone() {
        #expect(!LastSwitch().canUndo)
        var last = started()
        #expect(!last.canUndo)
        last.undo?.record(moved(1, from: place))
        #expect(!last.canUndo, "it was already in its place")
        last.undo?.record(moved(2))
        #expect(last.canUndo)
    }

    @Test func unhidingAnAppOrChangingTheFocusedWindowCanBeUndone() {
        var last = started()
        last.undo?.recordUnhidden(100)
        #expect(last.canUndo)
        last = started(focused: LiveWindow(id: 1, pid: 100))
        last.undo?.front = 1
        #expect(!last.canUndo)
        last.undo?.front = 2
        #expect(last.canUndo)
    }

    @Test func theNextSwitchReplacesIt() {
        var last = started()
        last.undo?.record(moved(1))
        last.start(focused: nil, displays: [display, external])
        #expect(!last.canUndo)
        last.undo?.record(moved(2))
        #expect(last.undo?.changed.map(\.window.id) == [2])
    }

    @Test func itsUndoneOnce() {
        var last = started()
        last.undo?.record(moved(1))
        #expect(last.take()?.changed.count == 1)
        #expect(!last.canUndo)
        #expect(last.take() == nil)
    }

    @Test func aDisplayChangeEndsItForGood() {
        var last = started()
        last.undo?.record(moved(1))
        last.displaysChanged(to: [display, external])
        #expect(last.canUndo, "only the Dock changed")
        last.displaysChanged(to: [display])
        #expect(!last.canUndo)
        last.undo?.record(moved(2))
        last.displaysChanged(to: [display, external])
        #expect(!last.canUndo, "plugging it back in doesn't bring it back")
    }
}
