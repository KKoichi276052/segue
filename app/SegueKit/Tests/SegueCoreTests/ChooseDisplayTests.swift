import CoreGraphics
import Testing
@testable import SegueCore

/// Choosing the display with the keyboard: D in the workspace switcher
/// moves it to the next display, wrapping round (owner 2026-11-17; ⇧ D for the previous one
/// dropped 2026-12-11). The window
/// switcher and the launcher stay on the display you're on; ⌃⌥ D moves windows.
@Suite struct ChooseDisplayTests {
    // MARK: D does nothing in the window switcher or the launcher

    @Test func dDoesNothingInTheWindowSwitcher() {
        var s = SwitcherState(showDelayMs: 0)
        _ = s.updateWindows([1, 2, 3], focusedID: 1)
        _ = s.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
        #expect(s.handle(.character("d"), holdKeyDown: true, from: .eventTap).effects.isEmpty)
        #expect(s.holdKeyReleased() == [.hide, .focus(2)])
    }

    @Test func plainDTypesInTheLauncher() {
        var s = SwitcherState(showDelayMs: 0)
        _ = s.updateWindows([1, 2, 3], focusedID: 1)
        _ = s.toggleTap()
        _ = s.setSuggestions([2, 3])
        let result = s.handle(.character("d"), holdKeyDown: false, from: .panel)
        #expect(!result.swallow && result.effects.isEmpty)
    }

    // MARK: Workspace switcher (⌥ Tab hold)

    func workspaces(delay: Int = 0) -> WorkspaceSwitcherState {
        var s = WorkspaceSwitcherState(showDelayMs: delay)
        s.order = [2, 1]
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        return s
    }

    @Test func dMovesTheWorkspaceSwitcherAndReleaseBringsBackTheSelection() {
        var s = workspaces()
        #expect(s.handle(.character("d"), holdKeyDown: true).effects == [.nextDisplay])
        #expect(s.handle(.character("D"), holdKeyDown: true).effects == [.nextDisplay], "⇧ D (or caps lock) goes the same way")
        #expect(s.selected == 1)
        #expect(s.holdKeyReleased() == [.hide, .restoreWorkspace(1)])
    }

    @Test func dShowsTheWorkspaceSwitcherBeforeTheDelay() {
        var s = workspaces(delay: 100)
        #expect(s.handle(.character("d"), holdKeyDown: true).effects == [.cancelScheduledShow, .show, .nextDisplay])
        // Shown, so the save card can now save on release.
        _ = s.handle(.arrow(.right), holdKeyDown: true)
        #expect(s.isSaveCardSelected)
        #expect(s.holdKeyReleased() == [.hide, .saveNewWorkspace])
    }

    @Test func dTakesADeleteQuestionBack() {
        var s = workspaces()
        _ = s.handle(.delete, holdKeyDown: true)
        #expect(s.askingDelete == 1)
        #expect(s.handle(.character("d"), holdKeyDown: true).effects == [.selectionChanged, .nextDisplay])
        #expect(s.askingDelete == nil)
    }

    // MARK: Display order

    /// The laptop, an external display to its right, and one above the laptop, in
    /// Accessibility coordinates.
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let right = CGRect(x: 1512, y: -400, width: 2560, height: 1440)
    let above = CGRect(x: 0, y: -1080, width: 1920, height: 1080)

    @Test func nextGoesLeftToRightAndWraps() {
        let displays = [right, laptop, above]
        // Left to right: the laptop and the one above share an edge, so top first: above, laptop, right.
        #expect(DisplayOrder.next(from: 1, among: displays, backward: false) == 0)
        #expect(DisplayOrder.next(from: 0, among: displays, backward: false) == 2)
        #expect(DisplayOrder.next(from: 2, among: displays, backward: false) == 1)
        #expect(DisplayOrder.next(from: 1, among: displays, backward: true) == 2)
    }

    @Test func oneDisplayHasNoNext() {
        #expect(DisplayOrder.next(from: 0, among: [laptop], backward: false) == nil)
        #expect(DisplayOrder.next(from: 0, among: [], backward: false) == nil)
    }

    @Test func anUnknownCurrentDisplayStartsAtTheFirst() {
        #expect(DisplayOrder.next(from: nil, among: [right, laptop], backward: false) == 1)
    }

    // MARK: Moving a window to another display

