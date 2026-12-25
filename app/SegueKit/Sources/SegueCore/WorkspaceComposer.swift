import CoreGraphics

// The composer works on ghosts and moves windows once, on save: moving real windows meanwhile
// would open apps midway and jump at their minimum sizes. Placement is free; layout templates
// were tried and taken out.

/// Where a key puts the selected ghost in the workspace composer: a half
/// against an edge, which pressing again narrows through ⅔ and ⅓ as the snap keys do,
/// a quarter, or the whole display.
public enum ComposerPlacement: Equatable, Sendable {
    case left, right, top, bottom, full, topLeft, topRight, bottomLeft, bottomRight

    /// The snap key's place, so ⌃⌘ H and the rest place the ghost as they'd place a window.
    public init(_ action: SnapAction) {
        self = switch action {
        case .left: .left
        case .right: .right
        case .full: .full
        case .topLeft: .topLeft
        case .topRight: .topRight
        case .bottomLeft: .bottomLeft
        case .bottomRight: .bottomRight
        }
    }

    var cycles: Bool { [.left, .right, .top, .bottom].contains(self) }
}

/// The workspace composer's sides of a ghost, for resizing by dragging an edge or a corner.
public struct ComposerEdges: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let left = ComposerEdges(rawValue: 1)
    public static let right = ComposerEdges(rawValue: 2)
    public static let top = ComposerEdges(rawValue: 4)
    public static let bottom = ComposerEdges(rawValue: 8)
    /// The whole ghost moves.
    public static let all: ComposerEdges = [.left, .right, .top, .bottom]
}

/// The composer's geometry, in fractions of the display's visible area, origin top left.
public enum ComposerGeometry {
    /// ⇧ and ⌥ with an arrow resize and move by a twelfth of the display, the grid dragging
    /// snaps to, so halves, thirds and quarters are all on it.
    public static let grid: CGFloat = 1.0 / 12
    /// How close a dragged edge comes to a grid line, a display edge or another ghost's edge
    /// before it snaps there.
    public static let snapDistance: CGFloat = 0.015
    static let tolerance: CGFloat = 0.002

    static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// The frame for `placement`. A half pressed again for a ghost already there becomes ⅔,
    /// then ⅓, then ½ again.
    public static func frame(for placement: ComposerPlacement, current: CGRect?) -> CGRect {
        guard placement.cycles else { return fixedFrame(placement) }
        let steps = Snap.cycle.indices.map { cycleFrame(placement, step: $0) }
        if let current, let i = steps.firstIndex(where: { same($0, current) }) {
            return steps[(i + 1) % steps.count]
        }
        return steps[0]
    }

    private static func cycleFrame(_ placement: ComposerPlacement, step: Int) -> CGRect {
        let size = Snap.cycle[step]
        return switch placement {
        case .left: CGRect(x: 0, y: 0, width: size, height: 1)
        case .right: CGRect(x: 1 - size, y: 0, width: size, height: 1)
        case .top: CGRect(x: 0, y: 0, width: 1, height: size)
        default: CGRect(x: 0, y: 1 - size, width: 1, height: size)
        }
    }

    private static func fixedFrame(_ placement: ComposerPlacement) -> CGRect {
        switch placement {
        case .topLeft: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        default: unit
        }
    }

