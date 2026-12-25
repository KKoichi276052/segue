import CoreGraphics
import Foundation
import Testing
@testable import SegueCore

@Suite struct ComposerGeometryTests {
    let half = CGRect(x: 0, y: 0, width: 0.5, height: 1)

    func near(_ a: CGRect, _ b: CGRect) -> Bool { ComposerGeometry.same(a, b) }

    @Test func aHalfPressedAgainBecomesTwoThirdsThenAThird() {
        let first = ComposerGeometry.frame(for: .right, current: nil)
        #expect(near(first, CGRect(x: 0.5, y: 0, width: 0.5, height: 1)))
        let second = ComposerGeometry.frame(for: .right, current: first)
        #expect(near(second, CGRect(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)), "⅔ on the right")
        let third = ComposerGeometry.frame(for: .right, current: second)
        #expect(near(third, CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)))
        #expect(near(ComposerGeometry.frame(for: .right, current: third), first), "and round again")
        #expect(near(ComposerGeometry.frame(for: .left, current: second), half), "another side starts at ½")
    }

    @Test func upAndDownAreTopAndBottomHalvesAndCycleToo() {
        let top = ComposerGeometry.frame(for: .top, current: nil)
        #expect(near(top, CGRect(x: 0, y: 0, width: 1, height: 0.5)))
        #expect(near(ComposerGeometry.frame(for: .bottom, current: nil), CGRect(x: 0, y: 0.5, width: 1, height: 0.5)))
        #expect(near(ComposerGeometry.frame(for: .top, current: top), CGRect(x: 0, y: 0, width: 1, height: 2.0 / 3)))
    }

    @Test func quartersAndFullDontCycle() {
        let q = ComposerGeometry.frame(for: .bottomRight, current: nil)
        #expect(near(q, CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)))
        #expect(near(ComposerGeometry.frame(for: .bottomRight, current: q), q))
        #expect(near(ComposerGeometry.frame(for: .full, current: half), CGRect(x: 0, y: 0, width: 1, height: 1)))
        #expect(ComposerPlacement(SnapAction.topLeft) == .topLeft)
    }

