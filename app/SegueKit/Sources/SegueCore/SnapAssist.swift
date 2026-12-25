import CoreGraphics

/// Snap assist: ⇧ with a snap key snaps a window, then fills the room
/// beside it with another window or app, one at a time, until the display is full, and ⌘ return
/// places one and saves the run as a workspace. Windows move as they're placed, as snapping
/// moves them.
///
/// The room is worked out from the windows placed in this run only: other windows stay where
/// they are, behind the outline, unless chosen.
///
/// It never opens after a plain snap, which is why people turn Windows' version off. Tried and
/// taken out: aiming at a space with the snap keys (it snapped the last window when a place was
/// taken), and a "display is full" card at the end (it got in the way after nearly every run).
public enum AssistGeometry {
    /// A space narrower or shorter than this, as a fraction of the display, isn't offered.
    public static let minimumSide: CGFloat = 0.15
    /// Edges this close are the same edge; overlaps this thin don't count. An app that keeps
    /// a window a few points bigger than asked mustn't close the room beside it.
    static let tolerance: CGFloat = 0.012

    private static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// The spaces to offer beside `members` (fractions of the display's visible area, origin
    /// top left; the last is the one placed most recently), in the order Tab goes through them
    /// (owner 2026-12-04: finish the column, then go across):
    /// - the rest of the last window's column: below a top quarter, its bottom quarter;
    /// - then each free column across, nearest first: whole, then its smaller sizes. A column
    ///   half as wide as the display or narrower splits into its top and bottom; a ⅔ into its
    ///   ⅓s, the one beside the last window first;
    /// - then any free space those leave out, the largest rectangles, touching the last
    ///   window first.
    /// A left half offers the right half, its top, its bottom; a top-left quarter the quarter
    /// below it, then the right half, its top, its bottom; a left ⅓ the right ⅔, the middle
    /// ⅓, the right ⅓.
    public static func regions(around members: [CGRect]) -> [CGRect] {
        let taken = occupied(members)
        guard let last = taken.last else { return [unit] }
        var result: [CGRect] = []
        func add(_ r: CGRect) {
            if !result.contains(where: { same($0, r) }) { result.append(r) }
        }
        // The rest of the column, as wide as the window, nearest first.
        let column = CGRect(x: last.minX, y: 0, width: last.width, height: 1)
        let below = emptyRectangles(in: column, around: taken).filter { abs($0.width - column.width) < tolerance }
        largestFirst(maximal(below), beside: last).forEach(add)
        // Free columns across, nearest first, each whole and then smaller.
        for span in freeColumns(taken).sorted(by: { gap($0, last) < gap($1, last) }) {
            add(span)
            smaller(span, beside: last).forEach(add)
        }
        // Whatever else is free, when those leave some of it out.
        for r in largestFirst(maximal(emptyRectangles(in: unit, around: taken)), beside: last) where !covered(r, by: result) {
            add(r)
        }
        return result
    }

    /// Where a window sits, as a fraction of `area`; clamped to the display.
    public static func unitFrame(_ frame: CGRect, in area: CGRect) -> CGRect {
        guard area.width > 0, area.height > 0 else { return .zero }
        let r = CGRect(x: (frame.minX - area.minX) / area.width, y: (frame.minY - area.minY) / area.height,
                       width: frame.width / area.width, height: frame.height / area.height)
        return r.intersection(unit).isNull ? .zero : r.intersection(unit)
    }

    /// A fraction of `area` in its coordinates, in whole points.
    public static func frame(_ unitFrame: CGRect, in area: CGRect) -> CGRect {
        CGRect(x: area.minX + unitFrame.minX * area.width, y: area.minY + unitFrame.minY * area.height,
               width: unitFrame.width * area.width, height: unitFrame.height * area.height).integral
    }