    /// Where a new ghost goes: the left half of an empty display; otherwise the biggest of
    /// the usual places (halves, thirds, quarters) and the strips beside what's there that
    /// nothing covers, else the one least covered.
    public static func defaultFrame(existing: [CGRect]) -> CGRect {
        guard !existing.isEmpty else { return cycleFrame(.left, step: 0) }
        let third = Snap.cycle[2]
        var candidates: [CGRect] = [
            cycleFrame(.left, step: 0), cycleFrame(.right, step: 0),
            CGRect(x: 0, y: 0, width: third, height: 1), CGRect(x: third, y: 0, width: third, height: 1),
            CGRect(x: 1 - third, y: 0, width: third, height: 1),
            fixedFrame(.topLeft), fixedFrame(.topRight), fixedFrame(.bottomLeft), fixedFrame(.bottomRight),
            cycleFrame(.top, step: 0), cycleFrame(.bottom, step: 0),
        ]
        // The strips beside everything placed: what's left of a ⅔ is its third.
        let bounds = existing.reduce(existing[0]) { $0.union($1) }
        candidates += [
            CGRect(x: 0, y: 0, width: bounds.minX, height: 1), CGRect(x: bounds.maxX, y: 0, width: 1 - bounds.maxX, height: 1),
            CGRect(x: 0, y: 0, width: 1, height: bounds.minY), CGRect(x: 0, y: bounds.maxY, width: 1, height: 1 - bounds.maxY),
        ].filter { $0.width >= grid - tolerance && $0.height >= grid - tolerance }
        func covered(_ rect: CGRect) -> CGFloat {
            Visibility.unionArea(existing.map { $0.intersection(rect) }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 })
        }
        let free = candidates.filter { covered($0) < tolerance }
        if let best = free.max(by: { area($0) < area($1) - tolerance }) { return best }
        return candidates.min { area($0) - covered($0) > area($1) - covered($1) } ?? cycleFrame(.left, step: 0)
    }

    /// ⇧ and an arrow: → and ↓ make it a grid step wider or taller, ← and ↑ narrower or
    /// shorter. It grows away from a display edge it's against, and keeps that edge.
    public static func resize(_ frame: CGRect, _ direction: Direction) -> CGRect {
        var r = frame
        switch direction {
        case .left, .right:
            let width = clampLength(r.width + (direction == .right ? grid : -grid))
            if abs(r.maxX - 1) < tolerance && r.minX > tolerance { r.origin.x = 1 - width } else { r.origin.x = min(r.minX, 1 - width) }
            r.size.width = width
        case .up, .down:
            let height = clampLength(r.height + (direction == .down ? grid : -grid))
            if abs(r.maxY - 1) < tolerance && r.minY > tolerance { r.origin.y = 1 - height } else { r.origin.y = min(r.minY, 1 - height) }
            r.size.height = height
        }
        return r
    }

    /// ⌥ and an arrow: a grid step that way, staying on the display.
    public static func move(_ frame: CGRect, _ direction: Direction) -> CGRect {
        var r = frame
        switch direction {
        case .left: r.origin.x = max(0, r.minX - grid)
        case .right: r.origin.x = min(1 - r.width, r.minX + grid)
        case .up: r.origin.y = max(0, r.minY - grid)
        case .down: r.origin.y = min(1 - r.height, r.minY + grid)
        }
        return r
    }

    /// A dragged frame: each moving edge snaps to a grid line, a display edge or another
    /// ghost's edge within `snapDistance`; a moved ghost keeps its size and stays on the
    /// display. At least a grid step wide and tall.
    public static func snap(_ frame: CGRect, moving edges: ComposerEdges, others: [CGRect]) -> CGRect {
        let xs = others.flatMap { [$0.minX, $0.maxX] }
        let ys = others.flatMap { [$0.minY, $0.maxY] }
        func target(_ value: CGFloat, _ lines: [CGFloat]) -> CGFloat? {
            let gridLine = (value / grid).rounded() * grid
            return ([gridLine, 0, 1] + lines).filter { abs($0 - value) <= snapDistance }.min { abs($0 - value) < abs($1 - value) }
        }
        var r = frame.standardized
        if edges == .all {
            // Moving: whichever edge is nearer something pulls the whole ghost.
            let dx = [target(r.minX, xs).map { $0 - r.minX }, target(r.maxX, xs).map { $0 - r.maxX }]
                .compactMap { $0 }.min { abs($0) < abs($1) } ?? 0
            let dy = [target(r.minY, ys).map { $0 - r.minY }, target(r.maxY, ys).map { $0 - r.maxY }]
                .compactMap { $0 }.min { abs($0) < abs($1) } ?? 0
            r = r.offsetBy(dx: dx, dy: dy)
            r.size.width = min(r.width, 1)
            r.size.height = min(r.height, 1)
            r.origin.x = min(max(r.minX, 0), 1 - r.width)
            r.origin.y = min(max(r.minY, 0), 1 - r.height)
            return r
        }
        var minX = r.minX, maxX = r.maxX, minY = r.minY, maxY = r.maxY
        if edges.contains(.left) { minX = min(max(target(minX, xs) ?? minX, 0), maxX - grid) }
        if edges.contains(.right) { maxX = max(min(target(maxX, xs) ?? maxX, 1), minX + grid) }
        if edges.contains(.top) { minY = min(max(target(minY, ys) ?? minY, 0), maxY - grid) }
        if edges.contains(.bottom) { maxY = max(min(target(maxY, ys) ?? maxY, 1), minY + grid) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// "⅔ × 1": a size as the display's fractions, in twelfths at most.
    public static func sizeLabel(_ frame: CGRect) -> String {
        "\(fraction(frame.width)) × \(fraction(frame.height))"
    }

    static func fraction(_ value: CGFloat) -> String {
        let twelfths = Int((value * 12).rounded())
        guard abs(CGFloat(twelfths) / 12 - value) < 0.01 else { return "\(Int((value * 100).rounded()))%" }
        let named = [0: "0", 12: "1", 6: "½", 4: "⅓", 8: "⅔", 3: "¼", 9: "¾", 2: "⅙", 10: "⅚"]
        if let name = named[twelfths] { return name }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let d = gcd(twelfths, 12)
        return "\(twelfths / d)/\(12 / d)"
    }

    static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance
            && abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
    }

    private static func area(_ r: CGRect) -> CGFloat { r.width * r.height }

    private static func clampLength(_ length: CGFloat) -> CGFloat { min(max(length, grid), 1) }
}

