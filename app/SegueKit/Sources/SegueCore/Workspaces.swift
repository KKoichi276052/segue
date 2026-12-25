import CoreGraphics
import Foundation

/// An open window, as a workspace remembers the one a slot was saved from. Only for this run
/// of Segue: window IDs mean nothing after the app or the Mac restarts, so it's never written
/// to disk.
public struct LiveWindow: Hashable, Sendable {
    public var id: WindowID
    /// Its app's process, so a window of the app opened again never passes for it.
    public var pid: Int32

    public init(id: WindowID, pid: Int32) {
        self.id = id
        self.pid = pid
    }

    /// The window `id` among `windows`; nil when it isn't open.
    public init?(_ id: WindowID?, in windows: [WindowInfo]) {
        guard let window = windows.first(where: { $0.id == id }) else { return nil }
        self.init(id: window.id, pid: window.pid)
    }
}

/// A saved window layout, numbered 1–9.
public struct Workspace: Codable, Equatable, Sendable {
    /// One window position: the app, the window's title when saved, and where it was.
    public struct Slot: Codable, Equatable, Sendable {
        public var bundleID: String
        public var appPath: String
        public var appName: String
        public var title: String
        /// The frame as fractions of the display's visible area, so it fits another display.
        public var unitFrame: CGRect
        /// The display's name when saved; the main display stands in when it's gone.
        public var display: String
        /// The window it was saved from, while that window stays open. Nil for a slot that takes
        /// any window of its app, and for every slot read from disk.
        public var window: LiveWindow?

        // Without `window`, which is never saved.
        enum CodingKeys: String, CodingKey { case bundleID, appPath, appName, title, unitFrame, display }

        public init(bundleID: String, appPath: String, appName: String, title: String, unitFrame: CGRect, display: String,
                    window: LiveWindow? = nil) {
            self.bundleID = bundleID
            self.appPath = appPath
            self.appName = appName
            self.title = title
            self.unitFrame = unitFrame
            self.display = display
            self.window = window
        }
    }

    public var number: Int
    /// One layout per display it was saved on, the most recently saved first (owner
    /// 2026-11-03: "per display"). Never empty.
    /// Changes only when saved again: moving a window by hand doesn't update it.
    public private(set) var layouts: [Layout]
    /// When it was last brought back. Saving counts as use too, so the workspace switcher's
    /// order is the later of the two. Missing in files saved before 2026-11-02.
    public var usedAt: Date?

    /// One display's arrangement of the workspace.
    public struct Layout: Codable, Equatable, Sendable {
        /// Front to back when saved; the first is focused when it comes back.
        public var slots: [Slot]
        /// The display it was saved on. Size is missing in layouts from before per-display
        /// layouts, which only had the display's name.
        public var display: DisplayKey
        public var savedAt: Date

        public init(slots: [Slot], display: DisplayKey, savedAt: Date) {
            self.slots = slots
            self.display = display
            self.savedAt = savedAt
        }
    }

    public init(number: Int, slots: [Slot], savedAt: Date, usedAt: Date? = nil, display: DisplayKey? = nil) {
        self.number = number
        self.layouts = [Layout(slots: slots, display: display ?? DisplayKey(name: slots.first?.display ?? "", size: nil), savedAt: savedAt)]
        self.usedAt = usedAt
    }

    /// The most recently saved layout's windows, for what doesn't depend on a display: names
    /// in menus and pills.
    public var slots: [Slot] { layouts[0].slots }
    /// When a layout was last saved.
    public var savedAt: Date { layouts.map(\.savedAt).max() ?? layouts[0].savedAt }

    /// The layout for `display`: the one saved on it, else the most recently saved, which is
    /// then fitted to it (`exact` false).
    public func layout(for display: DisplayKey) -> (layout: Layout, exact: Bool) {
        if let i = DisplayKey.best(display, among: layouts.map(\.display)) { return (layouts[i], true) }
        return (layouts[0], false)
    }

    /// The workspace with only the layout for `display`, so `slots` are what comes back there.
    public func narrowed(to display: DisplayKey) -> (workspace: Workspace, exact: Bool) {
        let (layout, exact) = layout(for: display)
        var copy = self
        copy.layouts = [layout]
        return (copy, exact)
    }

