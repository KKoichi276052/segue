import CoreGraphics
import Testing
@testable import SegueCore

private func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

private func close(_ a: CGRect?, _ b: CGRect) -> Bool {
    guard let a else { return false }
    return AssistGeometry.same(a, b)
}

@Suite struct AssistGeometryTests {
    /// The spaces, in the order Tab goes through them.
    private func order(_ members: [CGRect]) -> [CGRect] { AssistGeometry.regions(around: members) }

    private func matches(_ regions: [CGRect], _ expected: [CGRect]) -> Bool {
        regions.count == expected.count && zip(regions, expected).allSatisfy { AssistGeometry.same($0, $1) }
    }

    @Test func aHalfOffersTheOtherHalfThenItsTopAndBottom() {
        #expect(matches(order([r(0, 0, 0.5, 1)]), [r(0.5, 0, 0.5, 1), r(0.5, 0, 0.5, 0.5), r(0.5, 0.5, 0.5, 0.5)]))
        #expect(matches(order([r(0.5, 0, 0.5, 1)]), [r(0, 0, 0.5, 1), r(0, 0, 0.5, 0.5), r(0, 0.5, 0.5, 0.5)]))
    }

    @Test func aQuarterOffersTheRestOfItsColumnFirst() {
        // The owner's order (2026-12-04): below it, then the other half, its top, its bottom.
        #expect(matches(order([r(0, 0, 0.5, 0.5)]), [r(0, 0.5, 0.5, 0.5), r(0.5, 0, 0.5, 1), r(0.5, 0, 0.5, 0.5), r(0.5, 0.5, 0.5, 0.5)]))
        #expect(matches(order([r(0.5, 0.5, 0.5, 0.5)]), [r(0.5, 0, 0.5, 0.5), r(0, 0, 0.5, 1), r(0, 0, 0.5, 0.5), r(0, 0.5, 0.5, 0.5)]))
    }

    @Test func aFullColumnGoesAcross() {
        // The left column filled: the right half comes next, whole first.
        #expect(matches(order([r(0, 0, 0.5, 0.5), r(0, 0.5, 0.5, 0.5)]), [r(0.5, 0, 0.5, 1), r(0.5, 0, 0.5, 0.5), r(0.5, 0.5, 0.5, 0.5)]))
    }

    @Test func aQuarterInTheOtherHalfLeavesTheRestOfThatColumn() {
        #expect(matches(order([r(0, 0, 0.5, 1), r(0.5, 0, 0.5, 0.5)]), [r(0.5, 0.5, 0.5, 0.5)]))
    }

    @Test func aThirdOffersTheTwoThirdsThenEachThird() {
        #expect(matches(order([r(0, 0, 1.0 / 3, 1)]), [r(1.0 / 3, 0, 2.0 / 3, 1), r(1.0 / 3, 0, 1.0 / 3, 1), r(2.0 / 3, 0, 1.0 / 3, 1)]))
        // On the right, the middle ⅓ is still the one beside it.
        #expect(matches(order([r(2.0 / 3, 0, 1.0 / 3, 1)]), [r(0, 0, 2.0 / 3, 1), r(1.0 / 3, 0, 1.0 / 3, 1), r(0, 0, 1.0 / 3, 1)]))
    }