    /// How much of `window` lies in `region`, as a fraction of the window: a window already
    /// sitting in the space is offered first.
    public static func share(of window: CGRect, in region: CGRect) -> CGFloat {
        let overlap = window.intersection(region)
        guard !overlap.isNull, window.width > 0, window.height > 0 else { return 0 }
        return area(overlap) / area(window)
    }

    /// Whether two frames cover the same place more than slightly.
    public static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        return !i.isNull && i.width > tolerance && i.height > tolerance
    }

    // MARK: Private

    /// The members on the display, leaving out any that are only a sliver.
    private static func occupied(_ members: [CGRect]) -> [CGRect] {
        members.map { $0.intersection(unit) }.filter { !$0.isNull && $0.width > tolerance && $0.height > tolerance }
    }

    /// Every rectangle within `bounds` between the windows' edges that none of `taken` covers
    /// and that's more than a sliver.
    private static func emptyRectangles(in bounds: CGRect, around taken: [CGRect]) -> [CGRect] {
        let xs = edges(taken.flatMap { [$0.minX, $0.maxX] }, from: bounds.minX, to: bounds.maxX)
        let ys = edges(taken.flatMap { [$0.minY, $0.maxY] }, from: bounds.minY, to: bounds.maxY)
        var empty: [CGRect] = []
        for i in xs.indices {
            for j in xs.indices where j > i {
                for k in ys.indices {
                    for l in ys.indices where l > k {
                        let r = CGRect(x: xs[i], y: ys[k], width: xs[j] - xs[i], height: ys[l] - ys[k])
                        guard r.width >= minimumSide, r.height >= minimumSide,
                              !taken.contains(where: { overlaps($0, r) }) else { continue }
                        empty.append(r)
                    }
                }
            }
        }
        return empty
    }

    /// The bounds' edges and the windows' within them, each once (edges this close are one).
    private static func edges(_ values: [CGFloat], from low: CGFloat, to high: CGFloat) -> [CGFloat] {
        var result: [CGFloat] = []
        for v in ([low, high] + values.map { min(max($0, low), high) }).sorted() where result.last.map({ v - $0 > tolerance }) ?? true {
            result.append(v)
        }
        if let last = result.last, last < high { result[result.count - 1] = high }
        return result
    }

    /// The rectangles not inside another one.
    private static func maximal(_ rects: [CGRect]) -> [CGRect] {
        rects.filter { r in !rects.contains { $0 != r && contains($0, r) } }
    }

    /// Touching the last window first, then the biggest, then from the top left.
    private static func largestFirst(_ rects: [CGRect], beside last: CGRect) -> [CGRect] {
        rects.sorted { a, b in
            let (ta, tb) = (touches(a, last), touches(b, last))
            if ta != tb { return ta }
            if abs(area(a) - area(b)) > tolerance { return area(a) > area(b) }
            return (a.minY, a.minX) < (b.minY, b.minX)
        }
    }

    /// The widest runs of the display, side to side, that are free from top to bottom.
    private static func freeColumns(_ taken: [CGRect]) -> [CGRect] {
        let xs = edges(taken.flatMap { [$0.minX, $0.maxX] }, from: 0, to: 1)
        var spans: [CGRect] = []
        for (a, b) in zip(xs, xs.dropFirst()) {
            let strip = CGRect(x: a, y: 0, width: b - a, height: 1)
            guard !taken.contains(where: { overlaps($0, strip) }) else { continue }
            if let previous = spans.last, abs(previous.maxX - a) < tolerance {
                spans[spans.count - 1] = previous.union(strip)
            } else {
                spans.append(strip)
            }
        }
        return spans.filter { $0.width >= minimumSide }
    }

    /// How far a column is from the last window, side to side.
    private static func gap(_ r: CGRect, _ last: CGRect) -> CGFloat {
        max(r.minX - last.maxX, last.minX - r.maxX, 0)
    }

    /// A free column's smaller sizes: a ⅔ splits into its ⅓s, the one beside the last window
    /// first; a column half the display's width or narrower into its top and bottom halves.
    private static func smaller(_ span: CGRect, beside last: CGRect) -> [CGRect] {
        let near = { (a: CGFloat, b: CGFloat) in abs(a - b) < 0.04 }
        if near(span.width, 2.0 / 3) {
            let half = span.width / 2
            let thirds = [CGRect(x: span.minX, y: 0, width: half, height: 1), CGRect(x: span.minX + half, y: 0, width: half, height: 1)]
            return thirds.sorted { gap($0, last) < gap($1, last) }
        }
        guard span.width <= 0.5 + 0.04 else { return [] }
        return [CGRect(x: span.minX, y: 0, width: span.width, height: 0.5), CGRect(x: span.minX, y: 0.5, width: span.width, height: 0.5)]
    }

    /// Whether `r` lies within `rects` together, near enough: points spread over it.
    private static func covered(_ r: CGRect, by rects: [CGRect]) -> Bool {
        let steps = 8
        for i in 0...steps {
            for j in 0...steps {
                let p = CGPoint(x: r.minX + 0.02 + (r.width - 0.04) * CGFloat(i) / CGFloat(steps),
                                y: r.minY + 0.02 + (r.height - 0.04) * CGFloat(j) / CGFloat(steps))
                if !rects.contains(where: { $0.insetBy(dx: -tolerance, dy: -tolerance).contains(p) }) { return false }
            }
        }
        return true
    }

    private static func touches(_ r: CGRect, _ other: CGRect) -> Bool {
        let sideBySide = (abs(r.minX - other.maxX) < tolerance || abs(r.maxX - other.minX) < tolerance)
            && min(r.maxY, other.maxY) - max(r.minY, other.minY) > tolerance
        let stacked = (abs(r.minY - other.maxY) < tolerance || abs(r.maxY - other.minY) < tolerance)
            && min(r.maxX, other.maxX) - max(r.minX, other.minX) > tolerance
        return sideBySide || stacked
    }

    private static func contains(_ outer: CGRect, _ inner: CGRect) -> Bool {
        outer.minX <= inner.minX + tolerance && outer.minY <= inner.minY + tolerance
            && outer.maxX >= inner.maxX - tolerance && outer.maxY >= inner.maxY - tolerance
    }

    static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance
            && abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
    }

    private static func area(_ r: CGRect) -> CGFloat { r.width * r.height }
}