/// What a ghost is: an open window, or an app, which gives the workspace one of its windows,
/// or opens one, when it comes back.
public struct ComposerPick: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case window(WindowID)
        case app
    }

    public var source: Source
    public var bundleID: String
    public var appPath: String
    public var appName: String
    /// The window's title; empty for an app, so its slot takes any of the app's windows.
    public var title: String

    public init(source: Source, bundleID: String, appPath: String, appName: String, title: String) {
        self.source = source
        self.bundleID = bundleID
        self.appPath = appPath
        self.appName = appName
        self.title = title
    }

    /// The workspace slot it makes at `unitFrame`: a window's slot keeps that window, found in
    /// the open `windows`; an app's takes any of its windows.
    public func slot(at unitFrame: CGRect, display: String, windows: [WindowInfo]) -> Workspace.Slot {
        let window: LiveWindow? = if case .window(let id) = source { LiveWindow(id, in: windows) } else { nil }
        return Workspace.Slot(bundleID: bundleID, appPath: appPath, appName: appName, title: title, unitFrame: unitFrame,
                              display: display, window: window)
    }
}

/// One window placed in the composer, before anything on screen moves.
public struct ComposerGhost: Equatable, Sendable {
    public var pick: ComposerPick
    /// Fractions of the display's visible area, origin top left.
    public var frame: CGRect
    /// When it was last added, placed or picked, for which is in front.
    var touched: Int

    public init(pick: ComposerPick, frame: CGRect, touched: Int = 0) {
        self.pick = pick
        self.frame = frame
        self.touched = touched
    }
}

/// A key in the composer while arranging (the search has its own keys).
public enum ComposerKey: Equatable, Sendable {
    /// A: find a window or app to add.
    case add
    /// An arrow, a quarter's letter (U I J K), F, or a snap key: where the selected ghost goes.
    case place(ComposerPlacement)
    /// ⇧ and an arrow.
    case resize(Direction)
    /// ⌥ and an arrow.
    case move(Direction)
    /// Tab, ⇧ Tab.
    case next(backward: Bool)
    /// A digit: the ghost with that number.
    case select(Int)
    /// delete: take the selected ghost off.
    case remove
    /// return or ⌘ return.
    case save
    case escape
}

public enum ComposerEffect: Equatable, Sendable {
    /// Show the composer over the display.
    case show
    case hide
    /// Draw again: a ghost, the selection, the search or its rows changed.
    case redraw
    /// The query changed; the app ranks windows and apps and calls `setResults`.
    case search(String)
    /// The search is empty: the app lists the open windows and calls `setResults`.
    case suggest
    case clearSearch
    /// The row was chosen: the app calls `add` with what it is.
    case pick(WindowID)
    /// Save the ghosts, front to back, as a new workspace and bring it back. The composer
    /// has closed.
    case save([ComposerGhost])
    /// Saving was asked for with nothing placed. The app says so; the composer stays open.
    case nothingToSave
}