    @Test func twoThirdsOfferTheLastThirdThenItsTopAndBottom() {
        #expect(matches(order([r(0, 0, 2.0 / 3, 1)]), [r(2.0 / 3, 0, 1.0 / 3, 1), r(2.0 / 3, 0, 1.0 / 3, 0.5), r(2.0 / 3, 0.5, 1.0 / 3, 0.5)]))
        #expect(matches(order([r(0, 0, 1.0 / 3, 1), r(1.0 / 3, 0, 1.0 / 3, 1)]),
                        [r(2.0 / 3, 0, 1.0 / 3, 1), r(2.0 / 3, 0, 1.0 / 3, 0.5), r(2.0 / 3, 0.5, 1.0 / 3, 0.5)]))
    }

    @Test func aWindowWiderThanAskedLeavesWhatsReallyLeft() {
        // Safari kept a ⅓ at 0.4 of the display: the room beside it is 0.6, not ⅔, and no ⅓s.
        #expect(matches(order([r(0, 0, 0.4, 1)]), [r(0.4, 0, 0.6, 1)]))
    }

    @Test func threeQuartersLeaveTheFourth() {
        #expect(matches(order([r(0, 0, 0.5, 0.5), r(0.5, 0, 0.5, 0.5), r(0, 0.5, 0.5, 0.5)]), [r(0.5, 0.5, 0.5, 0.5)]))
    }

    @Test func spaceTheColumnsLeaveOutIsStillOffered() {
        // The two top quarters: the rest of the last one's column, then the whole bottom half.
        #expect(matches(order([r(0, 0, 0.5, 0.5), r(0.5, 0, 0.5, 0.5)]), [r(0.5, 0.5, 0.5, 0.5), r(0, 0.5, 1, 0.5)]))
    }

    @Test func twoThirdsAtTheSidesLeaveTheMiddle() {
        #expect(close(order([r(0, 0, 1.0 / 3, 1), r(2.0 / 3, 0, 1.0 / 3, 1)]).first, r(1.0 / 3, 0, 1.0 / 3, 1)))
    }

    @Test func aWindowInTheMiddleOfAnEdgeFinishesItsColumnFirst() {
        let regions = order([r(0, 0.25, 0.5, 0.5)])
        #expect(close(regions.first, r(0, 0, 0.5, 0.25)))
        #expect(regions.contains { AssistGeometry.same($0, r(0.5, 0, 0.5, 1)) })
    }

    @Test func aFullDisplayHasNoRoom() {
        #expect(order([r(0, 0, 1, 1)]).isEmpty)
        #expect(order([r(0, 0, 0.5, 1), r(0.5, 0, 0.5, 1)]).isEmpty)
    }

    @Test func slimLeftoversArentOffered() {
        // A window a little narrower than the display leaves a sliver, not a space.
        #expect(order([r(0.1, 0, 0.9, 1)]).isEmpty)
    }

    @Test func aFewPointsOfOverlapDontCloseTheRoom() {
        // The left half landed a few points wide; the right half is still offered.
        let regions = order([r(0, 0, 0.505, 1)])
        #expect(regions.first.map { $0.width > 0.49 && $0.height == 1 } == true)
    }

    @Test func unitFramesRoundTrip() {
        let area = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let window = CGRect(x: 480, y: 25, width: 960, height: 875)
        let unit = AssistGeometry.unitFrame(window, in: area)
        #expect(close(unit, r(1.0 / 3, 0, 2.0 / 3, 1)))
        #expect(AssistGeometry.frame(unit, in: area) == window)
    }

    @Test func shareOfAWindowInASpace() {
        #expect(AssistGeometry.share(of: r(0, 0, 0.5, 1), in: r(0, 0, 0.5, 1)) == 1)
        #expect(AssistGeometry.share(of: r(0.25, 0, 0.5, 1), in: r(0, 0, 0.5, 1)) == 0.5)
        #expect(AssistGeometry.share(of: r(0.6, 0, 0.4, 1), in: r(0, 0, 0.5, 1)) == 0)
    }
}

@Suite struct AssistStateTests {
    let zed = ComposerPick(source: .window(10), bundleID: "dev.zed.Zed", appPath: "/Applications/Zed.app", appName: "Zed", title: "segue")
    let ghostty = ComposerPick(source: .window(20), bundleID: "com.mitchellh.ghostty", appPath: "/Applications/Ghostty.app",
                               appName: "Ghostty", title: "~")
    let notes = ComposerPick(source: .app, bundleID: "com.apple.Notes", appPath: "/System/Applications/Notes.app", appName: "Notes",
                             title: "")

    func opened(at frame: CGRect = r(0.5, 0, 0.5, 1)) -> AssistState {
        var state = AssistState()
        _ = state.open(from: zed, window: 10, frame: frame)
        return state
    }