    /// Saves `slots` as the layout for `display`, replacing the one saved there.
    public mutating func save(_ slots: [Slot], on display: DisplayKey, at date: Date) {
        if let i = DisplayKey.best(display, among: layouts.map(\.display)) { layouts.remove(at: i) }
        layouts.insert(Layout(slots: slots, display: display, savedAt: date), at: 0)
    }

    /// The windows among `matches` (by slot) that have the very title they were saved with, for
    /// slots that don't know theirs, as after Segue restarts, or whose own is gone: worth
    /// remembering, since a title can change later.
    public func recognized(_ matches: [Int: WindowID], in windows: [WindowInfo]) -> [Int: LiveWindow] {
        matches.reduce(into: [:]) { result, match in
            let slot = slots[match.key]
            guard !slot.title.isEmpty,
                  let window = windows.first(where: { $0.id == match.value }), window.title == slot.title else { return }
            let live = LiveWindow(id: window.id, pid: window.pid)
            if slot.window != live { result[match.key] = live }
        }
    }

    /// The open windows its slots were saved from, on every display.
    var liveWindows: Set<LiveWindow> { Set(layouts.flatMap(\.slots).compactMap(\.window)) }

    mutating func keep(_ window: LiveWindow, for slot: Slot) {
        for i in layouts.indices {
            if let j = layouts[i].slots.firstIndex(of: slot) {
                layouts[i].slots[j].window = window
                return
            }
        }
    }

    /// Forgets which windows `closed` were; their slots go back to matching by title.
    mutating func forget(_ closed: Set<LiveWindow>) {
        for i in layouts.indices {
            for j in layouts[i].slots.indices where layouts[i].slots[j].window.map(closed.contains) == true {
                layouts[i].slots[j].window = nil
            }
        }
    }

    // The file keeps `slots` and `savedAt` of the most recent layout at the top too, so a
    // Segue from before per-display layouts still reads it (and keeps that one layout).
    enum CodingKeys: String, CodingKey { case number, slots, savedAt, usedAt, layouts }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = try c.decode(Int.self, forKey: .number)
        usedAt = try c.decodeIfPresent(Date.self, forKey: .usedAt)
        if let layouts = try c.decodeIfPresent([Layout].self, forKey: .layouts), !layouts.isEmpty {
            self.layouts = layouts
        } else {
            let slots = try c.decode([Slot].self, forKey: .slots)
            layouts = [Layout(slots: slots, display: DisplayKey(name: slots.first?.display ?? "", size: nil),
                              savedAt: try c.decode(Date.self, forKey: .savedAt))]
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(number, forKey: .number)
        try c.encode(layouts[0].slots, forKey: .slots)
        try c.encode(layouts[0].savedAt, forKey: .savedAt)
        try c.encodeIfPresent(usedAt, forKey: .usedAt)
        try c.encode(layouts, forKey: .layouts)
    }

    /// When it was last brought back or saved.
    public var lastUsed: Date { max(savedAt, usedAt ?? savedAt) }
}

/// A display, as workspaces tell displays apart: its name and its size in points.
public struct DisplayKey: Codable, Equatable, Sendable {
    public var name: String
    /// Nil in layouts saved before per-display layouts.
    public var size: CGSize?

    public init(name: String, size: CGSize?) {
        self.name = name
        self.size = size
    }

    /// Which of `saved` is `display`: the same name and size; else the same size (a second
    /// monitor of the same model, a renamed display); else, for a layout saved before sizes
    /// were kept, the same name.
    public static func best(_ display: DisplayKey, among saved: [DisplayKey]) -> Int? {
        saved.firstIndex { $0.size != nil && $0.name == display.name && $0.size == display.size }
            ?? saved.firstIndex { $0.size != nil && $0.size == display.size }
            ?? saved.firstIndex { $0.size == nil && !$0.name.isEmpty && $0.name == display.name }
    }
}

