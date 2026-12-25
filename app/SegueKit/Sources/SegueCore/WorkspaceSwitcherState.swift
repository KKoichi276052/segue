/// The workspace switcher's hold: ⌥ Tab starts it with the
/// saved workspaces, most recently used first, and the save card after them. Tab, ⇧ Tab and
/// the arrows move; esc cancels. Releasing ⌥ or return brings the selected workspace back, or,
/// on the save card, saves the windows you can see as the next free number. Released before
/// the show delay, it brings back the previous workspace without showing anything, and never
/// saves. S replaces the selected workspace with the windows you can see and keeps the hold. delete asks to delete the selected
/// workspace and a second delete deletes it, keeping the hold; esc or any other key takes the
/// question back, and releasing ⌥ while asked, or right after a delete, does nothing. Other
/// letters and digits do nothing (digits and ⇧ digits brought workspaces back and renumbered
/// them until 2026-12-11). D moves the switcher to the next display, wrapping round:
/// workspaces come back on, and are saved from, the display it's on. N closes the hold and opens the workspace composer.
/// Z closes the hold and undoes the last switch (`SwitchUndo`).
///
/// Stashed windows aren't here: the launcher shows them (2026-11-10).
/// Edge cards under the grid cluttered it and made letting go mean too many things.
///
/// Deleting has no undo: it's rare, it asks, and nothing should outlive the hold.
public struct WorkspaceSwitcherState: Sendable {
    public enum Phase: Equatable, Sendable {
        case hidden
        /// Holding, before the show delay has passed: nothing is on screen yet.
        case holdPending
        case holding
    }

    /// Workspaces are numbered 1–9.
    public static let capacity = 9

    public private(set) var phase: Phase = .hidden
    /// The workspaces on show: their numbers, most recently used first. The save card comes
    /// after them, at index `items.count`.
    public private(set) var items: [Int] = []
    public private(set) var selectedIndex: Int?
    /// The workspace whose card asks "Delete N?": delete was pressed once on it, and a second
    /// delete deletes it.
    public private(set) var askingDelete: Int?
    /// A workspace was just deleted, and no other key has been pressed since: releasing ⌥
    /// closes without bringing back the card the selection moved to.
    public private(set) var justDeleted = false
    /// Columns in the view's grid, for ▲ ▼.
    public var columns = 1
    /// The letter keys that move during a hold; nil turns them off.
    public var navigationKeys: NavigationKeys? = .vim
    /// The last switch can be undone, for Z.
    public var canUndo = false
    public var showDelayMs: Int

    /// The saved workspaces, most recently used first. During a hold the cards keep their
    /// order, so replacing a workspace doesn't move the selection. A deleted workspace's card
    /// goes and the rest stay put, so the selection moves to the card that takes its place. Any
    /// other change shows the new order, keeping the selection on the same card.
    public var order: [Int] = [] {
        didSet {
            guard phase != .hidden, Set(order) != Set(items) else { return }
            let previous = selected
            let wasSaveCard = isSaveCardSelected
            items = Set(order).isSubset(of: items) ? items.filter(order.contains) : order
            if let asked = askingDelete, !items.contains(asked) { askingDelete = nil }
            if let previous, let i = items.firstIndex(of: previous) {
                selectedIndex = i
            } else if wasSaveCard {
                selectedIndex = items.count
            } else {
                selectedIndex = min(selectedIndex ?? 0, items.count)
            }
        }
    }

    public init(showDelayMs: Int = 100) {
        self.showDelayMs = showDelayMs
    }

    /// The selected workspace's number; nil on the save card.
    public var selected: Int? { selectedIndex.flatMap { items.indices.contains($0) ? items[$0] : nil } }
    public var isSaveCardSelected: Bool { phase != .hidden && selectedIndex == items.count }
    /// Every number is used, so the save card can't save.
    public var isFull: Bool { items.count >= Self.capacity }
    /// The cards: the workspaces and the save card.
    public var cardCount: Int { items.count + 1 }
    public var isActive: Bool { phase != .hidden }
    public var isVisible: Bool { phase == .holding }