/// A window in a snap assist run: the one it started from, or one placed beside it.
public struct AssistMember: Equatable, Sendable {
    public var pick: ComposerPick
    /// Nil while its app is still opening a window.
    public var window: WindowID?
    /// Where it is, as fractions of the display's visible area, origin top left: where it
    /// landed, which an app with a minimum size can make bigger than its space.
    public var frame: CGRect
    /// Where an open window was before the assist moved it (Accessibility coordinates), for
    /// undo. Nil for the window the run started from and windows it opened.
    public var previous: CGRect?
    /// Tells apart the windows being opened, so one that comes after it was undone or the run
    /// ended isn't moved.
    public var token: Int

    public var isOpening: Bool { window == nil }

    public init(pick: ComposerPick, window: WindowID?, frame: CGRect, previous: CGRect? = nil, token: Int = 0) {
        self.pick = pick
        self.window = window
        self.frame = frame
        self.previous = previous
        self.token = token
    }
}

public enum AssistEffect: Equatable, Sendable {
    case show
    case hide
    case redraw
    case search(String)
    /// Suggest windows for the selected space, before anything is typed.
    case suggest
    case clearSearch
    /// A row was chosen for the selected space: the owner works out what it is and calls `place`.
    case pick(WindowID)
    /// Move an open window to a unit frame; the owner reports where it landed with `landed`.
    case move(WindowID, to: CGRect)
    /// Open the app for `token`; the owner calls `opened` with its new window, or `openFailed`.
    case open(ComposerPick, token: Int)
    /// Stop waiting for `token`'s window: it mustn't be moved when it comes.
    case stopOpening(token: Int)
    /// Put an open window back where it was (Accessibility coordinates).
    case putBack(WindowID, to: CGRect)
    /// Save these as a workspace, front to back as placed (the last placed in front).
    case save([AssistMember])
    /// The run has ended (its display filled, or ⌘ return placed a window and saves): the
    /// overlay goes and the keys are the user's again, while its last windows land or open.
    case conclude
    /// Give this window the keyboard: the last one placed, once the run ended by filling.
    case focus(WindowID)
    /// There's no room beside the window: nothing opened.
    case noRoom
    /// Nothing placed yet to undo.
    case nothingToUndo
    /// Saving waits for these apps' windows.
    case stillOpening([String])
}