/// Where a workspace's windows go in its layout map.
public enum LayoutMap {
    /// Each unit frame (fractions of the display, origin top left) scaled to a map of `size`,
    /// clamped to the display and inset by `gap`, keeping at least 4 pt so a small window
    /// stays visible. Nil for a window that's entirely off the display. Same order as given.
    public static func rects(_ unitFrames: [CGRect], in size: CGSize, gap: CGFloat) -> [CGRect?] {
        unitFrames.map { unit in
            let clamped = unit.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return nil }
            // Whole points, then the gap, keeping at least 4 pt around the center.
            func span(_ from: CGFloat, _ to: CGFloat, _ length: CGFloat) -> (CGFloat, CGFloat) {
                let a = (from * length).rounded(), b = (to * length).rounded()
                let width = max(4, b - a - 2 * gap)
                return ((a + b - width) / 2, width)
            }
            let (x, width) = span(clamped.minX, clamped.maxX, size.width)
            let (y, height) = span(clamped.minY, clamped.maxY, size.height)
            return CGRect(x: x, y: y, width: width, height: height)
        }
    }

    /// For rects front to back, a part of each that nothing in front covers, for its icon and
    /// name. A rect that's covered whole is returned as it is.
    public static func visibleParts(_ rects: [CGRect]) -> [CGRect] {
        rects.indices.map { i in
            let part = rects[..<i].reduce(rects[i]) { clear($0, of: $1) }
            return part.isEmpty ? rects[i] : part
        }
    }

    /// The largest part of `rect` beside, above or below `cover`.
    public static func clear(_ rect: CGRect, of cover: CGRect) -> CGRect {
        let covered = rect.intersection(cover)
        guard !covered.isEmpty else { return rect }
        let parts = [
            CGRect(x: rect.minX, y: rect.minY, width: covered.minX - rect.minX, height: rect.height),
            CGRect(x: covered.maxX, y: rect.minY, width: rect.maxX - covered.maxX, height: rect.height),
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: covered.minY - rect.minY),
            CGRect(x: rect.minX, y: covered.maxY, width: rect.width, height: rect.maxY - covered.maxY),
        ]
        return parts.max { $0.width * $0.height < $1.width * $1.height } ?? rect
    }

    /// For each workspace with the same apps as another, the window whose title tells it apart:
    /// the first that none of the others has, else the first that one of them hasn't. Nil when
    /// its apps already tell, or nothing does.
    public static func tellingWindows(_ workspaces: [[(title: String, app: String)]]) -> [Int?] {
        let apps = workspaces.map { $0.map(\.app).sorted() }
        return workspaces.indices.map { i in
            let others = workspaces.indices.filter { $0 != i && apps[$0] == apps[i] }
                .map { j in Set(workspaces[j].map(\.title)) }
            guard !others.isEmpty else { return nil }
            func first(where tells: (String) -> Bool) -> Int? {
                workspaces[i].firstIndex { !$0.title.isEmpty && tells($0.title) }
            }
            return first { title in others.allSatisfy { !$0.contains(title) } }
                ?? first { title in others.contains { !$0.contains(title) } }
        }
    }
}

/// Which display a window is on, for one-screen workspaces: the one
/// that holds its center. Frames and displays are in the same coordinates.
public enum DisplayPick {
    public static func display(of window: CGRect, among displays: [CGRect]) -> Int? {
        let center = CGPoint(x: window.midX, y: window.midY)
        return displays.firstIndex { $0.contains(center) }
    }
}

/// Which windows you can see, for saving: a window counts when at least
/// half of it isn't covered by the windows in front of it.
public enum Visibility {
    /// For frames front to back, the fraction of each frame that no frame in front covers.
    public static func uncoveredFractions(_ frames: [CGRect]) -> [Double] {
        frames.indices.map { i in
            let frame = frames[i].standardized
            let area = frame.width * frame.height
            guard area > 0 else { return 0 }
            let covers = frames[..<i].map { $0.intersection(frame) }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
            return Double(max(0, area - unionArea(covers)) / area)
        }
    }

    /// Which frames, front to back, are at least half uncovered.
    public static func visible(_ frames: [CGRect]) -> [Bool] {
        uncoveredFractions(frames).map { $0 >= 0.5 }
    }