    @Test func aWindowKeepsItsPlaceAndSizeAsFractionsOfTheVisibleArea() {
        let from = CGRect(x: 0, y: 32, width: 1512, height: 950)
        let to = CGRect(x: 1512, y: -375, width: 2560, height: 1415)
        // The left half of the laptop goes to the left half of the external display.
        let window = CGRect(x: 0, y: 32, width: 756, height: 950)
        #expect(DisplayMove.frame(window, from: from, to: to) == CGRect(x: 1512, y: -375, width: 1280, height: 1415))
    }

    @Test func aWindowPartlyOffItsDisplayLandsInsideTheOther() {
        let from = CGRect(x: 0, y: 32, width: 1000, height: 1000)
        let to = CGRect(x: 1000, y: 0, width: 500, height: 500)
        // Hanging off the right and bottom edges by a quarter of itself.
        let window = CGRect(x: 600, y: 632, width: 600, height: 600)
        let moved = DisplayMove.frame(window, from: from, to: to)
        #expect(moved.size == CGSize(width: 300, height: 300))
        #expect(to.contains(moved))
    }

    // MARK: Move-to-display keys (⌃⌥ D / ⌃⌥ ⇧ D)

    /// The laptop and an external display to its right: whole frames and visible areas.
    var pair: [(frame: CGRect, visible: CGRect)] {
        [(laptop, CGRect(x: 0, y: 32, width: 1512, height: 950)),
         (right, CGRect(x: 1512, y: -375, width: 2560, height: 1415))]
    }

    @Test func theKeySendsALeftHalfToTheLeftHalfOfTheNextDisplayAndBack() {
        let half = CGRect(x: 0, y: 32, width: 756, height: 950)
        let there = DisplayMove.next(half, among: pair, backward: false)
        #expect(there?.index == 1)
        #expect(there?.frame == CGRect(x: 1512, y: -375, width: 1280, height: 1415))
        let back = there.flatMap { DisplayMove.next($0.frame, among: pair, backward: false) }
        #expect(back?.index == 0)
        #expect(back?.frame == half)
    }

    @Test func previousGoesTheOtherWay() {
        let displays = pair + [(above, above)]
        let window = CGRect(x: 100, y: 100, width: 400, height: 300)
        // Above, laptop, right: from the laptop, previous is above and next is right.
        #expect(DisplayMove.next(window, among: displays, backward: true)?.index == 2)
        #expect(DisplayMove.next(window, among: displays, backward: false)?.index == 1)
    }

    @Test func aWindowAcrossTwoDisplaysIsOnTheOneWithItsCenter() {
        let window = CGRect(x: 1300, y: 100, width: 800, height: 400)
        #expect(DisplayMove.next(window, among: pair, backward: false)?.index == 0)
    }

    @Test func aWindowWithItsCenterOffEveryDisplayIsOnTheOneItOverlapsMost() {
        let window = CGRect(x: -500, y: 100, width: 800, height: 400)
        #expect(DisplayMove.display(of: window, among: pair.map(\.frame)) == 0)
        #expect(DisplayMove.next(window, among: pair, backward: false)?.index == 1)
    }

    @Test func aWindowOnNoDisplayGoesToTheFirstAndFitsInside() {
        let parked = CGRect(x: 10_000, y: 10_000, width: 600, height: 400)
        let moved = DisplayMove.next(parked, among: pair, backward: false)
        #expect(moved?.index == 0)
        #expect(moved.map { pair[0].visible.contains($0.frame) } == true)
    }

    @Test func oneDisplayHasNowhereToSendAWindow() {
        #expect(DisplayMove.next(CGRect(x: 0, y: 32, width: 756, height: 950), among: [pair[0]], backward: false) == nil)
    }

    @Test func aWindowAnAppKeptBiggerIsMovedBackInside() {
        let area = CGRect(x: 0, y: 32, width: 1512, height: 950)
        #expect(DisplayMove.keptInside(CGRect(x: 756, y: 32, width: 756, height: 950), in: area) == nil)
        // A minimum width pushed a right half past the right edge: flush with it.
        #expect(DisplayMove.keptInside(CGRect(x: 756, y: 32, width: 900, height: 950), in: area) == CGPoint(x: 612, y: 32))
        // Taller than asked, past the bottom.
        #expect(DisplayMove.keptInside(CGRect(x: 0, y: 500, width: 600, height: 600), in: area) == CGPoint(x: 0, y: 382))
        // Bigger than the whole area: its top left corner stays on the display.
        #expect(DisplayMove.keptInside(CGRect(x: 300, y: 100, width: 2000, height: 1200), in: area) == CGPoint(x: 0, y: 32))
        // Within a point of the edge counts as inside.
        #expect(DisplayMove.keptInside(CGRect(x: 757, y: 32, width: 756, height: 950), in: area) == nil)
    }
}
