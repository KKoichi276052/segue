/// A key, as the switcher sees it.
public enum KeyInput: Equatable, Sendable {
    case tab(backward: Bool)
    case arrow(Direction)
    case escape
    case enter
    /// A printable character, without the effect of ⌥ (so ⌥ A is "a").
    case character(String)
    /// The tap-mode hotkey (⌥ Space by default), seen by the event tap. During a hold the tap
    /// swallows keys before the hotkey can fire, so it arrives here instead.
    case tapHotkey
    /// delete or forward delete, with or without ⇧ (not with ⌘ or ⌃).
    case delete
    /// ⌘ and a key in the launcher's search field, where plain keys type.
    case command(CommandKey)
    /// Anything else, including Space.
    case other
}

/// The ⌘ keys the launcher acts on: the ⌘ Tab hold's W, M, Q and R, with the ⌘ it holds,
/// ⌘ N and ⌘ ⇧ N, as in a browser, ⌘ , for Segue's settings, as in any app, and ⌘ ⌫ to free
/// a stash edge.
public enum CommandKey: Equatable, Sendable {
    /// ⌘ W: close the selected window.
    case w
    /// ⌘ M: minimize the selected window.
    case m
    /// ⌘ Q: quit the selected app.
    case q
    /// ⌘ R: restart the selected app.
    case r
    /// ⌘ N: open a new window of the selected row's app.
    case n
    /// ⌘ ⇧ N: open a new private window of the selected row's browser.
    case shiftN
    /// ⌘ ,: close the launcher and open Segue Settings.
    case comma
    /// ⌘ ⌫ on a stashed row: free its edge. On any other row the search field keeps
    /// it, deleting to the start of the text.
    case delete
    /// ⌘ return: in the launcher, as return; in the workspace composer, save; in snap
    /// assist, place the selected row and save.
    case enter
    /// ⌘ Z: in snap assist, undo the last placed. The launcher's search field keeps it.
    case z
}

public enum Direction: Sendable {
    case left, right, up, down

}

/// The four letter keys that move the selection during a hold, as the arrows do: vim's
/// h j k l by default, so the right hand stays on the home row. Written left, down, up, right,
/// as "hjkl". Matched case-insensitively, by the character typed, so they follow the layout.
public struct NavigationKeys: Equatable, Sendable {
    public static let vim = NavigationKeys(validText: "hjkl")
    /// Keys a hold already uses: W M Q R during ⌘ Tab, S, N, D and Z during ⌥ Tab.
    public static let reserved: Set<Character> = Set("wmqrsndz")

    /// Left, down, up, right.
    public let keys: [Character]

    private init(validText: String) {
        keys = Array(validText.lowercased())
    }

    /// Four keys, or nil when `problem(_:)` finds one.
    public init?(_ text: String) {
        guard Self.problem(text) == nil else { return nil }
        self.init(validText: text)
    }

    /// The text as saved: "hjkl".
    public var text: String { String(keys) }

    /// What's wrong with `text` as four keys, for the settings window; nil when it's fine.
    /// Empty is fine too: it turns them off.
    public static func problem(_ text: String) -> String? {
        if text.isEmpty { return nil }
        let keys = Array(text.lowercased())
        guard keys.count == 4 else { return L("Type four keys: left, down, up, right") }
        if let bad = keys.first(where: { $0.isWhitespace || !$0.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 0x21 && $0.value < 0x7F }) }) {
            return L("“\(String(bad))” can't be used: use letters or punctuation")
        }
        if let taken = keys.first(where: reserved.contains) {
            return L("\(taken.uppercased()) is already used by the switcher")
        }
        guard Set(keys).count == 4 else { return L("Use four different keys") }
        return nil
    }

    public func direction(for text: String) -> Direction? {
        guard text.count == 1, let index = keys.firstIndex(of: Character(text.lowercased())) else { return nil }
        return [Direction.left, .down, .up, .right][index]
    }
}

/// Keep each direction in its own slot while the user edits or clears a key.
public struct NavigationKeyDraft: Equatable {
    private var fields: [String]

    public init(_ text: String) {
        fields = text.isEmpty ? Array(repeating: "", count: 4) : (NavigationKeys(text) ?? .vim).keys.map(String.init)
    }