    @Test func theFirstGhostTakesTheLeftHalfAndTheNextTheEmptyPart() {
        #expect(near(ComposerGeometry.defaultFrame(existing: []), half))
        #expect(near(ComposerGeometry.defaultFrame(existing: [half]), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)))
        let rightTwoThirds = CGRect(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)
        #expect(near(ComposerGeometry.defaultFrame(existing: [rightTwoThirds]), CGRect(x: 0, y: 0, width: 1.0 / 3, height: 1)),
                "the third a ⅔ leaves")
        let custom = CGRect(x: 0, y: 0, width: 0.75, height: 1)
        #expect(near(ComposerGeometry.defaultFrame(existing: [custom]), CGRect(x: 0.75, y: 0, width: 0.25, height: 1)),
                "the strip beside any size")
    }

    @Test func aFullDisplayLeavesTheLeastCoveredPlace() {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        let frame = ComposerGeometry.defaultFrame(existing: [full])
        #expect(frame.width > 0 && frame.height > 0)
    }

    @Test func shiftArrowsResizeByATwelfthKeepingTheDisplayEdge() {
        let right = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        #expect(near(ComposerGeometry.resize(right, .right), CGRect(x: 5.0 / 12, y: 0, width: 7.0 / 12, height: 1)),
                "against the right edge, it grows leftward")
        #expect(near(ComposerGeometry.resize(half, .right), CGRect(x: 0, y: 0, width: 7.0 / 12, height: 1)))
        #expect(near(ComposerGeometry.resize(half, .left), CGRect(x: 0, y: 0, width: 5.0 / 12, height: 1)))
        #expect(near(ComposerGeometry.resize(half, .up), CGRect(x: 0, y: 0, width: 0.5, height: 11.0 / 12)))
        let tiny = CGRect(x: 0, y: 0, width: 1.0 / 12, height: 1)
        #expect(near(ComposerGeometry.resize(tiny, .left), tiny), "never narrower than a twelfth")
    }

    @Test func optionArrowsMoveByATwelfthAndStayOnTheDisplay() {
        #expect(near(ComposerGeometry.move(half, .right), CGRect(x: 1.0 / 12, y: 0, width: 0.5, height: 1)))
        #expect(near(ComposerGeometry.move(half, .left), half))
        let quarter = CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        #expect(near(ComposerGeometry.move(quarter, .up), CGRect(x: 0.5, y: 5.0 / 12, width: 0.5, height: 0.5)))
    }

    @Test func aDraggedEdgeSnapsToTheGridAndOtherGhosts() {
        let dragged = CGRect(x: 0, y: 0, width: 0.505, height: 1)
        #expect(near(ComposerGeometry.snap(dragged, moving: .right, others: []), half), "to the grid")
        let other = CGRect(x: 0.47, y: 0, width: 0.53, height: 1)
        let toOther = ComposerGeometry.snap(CGRect(x: 0, y: 0, width: 0.465, height: 1), moving: .right, others: [other])
        #expect(abs(toOther.maxX - 0.47) < 0.0001, "to another ghost's edge, nearer than the grid")
        let free = ComposerGeometry.snap(CGRect(x: 0, y: 0, width: 0.53, height: 1), moving: .right, others: [])
        #expect(abs(free.width - 0.53) < 0.0001, "between lines it stays where it's let go")
    }

    @Test func aMovedGhostKeepsItsSizeSnapsAndStaysOnTheDisplay() {
        let moved = ComposerGeometry.snap(CGRect(x: 0.507, y: 0.01, width: 0.4, height: 0.5), moving: .all, others: [])
        #expect(abs(moved.width - 0.4) < 0.0001 && abs(moved.height - 0.5) < 0.0001)
        #expect(abs(moved.minX - 0.5) < 0.0001 && abs(moved.minY) < 0.0001)
        let off = ComposerGeometry.snap(CGRect(x: 0.8, y: -0.2, width: 0.4, height: 0.5), moving: .all, others: [])
        #expect(abs(off.maxX - 1) < 0.0001 && abs(off.minY) < 0.0001)
    }

    @Test func aResizedGhostKeepsATwelfth() {
        let r = ComposerGeometry.snap(CGRect(x: 0.4, y: 0, width: -0.2, height: 1), moving: .right, others: [])
        #expect(r.width >= ComposerGeometry.grid - 0.0001)
    }

    @Test func sizesReadAsFractions() {
        #expect(ComposerGeometry.sizeLabel(CGRect(x: 0, y: 0, width: 2.0 / 3, height: 1)) == "⅔ × 1")
        #expect(ComposerGeometry.sizeLabel(CGRect(x: 0, y: 0, width: 5.0 / 12, height: 0.5)) == "5/12 × ½")
        #expect(ComposerGeometry.sizeLabel(CGRect(x: 0, y: 0, width: 0.53, height: 0.25)) == "53% × ¼")
    }
}

@Suite struct ComposerStateTests {
    func window(_ id: WindowID, _ app: String = "Zed", title: String = "segue") -> ComposerPick {
        ComposerPick(source: .window(id), bundleID: "dev.\(app.lowercased())", appPath: "/Applications/\(app).app",
                     appName: app, title: title)
    }

    func app(_ name: String) -> ComposerPick {
        ComposerPick(source: .app, bundleID: "com.\(name.lowercased())", appPath: "/Applications/\(name).app", appName: name, title: "")
    }

    func opened() -> ComposerState {
        var s = ComposerState()
        _ = s.open()
        return s
    }

    /// Zed's window added, on the left half and selected.
    func arranging() -> ComposerState {
        var s = opened()
        _ = s.add(window(7))
        return s
    }

    @Test func openingShowsAnEmptyDisplayWithTheSearchOpen() {
        var s = ComposerState()
        #expect(s.open() == [.show, .clearSearch, .suggest])
        #expect(s.step == .adding)
        #expect(s.ghosts.isEmpty)
    }