/// The snap assist run: the windows placed so far, the spaces left, and the search
/// that fills the selected one.
public struct AssistState: Sendable {
    public private(set) var isActive = false
    /// The window the run started from first, then each one placed, in order.
    public private(set) var members: [AssistMember] = []
    /// The spaces left beside the members, best first.
    public private(set) var regions: [CGRect] = []
    public private(set) var regionIndex = 0
    /// The search's rows, or the suggestions.
    public private(set) var items: [WindowID] = []
    public private(set) var selectedIndex: Int?
    public private(set) var query = ""
    /// The Show More Windows row was chosen for this query: every matching window is listed.
    public private(set) var showsAllWindows = false
    /// The query the current rows are for.
    private var resultsQuery = ""
    /// The run has ended but its last windows are still landing or opening: nothing
    /// shows and no keys are taken. Once they're in place, it saves if ⌘ return asked, and the
    /// last one gets the keyboard.
    public private(set) var isFinishing = false
    private var savesWhenFinished = false
    /// ⌘ return chose the row: placing it saves the run.
    private var savesOnPlace = false
    /// Windows moved but not reported landed yet.
    private var inFlight: Set<WindowID> = []
    private var nextToken = 1

    public init() {}

    /// The space the next window goes in, or nil when there's no room left.
    public var region: CGRect? { regions.indices.contains(regionIndex) ? regions[regionIndex] : nil }
    public var selectedID: WindowID? { selectedIndex.flatMap { items.indices.contains($0) ? items[$0] : nil } }
    /// The window the snap keys act on: the last one placed that's open.
    public var lastWindow: WindowID? { members.last(where: { !$0.isOpening })?.window }
    /// The windows in the run, which the search leaves out.
    public var memberWindows: Set<WindowID> { Set(members.compactMap(\.window)) }

    /// Starts a run from the focused window at `frame`, when there's room beside it.
    public mutating func open(from pick: ComposerPick, window: WindowID, frame: CGRect) -> [AssistEffect] {
        reset()
        members = [AssistMember(pick: pick, window: window, frame: frame)]
        recompute()
        guard region != nil else {
            reset()
            return [.noRoom]
        }
        isActive = true
        return [.show, .clearSearch, .suggest]
    }

    /// Ends the run, leaving every window where it is; windows still opening stay unplaced.
    public mutating func dismiss() -> [AssistEffect] {
        guard isActive else { return [] }
        let stops = members.filter(\.isOpening).map { AssistEffect.stopOpening(token: $0.token) }
        reset()
        return stops + [.hide]
    }

    /// A key in the search: ▲ ▼ move, ⇥ ⇧⇥ choose another space, return fills it, esc clears
    /// the text and then ends the run, ⌘ return fills it and saves (with no row, saves what's
    /// placed), ⌘ Z undoes the last placed.
    public mutating func handleSearch(_ input: KeyInput) -> [AssistEffect] {
        guard isActive else { return [] }
        switch input {
        case .arrow(.up): return moveRow(-1)
        case .arrow(.down): return moveRow(1)
        case .tab(let backward):
            guard regions.count > 1 else { return [] }
            regionIndex = (regionIndex + (backward ? regions.count - 1 : 1)) % regions.count
            return query.isEmpty ? [.suggest] : [.redraw]
        case .enter: return choose(index: selectedIndex ?? -1)
        case .command(.enter):
            guard let index = selectedIndex, items.indices.contains(index) else { return save() }
            return choose(index: index, saving: true)
        case .command(.z): return undo()
        case .escape:
            guard query.isEmpty else {
                clearSearch()
                return [.clearSearch, .suggest]
            }
            return dismiss()
        default:
            return []
        }
    }