    public subscript(index: Int) -> String {
        get { fields[index] }
        set {
            // Typing on either side of an existing key replaces it.
            let previous = fields[index]
            let key = newValue.hasSuffix(previous) && newValue.count > 1 ? newValue.first : newValue.last
            fields[index] = key.map(String.init) ?? ""
        }
    }

    public var text: String { fields.joined().lowercased() }
    public var problem: String? { NavigationKeys.problem(text) }
}

extension KeyInput {
    /// Where the key moves the selection during a hold: an arrow, or one of `keys`.
    public func holdDirection(_ keys: NavigationKeys?) -> Direction? {
        switch self {
        case .arrow(let direction): direction
        case .character(let text): keys?.direction(for: text)
        default: nil
        }
    }
}

/// Where a key came from. During a hold the event tap delivers every key. While the switcher
/// is open its search field has the keyboard, so input methods work, and the panel forwards
/// navigation keys.
public enum InputSource: Sendable {
    case eventTap
    case panel
}

/// What the app should do after a state change. Applied in order.
public enum SwitcherEffect: Equatable, Sendable {
    case scheduleShow(afterMs: Int)
    /// The switcher stays open: give its search field the keyboard, so typing searches.
    case takeKeyboard
    case cancelScheduledShow
    case show
    case hide
    case focus(WindowID)
    /// The query changed; the app ranks the windows and calls `setResults`.
    case search(String)
    /// The launcher's search is empty: the app picks suggestions and calls `setSuggestions`.
    case suggest
    case clearSearch
    case selectionChanged
    /// Bring workspace N back.
    case restoreWorkspace(Int)
    /// Replace workspace N with the windows you can see (S during an ⌥ Tab hold).
    case saveWorkspace(Int)
    /// Save the windows you can see as the next free workspace (the save card).
    case saveNewWorkspace
    /// Delete workspace N (delete twice during an ⌥ Tab hold).
    case deleteWorkspace(Int)
    /// Forget a stash edge, putting its window back (⌘ ⌫ twice on its row in the launcher).
    case freeEdge(StashEdge)
    /// Close a window (W twice during a ⌘ Tab hold, ⌘ W twice in the launcher).
    case closeWindow(WindowID)
    /// Minimize a window (M during a ⌘ Tab hold, ⌘ M in the launcher), without asking.
    case minimizeWindow(WindowID)
    /// The launcher's selected row isn't a window, so ⌘ M can't minimize it. The app says so.
    case cantMinimize(WindowID)
    /// Quit a window's app (Q twice during a ⌘ Tab hold).
    case quitApp(WindowID)
    /// Quit a window's app and open it again (R twice during a ⌘ Tab hold, ⌘ R twice in the
    /// launcher, where the ID can also be an app row's, as for `quitApp`).
    case restartApp(WindowID)
    /// The launcher's selected row can't be asked that: a tab or app row can't be closed, a
    /// tab can't be restarted or stashed. The app says so.
    case cantAsk(SwitcherState.Asking)
    /// Open a new window of the launcher's selected row's app (⌘ N), or a private one of its
    /// browser (⌘ ⇧ N). The app closes the launcher when it can, and says why when it can't.
    case newWindow(WindowID, isPrivate: Bool)
    /// Stash the launcher's selected row on an edge: a window row's window, or an app row's
    /// app. The launcher has closed.
    case stashOnEdge(WindowID, StashEdge)
    /// Move the workspace switcher to the next display (D during the ⌥ Tab hold).
    /// Workspaces then come back on, and are saved from, that display.
    case nextDisplay
    /// Open the workspace composer (N during the ⌥ Tab hold, which has closed).
    case composeWorkspace
    /// Undo the last workspace switch (Z during the ⌥ Tab hold, which has closed).
    case undoSwitch
    /// Z with no switch to undo. The app says so.
    case nothingToUndo
    /// Quit every running app with no window open (the launcher's Quit Apps With No Windows
    /// row, asked and then confirmed). The launcher has closed.
    case quitWindowlessApps
}