    @Test func searchResultsAreListedWithTheFirstSelected() {
        var s = opened()
        #expect(s.queryChanged("gh") == [.search("gh")])
        #expect(s.setResults([7, 8]) == [.redraw])
        #expect(s.selectedID == 7)
        #expect(s.handleSearch(.arrow(.down)) == [.redraw])
        #expect(s.selectedID == 8)
        _ = s.handleSearch(.arrow(.down))
        #expect(s.selectedID == 8, "stops at the last row")
        #expect(s.handleSearch(.enter) == [.pick(8)])
        #expect(s.queryChanged("") == [.suggest])
    }

    @Test func addingPlacesTheGhostInTheEmptyPartSelected() {
        var s = opened()
        #expect(s.add(window(7)) == [.clearSearch, .redraw])
        #expect(s.step == .arranging)
        #expect(s.selected == 0)
        #expect(ComposerGeometry.same(s.ghosts[0].frame, CGRect(x: 0, y: 0, width: 0.5, height: 1)))
        _ = s.handle(.add)
        _ = s.add(app("Ghostty"))
        #expect(s.selected == 1)
        #expect(ComposerGeometry.same(s.ghosts[1].frame, CGRect(x: 0.5, y: 0, width: 0.5, height: 1)))
    }

    @Test func aWindowAlreadyPlacedIsSelectedNotAddedTwice() {
        var s = arranging()
        _ = s.handle(.add)
        _ = s.add(app("Ghostty"))
        _ = s.handle(.add)
        _ = s.add(window(7))
        #expect(s.ghosts.count == 2)
        #expect(s.selected == 0)
    }

    @Test func anAppCanBeAddedAgainForAnotherWindow() {
        var s = opened()
        _ = s.add(app("Ghostty"))
        _ = s.handle(.add)
        _ = s.add(app("Ghostty"))
        #expect(s.ghosts.count == 2)
    }