/// The workspace composer: the display dimmed, and on it the windows of
/// a new workspace as ghosts, placed anywhere at any size. It opens on a search: choosing a
/// window or an app (open or not) adds its ghost in the biggest empty part of the display,
/// selected. The arrows put the selected ghost against that edge (again for ⅔, then ⅓), U I
/// J K in a quarter and F over the whole display, as the snap keys would; ⇧ arrows resize it
/// and ⌥ arrows move it a twelfth of the display; dragging moves it, or resizes it from an
/// edge. A adds another; Tab, ⇧ Tab or a digit selects one; delete takes it off. return
/// saves; nothing on screen moves until then. esc closes the search, and closes the composer
/// (asking first when something is placed).
public struct ComposerState: Sendable {
    public enum Step: Equatable, Sendable {
        case hidden
        /// Arranging the ghosts.
        case arranging
        /// The search is open to add one.
        case adding
    }

    public private(set) var step = Step.hidden
    /// In the order they were added; their numbers are their places here plus one.
    public private(set) var ghosts: [ComposerGhost] = []
    public private(set) var selected: Int?
    /// esc was pressed once with ghosts placed: a second esc closes, any other key keeps them.
    public private(set) var askingDiscard = false
    /// The search's rows: results, or the open windows while nothing is typed.
    public private(set) var items: [WindowID] = []
    public private(set) var selectedIndex: Int?
    public private(set) var query = ""
    /// The Show More Windows row was chosen for this query: every matching window is listed.
    public private(set) var showsAllWindows = false
    /// The query the current rows are for.
    private var resultsQuery = ""
    private var clock = 0

    public init() {}

    public var isActive: Bool { step != .hidden }
    public var selectedID: WindowID? { selectedIndex.flatMap { items.indices.contains($0) ? items[$0] : nil } }

    /// The ghosts front to back: the most recently added, placed or picked in front.
    public var frontToBack: [ComposerGhost] { ghosts.sorted { $0.touched > $1.touched } }

    /// The windows of the workspace, front to back.
    public static func slots(_ ghosts: [ComposerGhost], display: String, windows: [WindowInfo]) -> [Workspace.Slot] {
        ghosts.map { $0.pick.slot(at: $0.frame, display: display, windows: windows) }
    }

    /// Opens empty, on the search.
    public mutating func open() -> [ComposerEffect] {
        ghosts = []
        selected = nil
        askingDiscard = false
        step = .adding
        clearSearch()
        return [.show, .clearSearch, .suggest]
    }

    public mutating func dismiss() -> [ComposerEffect] {
        guard isActive else { return [] }
        step = .hidden
        return [.hide]
    }

    // MARK: Arranging

    public mutating func handle(_ key: ComposerKey) -> [ComposerEffect] {
        guard step == .arranging else { return [] }
        if askingDiscard {
            askingDiscard = false
            if key == .escape { return dismiss() }
            let effects = handle(key)
            return (isActive && !effects.contains(.redraw) ? [.redraw] : []) + effects
        }
        switch key {
        case .add:
            step = .adding
            clearSearch()
            return [.clearSearch, .suggest, .redraw]
        case .place(let placement):
            return updateSelected { ComposerGeometry.frame(for: placement, current: $0) }
        case .resize(let direction):
            return updateSelected { ComposerGeometry.resize($0, direction) }
        case .move(let direction):
            return updateSelected { ComposerGeometry.move($0, direction) }
        case .next(let backward):
            guard !ghosts.isEmpty else { return [] }
            let current = selected ?? (backward ? 0 : ghosts.count - 1)
            return select((current + (backward ? -1 : 1) + ghosts.count) % ghosts.count)
        case .select(let number):
            return select(number - 1)
        case .remove:
            guard let i = selected else { return [] }
            ghosts.remove(at: i)
            selected = ghosts.isEmpty ? nil : min(i, ghosts.count - 1)
            return [.redraw]
        case .save:
            return save()
        case .escape:
            guard !ghosts.isEmpty else { return dismiss() }
            askingDiscard = true
            return [.redraw]
        }
    }

    /// A ghost clicked: it's selected and comes to the front.
    public mutating func select(_ index: Int) -> [ComposerEffect] {
        guard step != .hidden, ghosts.indices.contains(index) else { return [] }
        askingDiscard = false
        selected = index
        touch(index)
        return [.redraw]
    }