/// The window switcher's hold, tap and search state machine.
///
/// Workspaces have a switcher of their own, because changing layouts is the main job. Turned
/// down: one grid mixing both, windows grouped by workspace, a row of workspaces above the windows.
///
/// - Hold: ⌘ Tab starts it (the hold key is ⌘), Tab and ⇧ Tab move, arrows move, esc
///   cancels, releasing ⌘ switches. Released before the show delay, it switches to the
///   previous window without showing anything. W asks to close the selected window and
///   a second W closes it, as ⌘ W closes a window in any app; Q asks to quit its app and a second Q quits it, R asks to
///   restart it (quit and open again) and a second R restarts it, as deleting a
///   workspace works: the hold stays open, esc or any other key takes the question
///   back, and releasing ⌘ while asked, or right after, does nothing. M minimizes the
///   selected window at once, as ⌘ M does in any app, without asking: choosing it again
///   brings it back. Releasing ⌘ right after does nothing either. Other letters and digits
///   do nothing.
/// - Launcher: ⌥ Space opens the launcher, a search field over a few suggestions
///   until you type; results are windows, apps and tabs, grouped by kind. return opens the
///   selected one; esc clears the search, then closes. ⌥ Space during a hold turns the hold
///   into the launcher. ⌘ W asks to close the selected window, ⌘ Q to quit the selected
///   app and ⌘ R to restart it, and the same key again does it, as in the hold; the launcher
///   stays open. ⌘ M minimizes the selected window without asking. ⌘ N opens a new window
///   of the selected row's app and ⌘ ⇧ N a private one, without asking. A stash key stashes the selected row on its edge and closes the
///   launcher; when another window is on that edge, the first press asks to replace it.
///   On a stashed row, ⌘ ⌫ asks to free its edge and a second ⌘ ⌫ frees it.
public struct SwitcherState: Sendable {
    public enum Phase: Equatable, Sendable {
        case hidden
        /// Holding, before the show delay has passed: nothing is on screen yet.
        case holdPending
        case holding
        /// The launcher, open until return, a click, esc or ⌥ Space.
        case open
    }

    /// A question on the selected card during a hold: pressing the same key again does it.
    public enum Asking: Equatable, Sendable {
        case close(WindowID)
        case quit(WindowID)
        case restart(WindowID)
        /// In the launcher: put the row on this edge in place of what's stashed there.
        case replaceEdge(WindowID, StashEdge)
        /// In the launcher: free a stashed row's edge (`SearchItemID.edge`).
        case free(WindowID)

        public var windowID: WindowID {
            switch self {
            case .close(let id), .quit(let id), .restart(let id), .replaceEdge(let id, _), .free(let id): id
            }
        }
    }

    public private(set) var phase: Phase = .hidden
    /// The windows on show, most recently used first, or search results in rank order.
    public private(set) var items: [WindowID] = []
    public private(set) var selectedIndex: Int?
    public private(set) var query = ""
    /// The Show More Windows row was chosen for this query: every matching window is listed.
    public private(set) var showsAllWindows = false
    /// The card that asks "Close?" or "Quit?".
    public private(set) var asking: Asking?
    /// A window was just closed or its app quit, and no other key has been pressed since:
    /// releasing ⌘ closes the switcher without switching to the card the selection moved to.
    public private(set) var justActed = false
    /// Columns in the view's grid, for ▲ ▼.
    public var columns = 1
    /// The letter keys that move during a hold; nil turns them off.
    public var navigationKeys: NavigationKeys? = .vim
    /// Some running app has no window open, so the Quit Apps With No Windows row has
    /// something to ask about. The app sets it before passing the launcher a key.
    public var hasWindowlessApps = true
    public var showDelayMs: Int

    private var windows: [WindowID] = []
    private var focusedID: WindowID?
    /// The query the current results are for, so a re-rank after a window change keeps the
    /// selection while a new query selects the best match.
    private var resultsQuery: String?

    public init(showDelayMs: Int = 100) {
        self.showDelayMs = showDelayMs
    }

    public var selectedID: WindowID? { selectedIndex.map { items[$0] } }
    public var isVisible: Bool { phase == .holding || phase == .open }
    public var isSearching: Bool { phase == .open && !query.isEmpty }
    /// ⌥ Space's launcher is showing, rather than the ⌘ Tab switcher.
    public var isLauncher: Bool { phase == .open }
    /// The last close was the launcher's, so a `.focus` after it is a launcher choice, which
    /// counts toward most used.
    public private(set) var closedLauncher = false