    @Test func keysPlaceTheSelectedGhostAsTheSnapKeysWould() {
        var s = arranging()
        #expect(s.handle(.place(.right)) == [.redraw])
        _ = s.handle(.place(.right))
        #expect(ComposerGeometry.same(s.ghosts[0].frame, CGRect(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)),
                "→ twice: ⅔ on the right, the layout the templates couldn't make")
        _ = s.handle(.resize(.left))
        #expect(ComposerGeometry.same(s.ghosts[0].frame, CGRect(x: 5.0 / 12, y: 0, width: 7.0 / 12, height: 1)))
        _ = s.handle(.move(.left))
        #expect(ComposerGeometry.same(s.ghosts[0].frame, CGRect(x: 4.0 / 12, y: 0, width: 7.0 / 12, height: 1)))
    }

    @Test func theNextGhostGoesBesideACustomSize() {
        var s = arranging()
        _ = s.handle(.place(.right))
        _ = s.handle(.place(.right))
        _ = s.handle(.add)
        _ = s.add(app("Ghostty"))
        #expect(ComposerGeometry.same(s.ghosts[1].frame, CGRect(x: 0, y: 0, width: 1.0 / 3, height: 1)))
    }

    @Test func tabAndDigitsSelectAndTheSelectionComesToTheFront() {
        var s = arranging()
        _ = s.handle(.add)
        _ = s.add(app("Ghostty"))
        #expect(s.frontToBack.first?.pick == app("Ghostty"))
        #expect(s.handle(.next(backward: false)) == [.redraw])
        #expect(s.selected == 0, "wraps")
        #expect(s.frontToBack.first?.pick == window(7))
        _ = s.handle(.next(backward: true))
        #expect(s.selected == 1)
        _ = s.handle(.select(1))
        #expect(s.selected == 0)
        #expect(s.handle(.select(5)) == [])
    }

    @Test func deleteTakesTheSelectedGhostOff() {
        var s = arranging()
        _ = s.handle(.add)
        _ = s.add(app("Ghostty"))
        #expect(s.handle(.remove) == [.redraw])
        #expect(s.ghosts.map(\.pick) == [window(7)])
        #expect(s.selected == 0)
        _ = s.handle(.remove)
        #expect(s.ghosts.isEmpty)
        #expect(s.selected == nil)
        #expect(s.handle(.place(.left)) == [], "nothing to place")
    }

    @Test func draggingSnapsAndSelects() {
        var s = arranging()
        _ = s.handle(.add)
        _ = s.add(app("Ghostty"))
        #expect(s.drag(0, to: CGRect(x: 0, y: 0, width: 0.33, height: 1), moving: .right) == [.redraw])
        #expect(abs(s.ghosts[0].frame.width - 1.0 / 3) < 0.0001)
        #expect(s.selected == 0)
        _ = s.place(0, .right)
        #expect(ComposerGeometry.same(s.ghosts[0].frame, CGRect(x: 0.5, y: 0, width: 0.5, height: 1)), "let go at the right edge")
    }

    @Test func escInTheSearchClearsThenGoesBackToArranging() {
        var s = arranging()
        _ = s.handle(.add)
        _ = s.queryChanged("gh")
        #expect(s.handleSearch(.escape) == [.clearSearch, .suggest])
        #expect(s.handleSearch(.escape) == [.redraw])
        #expect(s.step == .arranging)
        #expect(s.ghosts.count == 1, "nothing lost")
    }

    @Test func escInAnEmptySearchWithNothingPlacedCloses() {
        var s = opened()
        #expect(s.handleSearch(.escape) == [.hide])
        #expect(!s.isActive)
    }

    @Test func escWithGhostsPlacedAsksFirst() {
        var s = arranging()
        #expect(s.handle(.escape) == [.redraw])
        #expect(s.askingDiscard)
        #expect(s.handle(.place(.right)) == [.redraw], "another key keeps them, and does its thing")
        #expect(!s.askingDiscard)
        _ = s.handle(.escape)
        #expect(s.handle(.escape) == [.hide])
        #expect(!s.isActive)
    }

    @Test func returnSavesFrontToBack() {
        var s = arranging()
        _ = s.handle(.add)
        _ = s.add(app("Ghostty"))
        let effects = s.handle(.save)
        guard case .save(let saved) = effects.last else { Issue.record("no save"); return }
        #expect(effects.first == .hide)
        #expect(saved.map(\.pick) == [app("Ghostty"), window(7)], "the last added is in front")
        #expect(!s.isActive)
    }

    @Test func commandReturnInTheSearchSaves() {
        var s = arranging()
        _ = s.handle(.add)
        #expect(s.handleSearch(.command(.enter)).first == .hide)
    }

    @Test func savingNothingSaysSoAndStaysOpen() {
        var s = opened()
        #expect(s.handleSearch(.command(.enter)) == [.nothingToSave])
        #expect(s.isActive)
    }

    @Test func reopeningStartsEmpty() {
        var s = arranging()
        _ = s.dismiss()
        _ = s.open()
        #expect(s.ghosts.isEmpty)
        #expect(s.step == .adding)
    }

    @Test func dismissHidesOnlyWhenOpen() {
        var s = opened()
        #expect(s.dismiss() == [.hide])
        #expect(s.dismiss() == [])
    }

    @Test func slotsKeepEachGhostsFrame() {
        let ghost = ComposerGhost(pick: app("Ghostty"), frame: CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        #expect(ComposerState.slots([ghost], display: "Studio Display", windows: [])
            == [Workspace.Slot(bundleID: "com.ghostty", appPath: "/Applications/Ghostty.app", appName: "Ghostty",
                               title: "", unitFrame: CGRect(x: 0.5, y: 0, width: 0.5, height: 1), display: "Studio Display")])
    }

    @Test func anAppThatIsntOpenComesBackFromItsSlot() {
        // A slot with no title takes the app's window, whatever it's called.
        let slot = app("Notes").slot(at: CGRect(x: 0, y: 0, width: 1, height: 1), display: "", windows: [])
        let windows = [WindowInfo(id: 5, pid: 1, appName: "Notes", bundleID: "com.notes", title: "Groceries", frame: .zero,
                                  isMinimized: false, isAppHidden: false, isOnScreen: true, hasAccessibilityElement: true)]
        #expect(SlotMatcher.match([slot], windows: windows) == [0: 5])
    }
}