    /// Handles a key from the event tap. Returns whether to swallow it.
    public mutating func handle(_ input: KeyInput, holdKeyDown: Bool) -> (swallow: Bool, effects: [SwitcherEffect]) {
        switch phase {
        case .hidden:
            guard case .tab(let backward) = input, holdKeyDown else { return (false, []) }
            items = order
            // The first card is the workspace in use, so a quick tap goes to the one before.
            // A first press never lands on the save card unless it's the only card.
            selectedIndex = items.isEmpty ? 0 : backward ? items.count - 1 : min(1, items.count - 1)
            if showDelayMs <= 0 {
                phase = .holding
                return (true, [.show, .selectionChanged])
            }
            phase = .holdPending
            return (true, [.scheduleShow(afterMs: showDelayMs), .selectionChanged])

        case .holdPending, .holding:
            // The navigation keys are the arrows during a hold (letters do nothing else there but S).
            if case .character = input, let direction = input.holdDirection(navigationKeys) {
                return handle(.arrow(direction), holdKeyDown: holdKeyDown)
            }
            if justDeleted {
                // Any key ends "just deleted", then does what it normally does.
                justDeleted = false
                let result = handle(input, holdKeyDown: holdKeyDown)
                return redrawing(result)
            }
            if askingDelete != nil, input != .delete {
                askingDelete = nil
                // esc only takes the question back ("back one step"). Any other key takes it
                // back and does what it normally does.
                if input == .escape { return (true, [.selectionChanged]) }
                let result = handle(input, holdKeyDown: holdKeyDown)
                return redrawing(result)
            }
            switch input {
            case .tab(let backward):
                return (true, move(backward ? -1 : 1))
            case .arrow(let direction):
                return (true, showNow() + move(direction))
            case .escape:
                return (true, close())
            case .enter:
                return (true, finish())
            case .character(let text):
                if text.lowercased() == "s", let n = selected {
                    return (true, showNow() + [.saveWorkspace(n)])
                }
                // N: a new workspace made in the composer, not from the screen.
                if text.lowercased() == "n" {
                    return (true, close() + [.composeWorkspace])
                }
                if text.lowercased() == "z" {
                    return (true, canUndo ? close() + [.undoSwitch] : [.nothingToUndo])
                }
                if text.lowercased() == "d" {
                    return (true, showNow() + [.nextDisplay])
                }
                return (true, [])
            case .delete:
                // On the save card it does nothing.
                guard let n = selected else { return (true, []) }
                if askingDelete == n {
                    askingDelete = nil
                    justDeleted = true
                    return (true, [.deleteWorkspace(n)])
                }
                // Asking shows the switcher, so a workspace is never deleted unseen.
                askingDelete = n
                return (true, showNow() + [.selectionChanged])
            case .other, .tapHotkey, .command:
                return (true, [])
            }
        }
    }

    /// The hold key (⌥) was released.
    public mutating func holdKeyReleased() -> [SwitcherEffect] {
        finish()
    }

    /// The show delay passed while ⌥ is still held.
    public mutating func showDelayElapsed() -> [SwitcherEffect] {
        guard phase == .holdPending else { return [] }
        phase = .holding
        return [.show]
    }

    /// The card at `index` was clicked: a workspace, or the save card after them.
    public mutating func choose(index: Int) -> [SwitcherEffect] {
        guard phase != .hidden, index >= 0, index < cardCount else { return [] }
        if index == items.count { return close() + (isFull ? [] : [.saveNewWorkspace]) }
        return close() + [.restoreWorkspace(items[index])]
    }

    /// Closes without bringing anything back: a click outside, a display change.
    public mutating func dismiss() -> [SwitcherEffect] {
        close()
    }

    // MARK: Helpers

    private mutating func close() -> [SwitcherEffect] {
        let was = phase
        phase = .hidden
        askingDelete = nil
        justDeleted = false
        switch was {
        case .hidden: return []
        case .holdPending: return [.cancelScheduledShow]
        case .holding: return [.hide]
        }
    }

    /// Adds a redraw when the switcher stays up, for a card or hint that changed. Call it with
    /// a result already computed: it reads the state after the key.
    private func redrawing(_ result: (swallow: Bool, effects: [SwitcherEffect])) -> (swallow: Bool, effects: [SwitcherEffect]) {
        let redraw = isActive && !result.effects.contains(.selectionChanged)
        return (result.swallow, (redraw ? [.selectionChanged] : []) + result.effects)
    }

    /// Shows the switcher now if it's still waiting for the show delay.
    private mutating func showNow() -> [SwitcherEffect] {
        guard phase == .holdPending else { return [] }
        phase = .holding
        return [.cancelScheduledShow, .show]
    }

    private mutating func finish() -> [SwitcherEffect] {
        guard phase != .hidden else { return [] }
        let shown = phase == .holding
        let saveCard = isSaveCardSelected
        let number = selected
        let quiet = askingDelete != nil || justDeleted
        let effects = close()
        // Letting go while asked, or right after a delete, closes and does nothing: no delete,
        // and the card the selection moved to isn't brought back.
        if quiet { return effects }
        if saveCard {
            // Saving needs the card on screen: a quick tap never saves.
            return effects + (shown && !isFull ? [.saveNewWorkspace] : [])
        }
        return effects + (number.map { [.restoreWorkspace($0)] } ?? [])
    }

    private mutating func move(_ step: Int) -> [SwitcherEffect] {
        let current = selectedIndex ?? 0
        selectedIndex = ((current + step) % cardCount + cardCount) % cardCount
        return [.selectionChanged]
    }

    private mutating func move(_ direction: Direction) -> [SwitcherEffect] {
        switch direction {
        case .left: return move(-1)
        case .right: return move(1)
        case .up, .down:
            guard let current = selectedIndex else { return [] }
            let columns = max(1, columns)
            let grid = items.count + 1
            let next = current + (direction == .down ? columns : -columns)
            if direction == .down, next >= grid {
                // ▼ into a shorter last row goes to its last card; from the last row, nothing.
                guard current / columns < (grid - 1) / columns else { return [] }
                selectedIndex = grid - 1
                return [.selectionChanged]
            }
            guard next >= 0 else { return [] }
            selectedIndex = next
            return [.selectionChanged]
        }
    }
}