    // MARK: Windows

    /// The current windows, most recently used first. Keeps the selection on the same window.
    public mutating func updateWindows(_ ids: [WindowID], focusedID: WindowID?) -> [SwitcherEffect] {
        windows = ids
        self.focusedID = focusedID
        guard phase != .hidden else { return [] }
        if isSearching { return [.search(query)] }
        // The launcher's suggestions follow the windows.
        if phase == .open { return [.suggest] }
        return setItems(ids, keepSelection: true)
    }

    /// The launcher's suggestions, while its search is empty. Keeps the selected one when it's
    /// still suggested; otherwise selects the first.
    public mutating func setSuggestions(_ ids: [WindowID]) -> [SwitcherEffect] {
        guard phase == .open, query.isEmpty else { return [] }
        let previous = selectedID
        items = ids
        if let asked = asking, !ids.contains(asked.windowID) { asking = nil }
        selectedIndex = previous.flatMap { ids.firstIndex(of: $0) } ?? (ids.isEmpty ? nil : 0)
        return [.selectionChanged]
    }

    /// Search results for the current query, best first. A new query selects the best match;
    /// results re-ranked for the same query (a window changed) keep the selected window.
    public mutating func setResults(_ ids: [WindowID]) -> [SwitcherEffect] {
        guard phase == .open else { return [] }
        if resultsQuery == query {
            return setItems(ids, keepSelection: true)
        }
        resultsQuery = query
        asking = nil
        items = ids
        selectedIndex = ids.isEmpty ? nil : 0
        return [.selectionChanged]
    }

    private mutating func setItems(_ ids: [WindowID], keepSelection: Bool) -> [SwitcherEffect] {
        let previous = selectedID
        items = ids
        // A window that went away takes its question with it.
        if let asked = asking, !ids.contains(asked.windowID) { asking = nil }
        if keepSelection, let previous, let i = ids.firstIndex(of: previous) {
            selectedIndex = i
        } else if let index = selectedIndex, !ids.isEmpty {
            selectedIndex = min(index, ids.count - 1)
        } else {
            selectedIndex = ids.isEmpty ? nil : 0
        }
        return [.selectionChanged]
    }

    /// The first selection: the previous window, so a quick ⌘ Tab switches back.
    private func startIndex(backward: Bool) -> Int? {
        guard !windows.isEmpty else { return nil }
        if backward { return windows.count - 1 }
        return windows.first == focusedID && windows.count > 1 ? 1 : 0
    }

    private mutating func open(backward: Bool) {
        closedLauncher = false
        asking = nil
        justActed = false
        items = windows
        query = ""
        resultsQuery = nil
        selectedIndex = startIndex(backward: backward)
    }

    /// The launcher: an empty search, nothing listed.
    private mutating func openLauncher() {
        phase = .open
        asking = nil
        justActed = false
        clearResults()
    }

    private mutating func clearResults() {
        query = ""
        showsAllWindows = false
        resultsQuery = nil
        items = []
        selectedIndex = nil
    }

    // MARK: Keys