    /// The area of the union of `rects`: sweep across sorted X edges and merge active Y spans
    /// in O(N^2) with no cell grid.
    static func unionArea(_ rects: [CGRect]) -> CGFloat {
        guard !rects.isEmpty else { return 0 }
        if rects.count == 1 {
            let r = rects[0].standardized
            return r.width * r.height
        }
        var xs: [CGFloat] = []
        xs.reserveCapacity(rects.count * 2)
        var byY: [CGRect] = []
        byY.reserveCapacity(rects.count)
        for rect in rects {
            let r = rect.standardized
            guard r.width > 0, r.height > 0 else { continue }
            xs.append(r.minX)
            xs.append(r.maxX)
            byY.append(r)
        }
        guard !byY.isEmpty else { return 0 }
        xs.sort()
        byY.sort { $0.minY < $1.minY }
        var total: CGFloat = 0
        for i in 0..<(xs.count - 1) {
            let x0 = xs[i], x1 = xs[i + 1]
            let dx = x1 - x0
            guard dx > 0 else { continue }
            var coveredY: CGFloat = 0
            var curMin: CGFloat = 0
            var curMax: CGFloat = 0
            var active = false
            for r in byY where r.minX <= x0 && r.maxX >= x1 {
                if !active {
                    curMin = r.minY
                    curMax = r.maxY
                    active = true
                } else if r.minY <= curMax {
                    if r.maxY > curMax { curMax = r.maxY }
                } else {
                    coveredY += curMax - curMin
                    curMin = r.minY
                    curMax = r.maxY
                }
            }
            if active { coveredY += curMax - curMin }
            total += dx * coveredY
        }
        return total
    }
}

public enum UnitFrame {
    public static func fraction(of frame: CGRect, in area: CGRect) -> CGRect {
        guard area.width > 0, area.height > 0 else { return .zero }
        return CGRect(x: (frame.minX - area.minX) / area.width, y: (frame.minY - area.minY) / area.height,
                      width: frame.width / area.width, height: frame.height / area.height)
    }

    public static func frame(_ unit: CGRect, in area: CGRect) -> CGRect {
        CGRect(x: (area.minX + unit.minX * area.width).rounded(), y: (area.minY + unit.minY * area.height).rounded(),
               width: (unit.width * area.width).rounded(), height: (unit.height * area.height).rounded())
    }
}

/// Finds each slot's window among the open ones. The window it was saved from comes first,
/// while that's still open, whatever its title says now. Then, within an app, the same title,
/// then a title sharing at least half its words (a changed unread count), as long as only one
/// window and one slot fit. With several, or none, among several windows, no window is given:
/// the user chooses (owner 2026-12-25). Each window fills one slot.
public enum SlotMatcher {
    /// A slot that several windows could fill.
    public struct Question: Equatable, Sendable {
        public var slot: Int
        /// The app's windows no other slot has, the likeliest first.
        public var candidates: [WindowID]
    }

    public struct Resolution: Equatable, Sendable {
        /// Slot index → window.
        public var matched: [Int: WindowID] = [:]
        public var questions: [Question] = []
        /// Slots for any window of an app with questions: they take what those leave.
        public var waiting: [Int] = []
    }

    /// `windows` most recently used first. `done` slots already have their windows, which
    /// aren't among `windows`.
    public static func resolve(_ slots: [Workspace.Slot], windows: [WindowInfo], except done: Set<Int> = []) -> Resolution {
        var result = Resolution()
        let open = slots.indices.filter { !done.contains($0) }
        var seen = Set<String>()
        for bundleID in open.map({ slots[$0].bundleID }) where seen.insert(bundleID).inserted {
            resolve(slots, open.filter { slots[$0].bundleID == bundleID }, windows.filter { $0.bundleID == bundleID }, into: &result)
        }
        result.questions.sort { $0.slot < $1.slot }
        return result
    }

