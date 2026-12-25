import CoreGraphics
import Testing
@testable import SegueCore

/// Bugs fixed in the two switchers and the launcher, each as a property of any input.
@Suite struct SwitcherRegressionProperties {
    private func press(_ s: inout SwitcherState, _ input: KeyInput) -> [SwitcherEffect] {
        s.handle(input, holdKeyDown: true, from: .eventTap).effects
    }

    /// A ⌘ Tab hold on screen over windows 1...count, with the card at `index` selected.
    private func hold(count: Int, columns: Int = 1, at index: Int) -> SwitcherState {
        var s = SwitcherState(showDelayMs: 0)
        s.columns = columns
        _ = s.updateWindows((1...count).map(WindowID.init), focusedID: 1)
        _ = press(&s, .tab(backward: false))
        for _ in 0..<count where s.selectedIndex != index { _ = press(&s, .tab(backward: false)) }
        #expect(s.selectedIndex == index, "⇥ reaches every card")
        return s
    }

    /// An ⌥ Tab hold on screen over `order`, with the card at `index` (the save card is last) selected.
    private func workspaceHold(_ order: [Int], columns: Int = 1, at index: Int) -> WorkspaceSwitcherState {
        var s = WorkspaceSwitcherState(showDelayMs: 0)
        s.columns = columns
        s.order = order
        _ = s.handle(.tab(backward: false), holdKeyDown: true)
        for _ in 0...order.count where s.selectedIndex != index { _ = s.handle(.tab(backward: false), holdKeyDown: true) }
        #expect(s.selectedIndex == index, "⇥ reaches every card")
        return s
    }

    /// Anything the app can tell the switcher, in any order.
    private func anything(_ s: inout SwitcherState, _ g: inout Gen) -> String {
        let ids: [WindowID] = [1, 2, 3, 4, 5, SearchItemID.app(1), SearchItemID.tab(1), SearchItemID.edge(.left), SearchItemID.quitWindowless]
        switch g.int(0...19) {
        case 0: _ = s.updateWindows(g.some([1, 2, 3, 4, 5]), focusedID: 1); return "updateWindows"
        case 1: _ = s.setSuggestions(g.some(ids)); return "setSuggestions"
        case 2: _ = s.setResults(g.some(ids)); return "setResults"
        case 3: _ = s.queryChanged(g.pick(["", "a", "ab"])); return "queryChanged"
        case 4: _ = s.toggleTap(); return "toggleTap"
        case 5: _ = s.holdKeyReleased(); return "holdKeyReleased"
        case 6: _ = s.showDelayElapsed(); return "showDelayElapsed"
        case 7: _ = s.stashKeyPressed(g.pick(StashEdge.allCases), occupied: g.bool()); return "stashKeyPressed"
        case 8: _ = s.choose(g.pick(ids)); return "choose"
        // Questions, and ⇥ straight after one, are rare among keys picked evenly.
        case 9, 10, 11, 12:
            let input = KeyInput.command(g.pick([.w, .q, .r]))
            _ = s.handle(input, holdKeyDown: true, from: .panel)
            return "\(input) from panel"
        case 13, 14: _ = press(&s, .tab(backward: g.bool())); return "⇥ from eventTap"
        default:
            let input = g.pick([
                KeyInput.tab(backward: false), .tab(backward: true), .arrow(.up), .arrow(.down), .escape, .enter, .tapHotkey, .delete,
                .character("w"), .character("q"), .character("r"), .character("m"), .character("j"), .character("x"),
                .command(.w), .command(.q), .command(.r), .command(.m), .command(.delete), .other,
            ])
            let source = g.pick([InputSource.eventTap, .panel])
            _ = s.handle(input, holdKeyDown: g.bool(), from: source)
            return "\(input) from \(source)"
        }
    }

    // MARK: ▲ ▼

    /// ▼ did nothing when no card sat directly below, so a shorter last row couldn't be reached
    /// from most columns (2026-11-04). A grid of no columns yet mustn't trap (2026-12-05).
    @Test(arguments: Gen.seeds) func downAndUpAlwaysReachTheNextRow(seed: UInt64) {
        var g = Gen(seed)
        let cards = g.int(g.pick([2...10, 2...20])), columns = g.int(0...7), index = g.int(0...cards - 1)
        let width = max(1, columns), row = index / width, column = index % width, lastRow = (cards - 1) / width

        func check(_ next: Int?, _ direction: Direction, _ name: String) {
            guard let next else { Issue.record("\(name) lost the selection"); return }
            let target = row + (direction == .down ? 1 : -1)
            if target < 0 || target > lastRow {
                #expect(next == index, "\(name): nothing past the first or last row")
            } else {
                #expect(next / width == target, "\(name): one row \(direction)")
                #expect(next % width == column || next == cards - 1, "\(name): same column, or the last card of a shorter row")
            }
        }
        for direction in [Direction.up, .down] {
            var windows = hold(count: cards, columns: columns, at: index)
            _ = press(&windows, .arrow(direction))
            check(windows.selectedIndex, direction, "⌘ Tab")
            // The save card is one of the cards.
            guard cards <= WorkspaceSwitcherState.capacity + 1 else { continue }
            var workspaces = workspaceHold(Array(1..<cards), columns: columns, at: index)
            _ = workspaces.handle(.arrow(direction), holdKeyDown: true)
            check(workspaces.selectedIndex, direction, "⌥ Tab")
        }
    }