    /// Handles a key. Returns whether to swallow it (only meaningful from the event tap).
    public mutating func handle(_ input: KeyInput, holdKeyDown: Bool, from source: InputSource) -> (swallow: Bool, effects: [SwitcherEffect]) {
        if input == .tapHotkey {
            // Only reaches the state from the tap. Outside a hold the hotkey itself fires.
            guard phase == .holdPending || phase == .holding else { return (false, []) }
            return (true, toggleTap())
        }
        switch phase {
        case .hidden:
            guard source == .eventTap, case .tab(let backward) = input, holdKeyDown else { return (false, []) }
            open(backward: backward)
            if showDelayMs <= 0 {
                phase = .holding
                return (true, [.show, .selectionChanged])
            }
            phase = .holdPending
            return (true, [.scheduleShow(afterMs: showDelayMs), .selectionChanged])

        case .holdPending, .holding:
            // The navigation keys are the arrows during a hold (letters do nothing else there but W M Q R).
            if case .character = input, let direction = input.holdDirection(navigationKeys) {
                return handle(.arrow(direction), holdKeyDown: holdKeyDown, from: source)
            }
            if justActed {
                // Any key ends "just acted", then does what it normally does.
                justActed = false
                return redrawing(handle(input, holdKeyDown: holdKeyDown, from: source))
            }
            if let asked = asking, !Self.confirms(input, asked) {
                asking = nil
                // esc only takes the question back ("back one step"). Any other key takes it
                // back and does what it normally does.
                if input == .escape { return (true, [.selectionChanged]) }
                return redrawing(handle(input, holdKeyDown: holdKeyDown, from: source))
            }
            let pending = phase == .holdPending
            switch input {
            case .tab(let backward):
                return (true, move(backward ? -1 : 1, wrap: true))
            case .arrow(let direction):
                var effects = move(direction)
                if pending {
                    phase = .holding
                    effects = [.cancelScheduledShow, .show] + effects
                }
                return (true, effects)
            case .escape:
                phase = .hidden
                return (true, pending ? [.cancelScheduledShow] : [.hide])
            case .enter:
                return (true, finish())
            case .character(let text) where text.lowercased() == "w":
                return (true, ask(Asking.close))
            case .character(let text) where text.lowercased() == "m":
                return (true, minimize())
            case .character(let text) where text.lowercased() == "q":
                return (true, ask(Asking.quit))
            case .character(let text) where text.lowercased() == "r":
                return (true, ask(Asking.restart))
            case .character, .delete, .other, .tapHotkey, .command:
                return (true, [])
            }

        case .open:
            // A question goes when another key reaches the launcher. Only the panel's keys
            // count: the event tap also sees ⌘ W on its way to the panel.
            if let asked = asking, source == .panel, !Self.confirms(input, asked) {
                asking = nil
                if input == .escape { return (true, [.selectionChanged]) }
                return redrawing(handle(input, holdKeyDown: holdKeyDown, from: source))
            }
            switch (input, source) {
            case (.tab(let backward), .eventTap) where holdKeyDown:
                asking = nil
                return (true, move(backward ? -1 : 1, wrap: true))
            case (_, .eventTap):
                return (false, [])
            case (.tab(let backward), .panel):
                return (true, move(backward ? -1 : 1, wrap: true))
            case (.arrow(let direction), .panel):
                return (true, move(direction))
            case (.escape, .panel):
                if !query.isEmpty {
                    clearResults()
                    return (true, [.clearSearch, .suggest])
                }
                return (true, close())
            case (.enter, .panel), (.command(.enter), .panel):
                // Quitting several apps asks first, as ⌘ Q does: return, then return again.
                if let id = selectedID, SearchItemID.kind(of: id) == .quitWindowless { return (true, ask(Asking.quit)) }
                if let index = selectedIndex, let effects = showMoreWindows(at: index) { return (true, effects) }
                return (true, finish())
            case (.command(.w), .panel):
                return (true, ask(Asking.close))
            case (.command(.m), .panel):
                return (true, minimize())
            case (.command(.q), .panel):
                return (true, ask(Asking.quit))
            case (.command(.r), .panel):
                return (true, ask(Asking.restart))
            case (.command(.comma), .panel):
                return (true, close() + [.focus(SearchItemID.settings)])
            case (.command(.delete), .panel):
                // Only a stashed row's edge can be freed; elsewhere the search field deletes.
                guard takesCommand(.delete) else { return (false, []) }
                return (true, ask(Asking.free))
            case (.command(.n), .panel), (.command(.shiftN), .panel):
                guard let id = selectedID else { return (true, []) }
                return (true, [.newWindow(id, isPrivate: input == .command(.shiftN))])
            case (.character, .panel), (.other, .panel), (.tapHotkey, .panel), (.delete, .panel),
                 (.command(.z), .panel):
                return (false, [])
            }
        }
    }

    /// The hold key (⌘) was released.
    public mutating func holdKeyReleased() -> [SwitcherEffect] {
        switch phase {
        case .holdPending:
            phase = .hidden
            return [.cancelScheduledShow] + focusSelected()
        case .holding:
            // Letting go while asked, or right after closing or quitting, does nothing.
            if asking != nil || justActed { return close() }
            return finish()
        case .open, .hidden:
            return []
        }
    }