    /// A ghost dragged to `frame` (moving it, or the `edges` resizing it): snapped to the
    /// grid, the display's edges and the other ghosts' edges.
    public mutating func drag(_ index: Int, to frame: CGRect, moving edges: ComposerEdges) -> [ComposerEffect] {
        guard step == .arranging, ghosts.indices.contains(index) else { return [] }
        askingDiscard = false
        let others = ghosts.indices.filter { $0 != index }.map { ghosts[$0].frame }
        ghosts[index].frame = ComposerGeometry.snap(frame, moving: edges, others: others)
        selected = index
        touch(index)
        return [.redraw]
    }

    /// A ghost let go at the display's left or right edge, or a snap key pressed: it goes where
    /// that key would put it.
    public mutating func place(_ index: Int, _ placement: ComposerPlacement) -> [ComposerEffect] {
        guard step == .arranging, ghosts.indices.contains(index) else { return [] }
        askingDiscard = false
        selected = index
        return updateSelected { ComposerGeometry.frame(for: placement, current: $0) }
    }

    // MARK: Adding

    /// A key in the search: ▲ ▼ move, return adds the selected row, esc clears the text, then
    /// closes the search (or the composer, with nothing placed). ⌘ return saves.
    public mutating func handleSearch(_ input: KeyInput) -> [ComposerEffect] {
        guard step == .adding else { return [] }
        switch input {
        case .arrow(.up): return moveRow(-1)
        case .arrow(.down): return moveRow(1)
        case .enter: return choose(index: selectedIndex ?? -1)
        case .command(.enter): return save()
        case .escape:
            if !query.isEmpty {
                clearSearch()
                return [.clearSearch, .suggest]
            }
            guard !ghosts.isEmpty else { return dismiss() }
            step = .arranging
            return [.redraw]
        default:
            return []
        }
    }

    public mutating func queryChanged(_ text: String) -> [ComposerEffect] {
        guard step == .adding, text != query else { return [] }
        query = text
        showsAllWindows = false
        return text.isEmpty ? [.suggest] : [.search(text)]
    }

    /// The rows for the search, or the suggestions; the first is selected, or for the same
    /// search again, the row that was.
    public mutating func setResults(_ ids: [WindowID]) -> [ComposerEffect] {
        guard step == .adding else { return [] }
        selectedIndex = SearchGroup.selection(in: ids, was: query.isEmpty || query != resultsQuery ? nil : selectedIndex, of: items)
        resultsQuery = query
        items = ids
        return [.redraw]
    }

    /// A row chosen (return, or a click): it's added, or the Show More Windows row lists the rest.
    public mutating func choose(index: Int) -> [ComposerEffect] {
        guard step == .adding, items.indices.contains(index) else { return [] }
        selectedIndex = index
        if SearchItemID.isMoreWindows(items[index]) {
            showsAllWindows = true
            return [.search(query)]
        }
        return [.pick(items[index])]
    }

    /// Adds what the chosen row is, in the biggest empty part of the display, selected and in
    /// front. A window that's already placed is selected instead; an app can be added again,
    /// a window each time.
    public mutating func add(_ pick: ComposerPick) -> [ComposerEffect] {
        guard step == .adding else { return [] }
        step = .arranging
        clearSearch()
        if case .window = pick.source, let i = ghosts.firstIndex(where: { $0.pick == pick }) {
            return [.clearSearch] + select(i)
        }
        ghosts.append(ComposerGhost(pick: pick, frame: ComposerGeometry.defaultFrame(existing: ghosts.map(\.frame))))
        selected = ghosts.count - 1
        touch(ghosts.count - 1)
        return [.clearSearch, .redraw]
    }

    // MARK: Private

    private mutating func updateSelected(_ change: (CGRect) -> CGRect) -> [ComposerEffect] {
        guard let i = selected else { return [] }
        ghosts[i].frame = change(ghosts[i].frame)
        touch(i)
        return [.redraw]
    }

    private mutating func touch(_ index: Int) {
        clock += 1
        ghosts[index].touched = clock
    }

    private mutating func moveRow(_ step: Int) -> [ComposerEffect] {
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

    private mutating func save() -> [ComposerEffect] {
        guard !ghosts.isEmpty else { return [.nothingToSave] }
        let saved = frontToBack
        step = .hidden
        return [.hide, .save(saved)]
    }
}
