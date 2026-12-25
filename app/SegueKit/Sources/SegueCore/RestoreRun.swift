/// Bringing one workspace back on a display: which windows can be placed right away, and
/// the slots that several windows could fill, one question at a time.
public struct RestoreRun: Sendable {
    public let workspace: Workspace
    /// Slots whose window is on another desktop, where it's left.
    public private(set) var elsewhere: Set<Int> = []
    /// Slots the user left without a window.
    public private(set) var notChosen: Set<Int> = []
    /// The slot to ask about next.
    public var question: SlotMatcher.Question? { questions.first }
    /// The slots after it that would be asked about, as things stand.
    public var laterSlots: [Int] { questions.dropFirst().map(\.slot) }

    private var questions: [SlotMatcher.Question] = []
    /// Slots that are settled, and the windows they have.
    private var done: Set<Int> = []
    private var taken: Set<WindowID> = []
    private var chosen: (slot: Int, window: WindowID)?
    /// False once the user left every question: windows opened since bring no new ones.
    private var asks = true

    public init(_ workspace: Workspace) {
        self.workspace = workspace
    }

    /// Settles every slot that's clear with the windows open now, and returns the windows to
    /// place, by slot. An answer can make other slots clear, and so can a title that changed.
    public mutating func settle(_ windows: [WindowInfo]) -> [Int: WindowID] {
        var place: [Int: WindowID] = [:]
        if let (slot, id) = chosen, let window = windows.first(where: { $0.id == id }) {
            done.insert(slot)
            taken.insert(id)
            if window.kind == .otherSpace { elsewhere.insert(slot) } else { place[slot] = id }
        }
        chosen = nil
        let plan = SlotMatcher.plan(workspace.slots, windows: windows.filter { !taken.contains($0.id) }, except: done)
        place.merge(plan.place) { a, _ in a }
        elsewhere.formUnion(plan.elsewhere)
        done.formUnion(plan.place.keys)
        done.formUnion(plan.elsewhere)
        taken.formUnion(plan.taken)
        questions = plan.questions
        if !asks { skipAll() }
        return place
    }

    /// Keeps the question shown up to date: a closed window goes, one opened since comes last,
    /// and the rest keep their order, so a row never moves under the user's fingers. False when
    /// none is left to choose: `settle` again.
    public mutating func refresh(_ windows: [WindowInfo]) -> Bool {
        guard let question else { return false }
        let open = windows.filter { $0.bundleID == workspace.slots[question.slot].bundleID && !taken.contains($0.id) }.map(\.id)
        questions[0].candidates = question.candidates.filter(open.contains) + open.filter { !question.candidates.contains($0) }
        return !questions[0].candidates.isEmpty
    }

    /// Answers the question. False when that window isn't one of its candidates.
    public mutating func choose(_ window: WindowID) -> Bool {
        guard let question, question.candidates.contains(window) else { return false }
        chosen = (question.slot, window)
        return true
    }

    /// Leaves the slot asked about without a window.
    public mutating func skip() {
        guard let question else { return }
        notChosen.insert(question.slot)
        done.insert(question.slot)
        questions.removeFirst()
    }

    /// Leaves every slot that would be asked about.
    public mutating func skipAll() {
        asks = false
        while question != nil { skip() }
    }
}

/// The list to choose a slot's window from: ▲ ▼ and Tab move, return chooses, esc clears what's
/// typed, then leaves the slot alone.
public struct WindowChooserState: Sendable {
    public enum Answer: Equatable, Sendable {
        case choose(WindowID)
        case skip
    }

    public private(set) var items: [WindowID] = []
    public private(set) var selectedID: WindowID?
    public private(set) var query = ""
    private var windows: [WindowInfo]

    /// The likeliest window first, selected.
    public init(_ windows: [WindowInfo]) {
        self.windows = windows
        list()
        selectedID = items.first
    }

    /// The candidates now. When the selected one has closed nothing is selected, so return
    /// can't choose a window the user wasn't looking at.
    public mutating func refresh(_ windows: [WindowInfo]) {
        self.windows = windows
        list()
        if let selectedID, !items.contains(selectedID) { self.selectedID = nil }
    }

    public mutating func queryChanged(_ text: String) {
        guard text != query else { return }
        query = text
        list()
        selectedID = items.first
    }

    public mutating func handle(_ input: KeyInput) -> Answer? {
        switch input {
        case .arrow(.up), .tab(backward: true): move(-1)
        case .arrow(.down), .tab(backward: false): move(1)
        case .enter: return selectedID.map(Answer.choose)
        case .escape:
            if query.isEmpty { return .skip }
            queryChanged("")
        default: break
        }
        return nil
    }

    private mutating func list() {
        items = query.isEmpty ? windows.map(\.id) : SearchIndex(windows: windows).search(query, limit: .max)
    }

    private mutating func move(_ step: Int) {
        guard !items.isEmpty else { return }
        guard let index = selectedID.flatMap(items.firstIndex) else {
            selectedID = step > 0 ? items.first : items.last
            return
        }
        selectedID = items[min(max(index + step, 0), items.count - 1)]
    }
}