    /// The show delay passed while the hold key is still down.
    public mutating func showDelayElapsed() -> [SwitcherEffect] {
        guard phase == .holdPending else { return [] }
        phase = .holding
        return [.show]
    }

    /// ⌥ Space.
    public mutating func toggleTap() -> [SwitcherEffect] {
        switch phase {
        case .hidden:
            openLauncher()
            return [.suggest, .show, .takeKeyboard]
        case .holdPending:
            openLauncher()
            return [.cancelScheduledShow, .suggest, .show, .takeKeyboard]
        case .holding:
            openLauncher()
            return [.suggest, .takeKeyboard]
        case .open:
            return close()
        }
    }

    /// The search field's text changed.
    public mutating func queryChanged(_ text: String) -> [SwitcherEffect] {
        guard phase == .open, text != query else { return [] }
        asking = nil
        if text.isEmpty {
            clearResults()
            return [.suggest]
        }
        query = text
        showsAllWindows = false
        return [.search(text)]
    }

    /// Whether the launcher acts on a ⌘ key, so the panel keeps it from the search field: all
    /// of them but ⌘ ⌫, which is the launcher's only on a stashed row.
    public func takesCommand(_ key: CommandKey) -> Bool {
        if key == .z { return false }
        guard key == .delete else { return true }
        guard phase == .open, let id = selectedID, case .edge = SearchItemID.kind(of: id) else { return false }
        return true
    }

    /// A stash key while the launcher is open: stashes the selected row on `edge` and
    /// closes the launcher. `occupied` means another window or app is on that edge: the first
    /// press asks to replace it, and the same key again does it. A tab row can't be stashed.
    public mutating func stashKeyPressed(_ edge: StashEdge, occupied: Bool) -> [SwitcherEffect] {
        guard phase == .open, let id = selectedID else { return [] }
        let question = Asking.replaceEdge(id, edge)
        switch SearchItemID.kind(of: id) {
        case .tab, .settings, .newWorkspace, .quitWindowless, .moreWindows: return [.cantAsk(question)]
        case .window, .app, .edge: break
        }
        if occupied, asking != question {
            asking = question
            return [.selectionChanged]
        }
        return close() + [.stashOnEdge(id, edge)]
    }

    /// A card was clicked.
    public mutating func choose(_ id: WindowID) -> [SwitcherEffect] {
        guard phase != .hidden else { return [] }
        if let index = items.firstIndex(of: id), let effects = showMoreWindows(at: index) { return effects }
        return close() + [.focus(id)]
    }

    /// Closes without switching: a click outside, a display change.
    public mutating func dismiss() -> [SwitcherEffect] {
        close()
    }

    // MARK: Helpers

    /// The Show More Windows row chosen: the search runs again listing every window, and the
    /// selection stays in place, on the first one that was left out. Nil for any other row.
    private mutating func showMoreWindows(at index: Int) -> [SwitcherEffect]? {
        guard SearchItemID.isMoreWindows(items[index]) else { return nil }
        selectedIndex = index
        showsAllWindows = true
        return [.search(query)]
    }

    private mutating func close() -> [SwitcherEffect] {
        let was = phase
        closedLauncher = was == .open
        phase = .hidden
        query = ""
        resultsQuery = nil
        asking = nil
        justActed = false
        switch was {
        case .hidden: return []
        case .holdPending: return [.cancelScheduledShow]
        default: return [.hide]
        }
    }