    /// One app's slots and windows.
    private static func resolve(_ slots: [Workspace.Slot], _ indices: [Int], _ windows: [WindowInfo], into result: inout Resolution) {
        var left = indices, windows = windows
        func take(_ slot: Int, _ window: WindowInfo) {
            result.matched[slot] = window.id
            left.removeAll { $0 == slot }
            windows.removeAll { $0.id == window.id }
        }
        for i in indices {
            guard let live = slots[i].window, let window = windows.first(where: { $0.id == live.id && $0.pid == live.pid }) else { continue }
            take(i, window)
        }
        // A window that alone fits a slot, and fits no other slot as well. Each one taken can
        // leave another slot with a single window.
        func clearMatch() -> (Int, WindowInfo)? {
            for i in left {
                let likes = windows.map { likeness(slots[i].title, $0.title) }
                let fits = likes.contains(same) ? likes.indices.filter { likes[$0] == same } : likes.indices.filter { likes[$0] > 0 }
                guard fits.count == 1 else { continue }
                let window = windows[fits[0]]
                if !left.contains(where: { $0 != i && likeness(slots[$0].title, window.title) >= likes[fits[0]] }) { return (i, window) }
            }
            return nil
        }
        while let (i, window) = clearMatch() { take(i, window) }
        // One window left is the app's remaining window, and a slot without a title takes any.
        // With all of them on other desktops there's nothing to choose: none is moved.
        let named = left.filter { !slots[$0].title.isEmpty }
        guard !named.isEmpty, windows.count > 1, windows.contains(where: { $0.kind != .otherSpace }) else {
            result.matched.merge(guess(slots, left, windows)) { a, _ in a }
            return
        }
        for i in named {
            let ranked = windows.enumerated().sorted {
                (likeness(slots[i].title, $0.element.title), -$0.offset) > (likeness(slots[i].title, $1.element.title), -$1.offset)
            }
            result.questions.append(Question(slot: i, candidates: ranked.map(\.element.id)))
        }
        result.waiting += left.filter { slots[$0].title.isEmpty }
    }

    /// Slot index → window, guessing where `resolve` would ask: the likeliest title, then the
    /// most recently used.
    public static func match(_ slots: [Workspace.Slot], windows: [WindowInfo]) -> [Int: WindowID] {
        let sure = resolve(slots, windows: windows).matched
        let used = Set(sure.values)
        return sure.merging(guess(slots, slots.indices.filter { sure[$0] == nil }, windows.filter { !used.contains($0.id) })) { a, _ in a }
    }

    private static func guess(_ slots: [Workspace.Slot], _ indices: [Int], _ windows: [WindowInfo]) -> [Int: WindowID] {
        var pairs: [(slot: Int, window: Int, score: Int)] = []
        for i in indices {
            for (j, window) in windows.enumerated() where window.bundleID == slots[i].bundleID {
                let like = likeness(slots[i].title, window.title)
                pairs.append((i, j, like == same ? 2 : like > 0 ? 1 : 0))
            }
        }
        pairs.sort { ($0.score, -$0.window, -$0.slot) > ($1.score, -$1.window, -$1.slot) }
        var result: [Int: WindowID] = [:]
        var used = Set<Int>()
        for p in pairs where result[p.slot] == nil && !used.contains(p.window) {
            result[p.slot] = windows[p.window].id
            used.insert(p.window)
        }
        return result
    }

    /// Resolves slots against every window, then splits them: windows on this desktop (or
    /// minimized, or in a hidden app) are placed; a slot whose window is on another desktop is
    /// left alone rather than given another window of the app (owner 2026-11-02: one desktop
    /// is assumed). `elsewhere` lists those slots' indices in order; `taken` has every window
    /// that's a slot's, on whichever desktop.
    public static func plan(_ slots: [Workspace.Slot], windows: [WindowInfo], except done: Set<Int> = [])
        -> (place: [Int: WindowID], elsewhere: [Int], taken: Set<WindowID>, questions: [Question]) {
        let resolution = resolve(slots, windows: windows, except: done)
        let away = Set(windows.filter { $0.kind == .otherSpace }.map(\.id))
        return (resolution.matched.filter { !away.contains($0.value) },
                resolution.matched.filter { away.contains($0.value) }.keys.sorted(),
                Set(resolution.matched.values), resolution.questions)
    }

    private static let same = 2.0

    /// How alike two titles are: `same`, else the share of the saved title's words the current
    /// one has when that's at least half, else 0.
    private static func likeness(_ saved: String, _ current: String) -> Double {
        if !saved.isEmpty, saved == current { return same }
        let a = words(saved), b = words(current)
        guard !a.isEmpty else { return 0 }
        let share = Double(a.intersection(b).count) / Double(a.count)
        return share >= 0.5 ? share : 0
    }

    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 1 })
    }
}