    public mutating func queryChanged(_ text: String) -> [AssistEffect] {
        guard isActive, text != query else { return [] }
        query = text
        showsAllWindows = false
        return text.isEmpty ? [.suggest] : [.search(text)]
    }

    /// The rows for the search, or the suggestions, without the windows already placed; the
    /// first is selected, or for the same search again, the row that was.
    public mutating func setResults(_ ids: [WindowID]) -> [AssistEffect] {
        guard isActive else { return [] }
        let placed = memberWindows
        let ids = ids.filter { !placed.contains($0) }
        selectedIndex = SearchGroup.selection(in: ids, was: query.isEmpty || query != resultsQuery ? nil : selectedIndex, of: items)
        resultsQuery = query
        items = ids
        return [.redraw]
    }

    /// A row chosen (return, or a click): fills the selected space with it, or the Show More
    /// Windows row lists the rest. `saving` (⌘ return) saves the run once it's placed, and ends it.
    public mutating func choose(index: Int, saving: Bool = false) -> [AssistEffect] {
        guard isActive, items.indices.contains(index) else { return [] }
        selectedIndex = index
        if SearchItemID.isMoreWindows(items[index]) {
            showsAllWindows = true
            return [.search(query)]
        }
        savesOnPlace = saving
        return [.pick(items[index])]
    }

    /// Fills the selected space with what a row turned out to be: an open window (`window`,
    /// now at `previous`), or an app to open a window of (`window` nil).
    public mutating func place(_ pick: ComposerPick, window: WindowID?, previous: CGRect?) -> [AssistEffect] {
        guard isActive, let region else { return [] }
        let token = nextToken
        nextToken += 1
        members.append(AssistMember(pick: pick, window: window, frame: region, previous: previous, token: token))
        clearSearch()
        recompute()
        let action: AssistEffect
        if let window {
            inFlight.insert(window)
            action = .move(window, to: region)
        } else {
            action = .open(pick, token: token)
        }
        let saving = savesOnPlace
        savesOnPlace = false
        // The display is full, or ⌘ return chose it: the run ends, and finishes once it's in place.
        guard saving || self.region == nil else { return [action, .clearSearch, .suggest] }
        conclude(saving: saving)
        return [action, .conclude]
    }

    /// A window the run moved has landed (nil: it couldn't be moved): the room beside it
    /// follows, and a run that has ended finishes once nothing is left to land.
    public mutating func moved(_ window: WindowID, landedAt frame: CGRect?) -> [AssistEffect] {
        inFlight.remove(window)
        if isFinishing {
            if let frame, let i = members.firstIndex(where: { $0.window == window }) { members[i].frame = frame }
            return finishIfSettled()
        }
        guard let frame else {
            // Couldn't move while active: free its space so the user can pick another window.
            guard isActive, let i = members.firstIndex(where: { $0.window == window }), i > 0 else { return [] }
            members.remove(at: i)
            recompute()
            return query.isEmpty ? [.suggest] : [.redraw]
        }
        return landed(window, at: frame)
    }

    /// Where a member's window landed after a move or a snap: the space beside it follows.
    public mutating func landed(_ window: WindowID, at frame: CGRect) -> [AssistEffect] {
        guard isActive, let i = members.firstIndex(where: { $0.window == window }) else { return [] }
        guard !AssistGeometry.same(members[i].frame, frame) else { return [] }
        members[i].frame = frame
        recompute()
        // A snap that leaves no room ends the run, as filling the last space does.
        if region == nil {
            conclude(saving: false)
            return [.conclude] + finishIfSettled()
        }
        return query.isEmpty ? [.suggest] : [.redraw]
    }