    /// W, Q or R on the selected card: the first press asks, the same key again does it.
    /// Asking shows the switcher, so nothing is closed or quit unseen.
    /// In the launcher only a window row can be closed, and a window or app row quit or restarted.
    /// The Quit Apps With No Windows row asks with return or ⌘ Q, when some app has no window,
    /// and closes the launcher once confirmed.
    /// A stashed row acts as its window's, and only it can be freed.
    private mutating func ask(_ kind: (WindowID) -> Asking) -> [SwitcherEffect] {
        guard let id = selectedID else { return [] }
        let question = kind(id)
        if phase == .open {
            let possible = switch (question, SearchItemID.kind(of: id)) {
            case (.free, .edge): true
            case (.free, _): false
            case (_, .window), (_, .edge), (.restart, .app), (.quit, .app): true
            case (.quit, .quitWindowless): hasWindowlessApps
            default: false
            }
            guard possible else { return [.cantAsk(question)] }
        }
        if asking == question {
            asking = nil
            // The hold closes without switching when ⌘ is let go; the launcher just stays.
            justActed = phase != .open
            switch question {
            case .close(let id): return [.closeWindow(id), .selectionChanged]
            case .quit(let id) where SearchItemID.kind(of: id) == .quitWindowless: return close() + [.quitWindowlessApps]
            case .quit(let id): return [.quitApp(id), .selectionChanged]
            case .restart(let id): return [.restartApp(id), .selectionChanged]
            case .free(let id):
                guard case .edge(let edge) = SearchItemID.kind(of: id) else { return [] }
                return [.freeEdge(edge), .selectionChanged]
            case .replaceEdge: return []
            }
        }
        asking = question
        return showNow() + [.selectionChanged]
    }

    /// M, or ⌘ M in the launcher, on the selected card: minimizes its window at once.
    /// Unlike W, Q and R it doesn't ask, since choosing the window again brings it back.
    /// Pressed before the show delay, it shows the switcher, so nothing is minimized unseen.
    /// The hold stays open for the next card, and letting go of ⌘ straight after closes it
    /// without switching, as after a close. In the launcher only a window row can be minimized.
    private mutating func minimize() -> [SwitcherEffect] {
        guard let id = selectedID else { return [] }
        if phase == .open {
            guard SearchItemID.kind(of: id) == .window else { return [.cantMinimize(id)] }
            return [.minimizeWindow(id), .selectionChanged]
        }
        justActed = true
        return showNow() + [.minimizeWindow(id), .selectionChanged]
    }

    private static func confirms(_ input: KeyInput, _ asked: Asking) -> Bool {
        switch (input, asked) {
        case (.character(let text), .close): return text.lowercased() == "w"
        case (.character(let text), .quit): return text.lowercased() == "q"
        case (.character(let text), .restart): return text.lowercased() == "r"
        case (.command(.w), .close), (.command(.q), .quit), (.command(.r), .restart), (.command(.delete), .free): return true
        case (.enter, .quit(let id)), (.command(.enter), .quit(let id)): return SearchItemID.kind(of: id) == .quitWindowless
        default: return false
        }
    }

    private mutating func showNow() -> [SwitcherEffect] {
        guard phase == .holdPending else { return [] }
        phase = .holding
        return [.cancelScheduledShow, .show]
    }

    /// Adds a redraw when the switcher stays up, for a card or hint that changed.
    private func redrawing(_ result: (swallow: Bool, effects: [SwitcherEffect])) -> (swallow: Bool, effects: [SwitcherEffect]) {
        let redraw = isVisible && !result.effects.contains(.selectionChanged)
        return (result.swallow, (redraw ? [.selectionChanged] : []) + result.effects)
    }

    private mutating func finish() -> [SwitcherEffect] {
        let effects = close()
        return effects + focusSelected()
    }

    private func focusSelected() -> [SwitcherEffect] {
        selectedID.map { [.focus($0)] } ?? []
    }

    private mutating func move(_ step: Int, wrap: Bool) -> [SwitcherEffect] {
        guard !items.isEmpty else { return [] }
        let current = selectedIndex ?? 0
        let next = wrap ? ((current + step) % items.count + items.count) % items.count
            : max(0, min(items.count - 1, current + step))
        selectedIndex = next
        return [.selectionChanged]
    }

    private mutating func move(_ direction: Direction) -> [SwitcherEffect] {
        switch direction {
        case .left: return move(-1, wrap: true)
        case .right: return move(1, wrap: true)
        case .up, .down:
            // A row up or down, in the same column; into a shorter last row, its last card.
            // Nothing above the first row or below the last.
            guard let current = selectedIndex, !items.isEmpty else { return [] }
            let columns = max(1, columns)
            let row = current / columns + (direction == .down ? 1 : -1)
            guard row >= 0, row <= (items.count - 1) / columns else { return [] }
            selectedIndex = min(row * columns + current % columns, items.count - 1)
            return [.selectionChanged]
        }
    }
}