/// The saved workspaces, as one JSON file.
public struct WorkspaceStore: Sendable {
    public let url: URL
    public private(set) var workspaces: [Int: Workspace] = [:]

    public init(url: URL) {
        self.url = url
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let list = try? decoder.decode([Workspace].self, from: data) {
            workspaces = Dictionary(list.map { ($0.number, $0) }, uniquingKeysWith: { _, b in b })
        }
    }

    public var numbers: Set<Int> { Set(workspaces.keys) }

    /// The lowest number from 1 to 9 that isn't saved; nil when all nine are.
    public var nextFreeNumber: Int? { (1...9).first { workspaces[$0] == nil } }

    /// Saved workspace numbers, most recently used first (brought back or saved).
    public var recentFirst: [Int] { Self.recentFirst(Array(workspaces.values)) }

    static func recentFirst(_ list: [Workspace]) -> [Int] {
        list.sorted { ($0.lastUsed, -$0.number) > ($1.lastUsed, -$1.number) }.map(\.number)
    }

    public mutating func set(_ workspace: Workspace) {
        workspaces[workspace.number] = workspace
    }

    /// Removes workspace N, leaving its number free. Returns what was removed.
    @discardableResult
    public mutating func remove(_ number: Int) -> Workspace? {
        workspaces.removeValue(forKey: number)
    }

    /// Gives workspace `from` the number `to` (reorder). A workspace already at `to`
    /// takes `from` in exchange. Each keeps its windows and when it was last used. Returns
    /// whether anything changed.
    @discardableResult
    public mutating func renumber(_ from: Int, to: Int) -> Bool {
        guard from != to, (1...9).contains(to), var moving = workspaces[from] else { return false }
        var other = workspaces[to]
        moving.number = to
        other?.number = from
        workspaces[to] = moving
        workspaces[from] = other
        return true
    }

    /// Forgets the windows slots were saved from that have closed, or whose app has quit.
    /// `windows` are the open ones. A window can be missing from them for a moment, while its app
    /// answers mid-change or it goes in or out of full screen, so one that `existing` (every
    /// window there is, on screen or not) still has is kept.
    /// Returns whether any was forgotten.
    @discardableResult
    public mutating func forgetClosedWindows(_ windows: [WindowInfo], existing: () -> [ServerWindow]) -> Bool {
        let open = Set(windows.map { LiveWindow(id: $0.id, pid: $0.pid) })
        var closed = workspaces.values.reduce(into: Set()) { $0.formUnion($1.liveWindows) }.subtracting(open)
        guard !closed.isEmpty else { return false }
        closed.subtract(existing().map { LiveWindow(id: $0.id, pid: $0.pid) })
        guard !closed.isEmpty else { return false }
        for n in workspaces.keys { workspaces[n]?.forget(closed) }
        return true
    }

    /// Keeps the window chosen for a slot of workspace N, for the rest of this run of Segue.
    /// Nothing happens when the workspace was saved again or deleted since.
    public mutating func keep(_ window: LiveWindow, for slot: Workspace.Slot, inWorkspace number: Int) {
        workspaces[number]?.keep(window, for: slot)
    }

    /// Records that workspace N was brought back.
    public mutating func markUsed(_ number: Int, at date: Date) {
        workspaces[number]?.usedAt = date
    }

    public func save() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(workspaces.values.sorted { $0.number < $1.number }).write(to: url, options: .atomic)
    }
}

/// Makes a brought-back layout fit when a window wouldn't shrink to its frame: an app
/// with a minimum size (T3 Code) can't take a half of a laptop display that was a half of a
/// bigger one. The window keeps the display edge it was against, and the windows beside it
/// give way, so the two still meet instead of overlapping or running off the display. Several
/// such windows keep their sizes and move along instead. They overlap only when the display
/// has no room for all of them, or when they were saved overlapping.
public enum LayoutFit {
    /// Edges this close count as touching (rounding, gaps).
    static let touching: CGFloat = 12

    /// `wanted` are the frames set, `actual` what the windows took, in the same order; both in
    /// `area`'s coordinates (y down). Returns the frames to set; unchanged ones are as wanted.
    public static func adjust(wanted: [CGRect], actual: [CGRect], area: CGRect) -> [CGRect] {
        arrange(wanted, minimums: refused(asked: wanted, took: actual), area: area)
    }