    // MARK: Letting go

    /// Letting go right after deleting a workspace brought back the one the selection had moved
    /// to, moving its windows (2026-11-02). Another key ends that.
    @Test(arguments: Gen.seeds) func lettingGoRightAfterADeleteBringsNothingBack(seed: UInt64) {
        var g = Gen(seed)
        let order = g.some(Array(1...9), atLeast: 2)
        let index = g.int(0...order.count - 1)
        var s = workspaceHold(order, at: index)
        _ = s.handle(.delete, holdKeyDown: true)
        #expect(s.handle(.delete, holdKeyDown: true).effects == [.deleteWorkspace(order[index])])
        s.order = order.filter { $0 != order[index] }
        var goesOn = s
        #expect(s.holdKeyReleased() == [.hide])

        _ = goesOn.handle(.tab(backward: false), holdKeyDown: true)
        let selected = goesOn.selected
        #expect(goesOn.holdKeyReleased() == [.hide, selected.map { .restoreWorkspace($0) } ?? .saveNewWorkspace])
    }

    /// The same for the window switcher, after closing, quitting, restarting or minimizing.
    @Test(arguments: Gen.seeds) func lettingGoRightAfterActingOnAWindowSwitchesToNothing(seed: UInt64) {
        var g = Gen(seed)
        let count = g.int(2...12), index = g.int(0...count - 1), key = g.pick(["w", "q", "r", "m"])
        var s = hold(count: count, at: index)
        for _ in 0..<(key == "m" ? 1 : 2) { _ = press(&s, .character(key)) }
        _ = s.updateWindows((1...count).map(WindowID.init).filter { $0 != WindowID(index + 1) }, focusedID: 1)
        #expect(s.holdKeyReleased() == [.hide])
    }

    // MARK: Questions

    /// A question ("Close?") outlived the row it was asked about: after new results, ⇥ through
    /// the event tap, or a click, so the next press acted on another row (2026-12-05).
    @Test(arguments: Gen.seeds) func aQuestionIsAlwaysAboutTheSelectedRow(seed: UInt64) {
        var g = Gen(seed)
        var s = SwitcherState(showDelayMs: g.pick([0, 100]))
        var history: [String] = []
        for _ in 0..<150 {
            history.append(anything(&s, &g))
            guard let asking = s.asking else { continue }
            #expect(asking.windowID == s.selectedID, "after \(history.suffix(6))")
            #expect(s.isVisible, "nothing is asked unseen, after \(history.suffix(6))")
        }
    }

    /// A question left by a click in the launcher made the next ⌘ Tab do nothing (2026-12-05).
    @Test(arguments: Gen.seeds) func aHoldStartsCleanWhateverCameBefore(seed: UInt64) {
        var g = Gen(seed)
        var s = SwitcherState(showDelayMs: 100)
        for _ in 0..<g.int(1...60) { _ = anything(&s, &g) }
        if g.bool() {
            // End on a question in the launcher.
            _ = s.dismiss()
            _ = s.toggleTap()
            _ = s.setSuggestions([1, 2, 3])
            _ = s.handle(.command(g.pick([.w, .q, .r])), holdKeyDown: false, from: .panel)
        }
        _ = g.bool() ? s.choose(3) : s.dismiss()
        _ = s.updateWindows([1, 2, 3], focusedID: 1)
        _ = press(&s, .tab(backward: false))
        _ = s.showDelayElapsed()
        #expect(s.holdKeyReleased() == [.hide, .focus(2)])
    }