    /// The window an app opened for `token`: it goes to its space, unless it was undone or
    /// the run ended.
    public mutating func opened(token: Int, window: WindowID) -> [AssistEffect] {
        guard isActive || isFinishing, let i = members.firstIndex(where: { $0.token == token && $0.isOpening }) else { return [] }
        members[i].window = window
        inFlight.insert(window)
        return [.move(window, to: members[i].frame)] + (isActive ? [.redraw] : [])
    }

    /// The app for `token` didn't open a window in time: its space is free again. A run that
    /// has ended just ends, saving nothing: what was asked for isn't all there.
    public mutating func openFailed(token: Int) -> [AssistEffect] {
        if isFinishing, members.contains(where: { $0.token == token && $0.isOpening }) {
            let stops = members.filter { $0.isOpening && $0.token != token }.map { AssistEffect.stopOpening(token: $0.token) }
            reset()
            return stops + [.hide]
        }
        guard isActive, let i = members.firstIndex(where: { $0.token == token && $0.isOpening }) else { return [] }
        members.remove(at: i)
        recompute()
        return query.isEmpty ? [.suggest] : [.redraw]
    }

    // MARK: Private

    /// Takes back the last placed: an open window goes back where it was; a window still
    /// opening isn't placed; a window the run opened stays where it is (its app stays open).
    private mutating func undo() -> [AssistEffect] {
        guard members.count > 1, let last = members.popLast() else { return [.nothingToUndo] }
        if let window = last.window { inFlight.remove(window) }
        recompute()
        var effects: [AssistEffect] = []
        if last.isOpening {
            effects.append(.stopOpening(token: last.token))
        } else if let window = last.window, let previous = last.previous {
            effects.append(.putBack(window, to: previous))
        }
        return effects + (query.isEmpty ? [.suggest] : [.redraw])
    }

    /// Ends the run without letting go of its windows still landing or opening.
    private mutating func conclude(saving: Bool) {
        isActive = false
        isFinishing = true
        savesWhenFinished = saving
        regions = []
        regionIndex = 0
        clearSearch()
    }

    /// Once every window of an ended run is in place: the overlay goes for good, the last one
    /// placed gets the keyboard, and the run is saved if ⌘ return asked.
    private mutating func finishIfSettled() -> [AssistEffect] {
        guard isFinishing, inFlight.isEmpty, !members.contains(where: \.isOpening) else { return [] }
        let saved = Array(members.reversed()), saving = savesWhenFinished
        let last = members.last?.window
        reset()
        return [.hide] + (last.map { [.focus($0)] } ?? []) + (saving ? [.save(saved)] : [])
    }

    private mutating func save() -> [AssistEffect] {
        let opening = members.filter(\.isOpening).map(\.pick.appName)
        guard opening.isEmpty else { return [.stillOpening(opening)] }
        let saved = Array(members.reversed())
        reset()
        return [.hide, .save(saved)]
    }

    private mutating func recompute() {
        let current = region
        regions = AssistGeometry.regions(around: members.map(\.frame))
        // The same space stays selected while it's still there.
        regionIndex = current.flatMap { c in regions.firstIndex { AssistGeometry.same($0, c) } } ?? 0
    }

    private mutating func moveRow(_ step: Int) -> [AssistEffect] {
        guard let index = selectedIndex else { return [] }
        selectedIndex = min(max(index + step, 0), items.count - 1)
        return [.redraw]
    }

    private mutating func clearSearch() {
        query = ""
        showsAllWindows = false
        items = []
        selectedIndex = nil
    }

    private mutating func reset() {
        isActive = false
        isFinishing = false
        savesWhenFinished = false
        savesOnPlace = false
        inFlight = []
        members = []
        regions = []
        regionIndex = 0
        clearSearch()
    }
}