    /// The frames to set once more, when a window that gave way in `fitted` turned out to have a
    /// minimum of its own and now overlaps one it was saved clear of, or runs off the display.
    /// `actual` is what the windows took of `fitted`. Nil when neither happened, or no layout keeps
    /// every minimum seen, leaves each window some room, and stays apart and on the display.
    public static func correction(wanted: [CGRect], fitted: [CGRect], actual: [CGRect], area: CGRect) -> [CGRect]? {
        let revealed = refused(asked: fitted, took: actual)
        // One saved partly off the display may stay there.
        func isOnDisplay(_ frame: CGRect, _ i: Int, within tolerance: CGFloat) -> Bool {
            area.union(wanted[i]).insetBy(dx: -tolerance, dy: -tolerance).contains(frame)
        }
        guard overlaps(actual, savedAs: wanted).contains(where: { revealed[$0] != .zero || revealed[$1] != .zero })
            || actual.indices.contains(where: { revealed[$0] != .zero && !isOnDisplay(actual[$0], $0, within: touching) })
        else { return nil }
        // With the minimums `fitted` was made around.
        let minimums = zip(revealed, refused(asked: wanted, took: fitted)).map {
            CGSize(width: max($0.width, $1.width), height: max($0.height, $1.height))
        }
        let corrected = arrange(wanted, minimums: minimums, area: area)
        let works = overlaps(corrected, savedAs: wanted).isEmpty && corrected.indices.allSatisfy { i in
            let frame = corrected[i]
            return minimums[i].width - frame.width <= touching && minimums[i].height - frame.height <= touching
                && min(frame.width, frame.height) > touching
                && isOnDisplay(frame, i, within: 1)
        }
        return works ? corrected : nil
    }

    /// The sizes windows took instead of a smaller one asked of them; zero where they didn't.
    /// A terminal rounding to whole character cells is a few points off; that isn't refusing.
    private static func refused(asked: [CGRect], took: [CGRect]) -> [CGSize] {
        zip(asked, took).map { asked, took in
            CGSize(width: took.width - asked.width > touching ? took.width : 0,
                   height: took.height - asked.height > touching ? took.height : 0)
        }
    }