    /// The composer's "Discard?" stayed after a drag or a placement, so a later esc threw the
    /// layout away; and a key that closed the composer still asked it to draw (2026-12-05).
    @Test(arguments: Gen.seeds) func onlyTwoEscsInARowDiscardALayout(seed: UInt64) {
        var g = Gen(seed)
        var s = ComposerState()
        _ = s.open()
        for i in 1...3 {
            _ = s.handle(.add)
            _ = s.add(ComposerPick(source: .window(WindowID(i)), bundleID: "b\(i)", appPath: "", appName: "", title: ""))
        }
        for _ in 0..<60 {
            let wasAsking = s.askingDiscard, index = g.int(0...s.ghosts.count - 1)
            let frame = CGRect(x: g.fraction(0...0.5), y: g.fraction(0...0.5), width: 0.4, height: 0.4)
            let effects: [ComposerEffect]
            var escaped = false, front: Int?
            switch g.int(0...6) {
            case 0, 1: (effects, escaped) = (s.handle(.escape), true)
            case 2: (effects, front) = (s.drag(index, to: frame, moving: g.pick([.all, .left, .bottom])), index)
            case 3: (effects, front) = (s.place(index, g.pick([.left, .topRight, .full])), index)
            case 4: (effects, front) = (s.select(index), index)
            case 5: effects = s.handle(g.pick([.place(.right), .resize(.left), .move(.down), .next(backward: g.bool())]))
            default:
                var saving = s
                #expect(saving.handle(.save).first == .hide, "closing doesn't draw first")
                continue
            }
            #expect(effects.count { $0 == .redraw } <= 1)
            #expect(s.isActive != (escaped && wasAsking), "closes on the second esc in a row, and only then")
            guard s.isActive else { return }
            #expect(s.askingDiscard == escaped)
            if let front { #expect(s.frontToBack.first?.pick == s.ghosts[front].pick, "the ghost just handled is in front") }
        }
    }

    // MARK: Results and order

    /// Re-ranking after a window change moved the selection back to the first row (2026-10-22).
    @Test(arguments: Gen.seeds) func reRankingKeepsTheSelectionAndANewQueryTakesTheBest(seed: UInt64) {
        var g = Gen(seed)
        let ids = g.some((1...10).map(WindowID.init), atLeast: 2)
        var s = SwitcherState()
        _ = s.toggleTap()
        _ = s.queryChanged("a")
        _ = s.setResults(ids)
        for _ in 0..<g.int(0...ids.count) { _ = s.handle(.arrow(.right), holdKeyDown: false, from: .panel) }
        let selected = s.selectedID
        #expect(s.updateWindows(ids, focusedID: nil) == [.search("a")])
        _ = s.setResults(ids.shuffled(using: &g))
        #expect(s.selectedID == selected)

        _ = s.queryChanged("ab")
        let best = ids.shuffled(using: &g)
        _ = s.setResults(best)
        #expect(s.selectedID == best[0])
    }

    /// Results that came after the launcher closed replaced the next hold's windows (2026-12-05).
    @Test(arguments: Gen.seeds) func lateResultsNeverReachAHold(seed: UInt64) {
        var g = Gen(seed)
        let count = g.int(2...8)
        var s = hold(count: count, at: g.int(0...count - 1))
        let (items, selected) = (s.items, s.selectedID)
        #expect(s.setResults(g.some([20, 21, 22])).isEmpty && s.setSuggestions(g.some([20, 21, 22])).isEmpty)
        #expect(s.items == items && s.selectedID == selected)
    }

    /// After S changed the saved order, deleting another workspace moved the selection, since
    /// it was looked up in the saved order and not among the cards (2026-12-05).
    @Test(arguments: Gen.seeds) func theSelectionStaysOnItsWorkspaceWhenOthersChange(seed: UInt64) {
        var g = Gen(seed)
        let order = g.some(Array(1...9), atLeast: 3)
        var s = workspaceHold(order, at: g.int(0...order.count))
        let selected = s.selected
        s.order = order.shuffled(using: &g)
        #expect(s.items == order && s.selected == selected, "the cards don't move when only the order changes")

        let kept = g.some(order).filter { $0 != selected } + (selected.map { [$0] } ?? [])
        s.order = kept.shuffled(using: &g)
        #expect(s.items == order.filter(kept.contains), "the cards that remain stay in place")
        #expect(s.selected == selected)
        #expect(s.isSaveCardSelected == (selected == nil))
    }

    // MARK: Keys

    /// ⌥ Space during a hold was swallowed by the event tap and did nothing (2026-10-22).
    @Test(arguments: Gen.seeds) func theLauncherKeyDuringAHoldKeepsTheSwitcherOpen(seed: UInt64) {
        var g = Gen(seed)
        var s = SwitcherState(showDelayMs: 100)
        _ = s.updateWindows([1, 2, 3], focusedID: 1)
        _ = press(&s, .tab(backward: g.bool()))
        for _ in 0..<g.int(0...5) { _ = press(&s, g.pick([.tab(backward: false), .arrow(.right), .character("w")])) }
        let (swallow, effects) = s.handle(.tapHotkey, holdKeyDown: true, from: .eventTap)
        #expect(swallow && effects.contains(.takeKeyboard))
        #expect(s.holdKeyReleased().isEmpty)
        #expect(s.isLauncher && s.isVisible)
    }

    /// D was accepted as a navigation key though a hold already uses it (2026-12-05).
    @Test(arguments: Array("abcdefgimnopqrstuvwxyz0123456789,.;/"))
    func navigationKeysAreExactlyTheKeysAHoldDoesntUse(key: Character) {
        var windows = hold(count: 3, at: 1), workspaces = workspaceHold([1, 2, 3], at: 1)
        windows.navigationKeys = nil
        workspaces.navigationKeys = nil
        let input = KeyInput.character(String(key))
        let used = !press(&windows, input).isEmpty || !workspaces.handle(input, holdKeyDown: true).effects.isEmpty
        #expect((NavigationKeys("hjk\(key)") == nil) == used, "\(key)")
    }
}