    @Test func opensBesideTheWindowWithTheSpaceSelected() {
        var state = AssistState()
        let effects = state.open(from: zed, window: 10, frame: r(1.0 / 3, 0, 2.0 / 3, 1))
        #expect(effects == [.show, .clearSearch, .suggest])
        #expect(state.isActive)
        #expect(close(state.region, r(0, 0, 1.0 / 3, 1)))
        #expect(state.lastWindow == 10)
    }

    @Test func aFullWindowHasNoRoom() {
        var state = AssistState()
        #expect(state.open(from: zed, window: 10, frame: r(0, 0, 1, 1)) == [.noRoom])
        #expect(!state.isActive)
    }

    @Test func theRunsWindowsArentSuggested() {
        var state = opened()
        _ = state.setResults([10, 20, 30])
        #expect(state.items == [20, 30])
        #expect(state.selectedID == 20)
    }

    @Test func returnPicksTheSelectedRowForTheSpace() {
        var state = opened()
        _ = state.setResults([20, 30])
        _ = state.handleSearch(.arrow(.down))
        #expect(state.handleSearch(.enter) == [.pick(30)])
    }

    @Test func placingAWindowMovesItAndLooksForMoreRoom() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        _ = state.setResults([20])
        let effects = state.place(ghostty, window: 20, previous: CGRect(x: 100, y: 100, width: 600, height: 400))
        #expect(effects == [.move(20, to: r(0, 0.5, 0.5, 0.5)), .clearSearch, .suggest])
        // The left column filled: the right half comes next, then its top and bottom.
        #expect(close(state.region, r(0.5, 0, 0.5, 1)))
        #expect(state.regions.count == 3)
        #expect(state.lastWindow == 20)
    }

    @Test func landingWiderMovesTheSpaceBeside() {
        var state = opened(at: r(0, 0, 1.0 / 3, 1))
        #expect(state.landed(10, at: r(0, 0, 0.4, 1)) == [.suggest])
        #expect(close(state.region, r(0.4, 0, 0.6, 1)))
        // The same frame again changes nothing.
        #expect(state.landed(10, at: r(0, 0, 0.4, 1)).isEmpty)
    }

    @Test func snappingAgainChangesTheSpace() {
        // ⌃⌥ → again while it's open: ½ becomes ⅔ and the space beside shrinks to ⅓.
        var state = opened(at: r(0.5, 0, 0.5, 1))
        _ = state.landed(10, at: r(1.0 / 3, 0, 2.0 / 3, 1))
        #expect(close(state.region, r(0, 0, 1.0 / 3, 1)))
    }

    @Test func tabChoosesAnotherSpace() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        let first = state.region
        #expect(state.handleSearch(.tab(backward: false)) == [.suggest])
        #expect(state.region != first)
        _ = state.handleSearch(.tab(backward: true))
        #expect(state.region == first)
    }

    @Test func anAppOpensAWindowThatGoesToItsSpace() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        let effects = state.place(notes, window: nil, previous: nil)
        guard case .open(let pick, let token) = effects.first else { return #expect(Bool(false)) }
        #expect(pick == notes)
        #expect(state.members.last?.isOpening == true)
        #expect(state.opened(token: token, window: 40) == [.move(40, to: r(0, 0.5, 0.5, 0.5)), .redraw])
        #expect(state.lastWindow == 40)
    }

    @Test func aWindowThatComesAfterTheRunEndedIsntMoved() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        guard case .open(_, let token) = state.place(notes, window: nil, previous: nil).first else { return #expect(Bool(false)) }
        #expect(state.dismiss() == [.stopOpening(token: token), .hide])
        #expect(state.opened(token: token, window: 40).isEmpty)
    }

    @Test func anAppThatDoesntOpenAWindowFreesItsSpace() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        guard case .open(_, let token) = state.place(notes, window: nil, previous: nil).first else { return #expect(Bool(false)) }
        #expect(!state.regions.contains { AssistGeometry.same($0, r(0, 0.5, 0.5, 0.5)) })
        _ = state.openFailed(token: token)
        #expect(state.members.count == 1)
        #expect(state.regions.contains { AssistGeometry.same($0, r(0, 0.5, 0.5, 0.5)) })
    }

    @Test func undoPutsAWindowBack() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        let before = CGRect(x: 100, y: 100, width: 600, height: 400)
        _ = state.place(ghostty, window: 20, previous: before)
        #expect(state.handleSearch(.command(.z)) == [.putBack(20, to: before), .suggest])
        #expect(state.members.count == 1)
        #expect(state.regions.contains { AssistGeometry.same($0, r(0, 0.5, 0.5, 0.5)) })
    }

    @Test func undoStopsAWindowStillOpening() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        guard case .open(_, let token) = state.place(notes, window: nil, previous: nil).first else { return #expect(Bool(false)) }
        #expect(state.handleSearch(.command(.z)) == [.stopOpening(token: token), .suggest])
        #expect(state.opened(token: token, window: 40).isEmpty)
    }

    @Test func undoLeavesTheFirstWindowAlone() {
        var state = opened()
        #expect(state.handleSearch(.command(.z)) == [.nothingToUndo])
        #expect(state.isActive)
    }

    @Test func savingSavesEveryWindowLastPlacedFirst() {
        // ⌘ return with no row (nothing found) saves what's placed.
        var state = opened(at: r(0, 0, 0.5, 0.5))
        _ = state.place(ghostty, window: 20, previous: nil)
        let effects = state.handleSearch(.command(.enter))
        guard case .save(let members) = effects.last else { return #expect(Bool(false)) }
        #expect(effects.first == .hide)
        #expect(members.map(\.window) == [20, 10])
        #expect(!state.isActive)
    }

    @Test func oneWindowCanBeSaved() {
        var state = opened(at: r(1.0 / 3, 0, 2.0 / 3, 1))
        guard case .save(let members) = state.handleSearch(.command(.enter)).last else { return #expect(Bool(false)) }
        #expect(members.count == 1)
    }

    @Test func savingWaitsForWindowsStillOpening() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        _ = state.place(notes, window: nil, previous: nil)
        #expect(state.handleSearch(.command(.enter)) == [.stillOpening(["Notes"])])
        #expect(state.isActive)
    }

    @Test func escClearsTheSearchThenEnds() {
        var state = opened()
        _ = state.queryChanged("gho")
        #expect(state.handleSearch(.escape) == [.clearSearch, .suggest])
        #expect(state.isActive)
        #expect(state.handleSearch(.escape) == [.hide])
        #expect(!state.isActive)
    }

    @Test func fillingTheLastSpaceEndsTheRun() {
        var state = opened()
        _ = state.setResults([20, 30])
        #expect(state.place(ghostty, window: 20, previous: nil) == [.move(20, to: r(0, 0, 0.5, 1)), .conclude])
        #expect(!state.isActive)
        #expect(state.isFinishing)
        // Keys and clicks are the user's again: nothing reaches the run.
        #expect(state.handleSearch(.enter).isEmpty)
        #expect(state.queryChanged("g").isEmpty)
        #expect(state.dismiss().isEmpty)
        // Once it lands, the overlay goes for good and the window gets the keyboard; nothing is saved.
        #expect(state.moved(20, landedAt: r(0, 0, 0.5, 1)) == [.hide, .focus(20)])
        #expect(!state.isFinishing)
    }

    @Test func commandReturnPlacesTheRowAndSaves() {
        var state = opened()
        _ = state.setResults([20, 30])
        _ = state.handleSearch(.arrow(.down))
        #expect(state.handleSearch(.command(.enter)) == [.pick(30)])
        #expect(state.place(ghostty, window: 30, previous: nil) == [.move(30, to: r(0, 0, 0.5, 1)), .conclude])
        let effects = state.moved(30, landedAt: r(0, 0, 0.5, 1))
        guard case .save(let members) = effects.last else { return #expect(Bool(false)) }
        #expect(Array(effects.prefix(2)) == [.hide, .focus(30)])
        #expect(members.map(\.window) == [30, 10])
    }

    @Test func commandReturnEndsTheRunWithRoomLeft() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        _ = state.setResults([20])
        _ = state.handleSearch(.command(.enter))
        #expect(state.place(ghostty, window: 20, previous: nil).last == .conclude)
        guard case .save(let members) = state.moved(20, landedAt: r(0, 0.5, 0.5, 0.5)).last else { return #expect(Bool(false)) }
        #expect(members.count == 2)
    }

    @Test func returnAfterACommandReturnThatPlacedNothingDoesntSave() {
        // ⌘ return chose a row that turned out not to be placeable; the next return only places.
        var state = opened(at: r(0, 0, 0.5, 0.5))
        _ = state.setResults([20])
        _ = state.handleSearch(.command(.enter))
        _ = state.handleSearch(.enter)
        #expect(state.place(ghostty, window: 20, previous: nil) == [.move(20, to: r(0, 0.5, 0.5, 0.5)), .clearSearch, .suggest])
        #expect(state.isActive)
    }

    @Test func theRunFinishesOnlyWhenEveryMoveHasLanded() {
        // A window placed a moment before the last one is still moving: saving waits for both.
        var state = opened(at: r(0, 0, 0.5, 0.5))
        _ = state.place(ghostty, window: 20, previous: nil)
        _ = state.setResults([30])
        _ = state.handleSearch(.command(.enter))
        _ = state.place(notes, window: 30, previous: nil)
        #expect(state.moved(30, landedAt: r(0.5, 0.5, 0.5, 0.5)).isEmpty)
        guard case .save(let members) = state.moved(20, landedAt: r(0, 0.5, 0.5, 0.5)).last else { return #expect(Bool(false)) }
        #expect(members.map(\.window) == [30, 20, 10])
    }

    @Test func aWindowThatCouldntMoveStillEndsTheRun() {
        var state = opened()
        _ = state.place(ghostty, window: 20, previous: nil)
        #expect(state.moved(20, landedAt: nil) == [.hide, .focus(20)])
    }

    @Test func theLastSpaceWaitsForAnAppOpeningAWindow() {
        var state = opened()
        let effects = state.place(notes, window: nil, previous: nil)
        guard case .open(_, let token) = effects.first else { return #expect(Bool(false)) }
        #expect(effects.last == .conclude)
        #expect(state.isFinishing)
        #expect(state.opened(token: token, window: 40) == [.move(40, to: r(0, 0, 0.5, 1))])
        #expect(state.moved(40, landedAt: r(0, 0, 0.5, 1)) == [.hide, .focus(40)])
    }

    @Test func anAppThatDoesntOpenTheLastWindowEndsTheRunUnsaved() {
        var state = opened()
        _ = state.setResults([20])
        _ = state.handleSearch(.command(.enter))
        guard case .open(_, let token) = state.place(notes, window: nil, previous: nil).first else { return #expect(Bool(false)) }
        #expect(state.openFailed(token: token) == [.hide])
        #expect(!state.isFinishing)
    }

    @Test func aSnapThatFillsTheDisplayEndsTheRun() {
        // ⌃⌥ ↩ on the window the run started from leaves no room.
        var state = opened()
        #expect(state.landed(10, at: r(0, 0, 1, 1)) == [.conclude, .hide, .focus(10)])
        #expect(!state.isActive)
    }

    @Test func aWindowThatCouldntMoveWhileActiveFreesItsSpace() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        _ = state.place(ghostty, window: 20, previous: nil)
        #expect(state.members.count == 2)
        #expect(state.moved(20, landedAt: nil) == [.suggest])
        #expect(state.members.count == 1)
        #expect(state.regions.contains { AssistGeometry.same($0, r(0, 0.5, 0.5, 0.5)) })
    }

    @Test func openFailedWhileFinishingStopsOtherOpeningApps() {
        var state = opened(at: r(0, 0, 0.5, 0.5))
        guard case .open(_, let t1) = state.place(notes, window: nil, previous: nil).first else { return #expect(Bool(false)) }
        _ = state.setResults([99])
        _ = state.handleSearch(.command(.enter))
        guard case .open(_, let t2) = state.place(notes, window: nil, previous: nil).first else { return #expect(Bool(false)) }
        #expect(state.isFinishing)
        #expect(state.openFailed(token: t1) == [.stopOpening(token: t2), .hide])
        #expect(!state.isFinishing)
    }
}