    /// The pairs of windows that overlap in `frames` and didn't as saved.
    private static func overlaps(_ frames: [CGRect], savedAs wanted: [CGRect]) -> [(Int, Int)] {
        func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
            let shared = a.intersection(b)
            return min(shared.width, shared.height) > touching
        }
        return frames.indices.flatMap { i in
            frames.indices.filter { $0 > i && overlap(frames[i], frames[$0]) && !overlap(wanted[i], wanted[$0]) }.map { (i, $0) }
        }
    }

    private static func arrange(_ wanted: [CGRect], minimums: [CGSize], area: CGRect) -> [CGRect] {
        func fitted(_ axes: [Axis]) -> [CGRect] {
            var result = wanted
            for axis in axes { fit(&result, wanted: wanted, minimums: minimums, area: area, axis: axis) }
            return result
        }
        let widthsFirst = fitted([.horizontal, .vertical])
        guard !overlaps(widthsFirst, savedAs: wanted).isEmpty else { return widthsFirst }
        // Windows that don't fit beside each other may not need to, once one of them is shorter.
        let heightsFirst = fitted([.vertical, .horizontal])
        return overlaps(heightsFirst, savedAs: wanted).isEmpty ? heightsFirst : widthsFirst
    }

    enum Axis { case horizontal, vertical }

    private static func fit(_ result: inout [CGRect], wanted: [CGRect], minimums: [CGSize], area: CGRect, axis: Axis) {
        // Along the axis: start and length; across it: the span, to tell side by side.
        func start(_ r: CGRect) -> CGFloat { axis == .horizontal ? r.minX : r.minY }
        func end(_ r: CGRect) -> CGFloat { axis == .horizontal ? r.maxX : r.maxY }
        func length(_ r: CGRect) -> CGFloat { axis == .horizontal ? r.width : r.height }
        func across(_ r: CGRect) -> ClosedRange<CGFloat> { axis == .horizontal ? r.minY...r.maxY : r.minX...r.maxX }
        func set(_ i: Int, start s: CGFloat, length l: CGFloat) {
            if axis == .horizontal {
                result[i].origin.x = s
                result[i].size.width = l
            } else {
                result[i].origin.y = s
                result[i].size.height = l
            }
        }
        func sideBySide(_ a: CGRect, _ b: CGRect) -> Bool {
            let x = across(a), y = across(b)
            return min(x.upperBound, y.upperBound) - max(x.lowerBound, y.lowerBound) > touching
        }

        // The least each window gets: its minimum, or whatever is left.
        var least = minimums.map { axis == .horizontal ? $0.width : $0.height }
        let stubborn = wanted.indices.filter { least[$0] - length(wanted[$0]) > touching }
        guard !stubborn.isEmpty else { return }
        let order = wanted.indices.sorted { start(wanted[$0]) < start(wanted[$1]) }
        // The windows saved before each one and clear of it, and the ones after. Side by side as fitted
        // so far: one that grew wider can now be above or below a window that was diagonal to it.
        let before = wanted.indices.map { j in
            order.filter { i in
                start(wanted[i]) < start(wanted[j]) && end(wanted[i]) <= start(wanted[j]) + touching
                    && sideBySide(result[i], result[j])
            }
        }
        let after = wanted.indices.map { i in order.filter { before[$0].contains(i) } }

        var placed: Set<Int> = []
        // Where window `i` can be: past the ones before it, with room left for the ones after.
        func stretch(_ i: Int) -> (first: CGFloat, last: CGFloat) {
            var first = wanted.map { min(start(area), start($0)) }, last = wanted.map { max(end(area), end($0)) }
            for j in order {
                for k in before[j] { first[j] = max(first[j], placed.contains(k) ? end(result[k]) : first[k] + least[k]) }
            }
            for j in order.reversed() {
                for k in after[j] { last[j] = min(last[j], placed.contains(k) ? start(result[k]) : last[k] - least[k]) }
            }
            return (first[i], last[i])
        }
        // An even part of what the stubborn windows leave, for each of the others in a row.
        let share = wanted.indices.map { i in
            let (first, last) = stretch(i)
            let sharing = (before[i] + [i] + after[i]).filter { !stubborn.contains($0) }.count
            return max(0, min(length(wanted[i]), ((last - first) / CGFloat(max(1, sharing))).rounded(.down)))
        }

        let unfitted = result
        // Places every window, and returns the ones left without room that have a share to claim.
        func place() -> [Int] {
            result = unfitted
            placed = []
            var squeezed: [Int] = []
            for i in order where stubborn.contains(i) {
                let size = least[i], extra = size - length(wanted[i])
                let atStart = abs(start(wanted[i]) - start(area)) <= touching
                let atEnd = abs(end(wanted[i]) - end(area)) <= touching
                // Against the start edge it grows toward the end; against the end, back; else both ways.
                var s = start(wanted[i]) - (atStart ? 0 : atEnd ? extra : extra / 2)
                // Then it moves to where it can be. If the minimums don't all fit it stays put: moving
                // it would only cover the windows that did shrink.
                let (first, last) = stretch(i)
                if first <= last - size + touching { s = max(first, min(s, last - size)) }
                set(i, start: max(start(area), min(s, end(area) - size)), length: size)
                placed.insert(i)
            }
            for i in order where !stubborn.contains(i) {
                let (first, last) = stretch(i)
                var s = max(start(wanted[i]), first), e = min(end(wanted[i]), last)
                guard s > start(wanted[i]) || e < end(wanted[i]) else { continue }
                if e - s <= touching && least[i] < share[i] {
                    squeezed.append(i)
                    continue
                }
                if e - s < least[i] {
                    s = max(first, min(s, last - least[i]))
                    e = min(last, s + least[i])
                }
                // With no room at all it stays as wanted: covered in part, but not sent off the display.
                guard s < e else { continue }
                set(i, start: s, length: e - s)
                placed.insert(i)
            }
            return squeezed
        }
        var squeezed = place()
        while !squeezed.isEmpty {
            for i in squeezed { least[i] = share[i] }
            squeezed = place()
        }
    }
}
