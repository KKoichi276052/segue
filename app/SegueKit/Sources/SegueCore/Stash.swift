import CoreGraphics
import Foundation

/// Stashed windows: one window per screen edge, hidden
/// off screen and slid in from that edge with a hotkey, then slid out again. An edge is saved,
/// as a workspace is, so its key brings that app's window even after Segue restarts.
public enum StashEdge: String, CaseIterable, Codable, Sendable {
    case left, right, top, bottom

    /// ← → ↑ ↓, as the edge's key and card show it.
    public var arrow: String {
        switch self {
        case .left: "←"
        case .right: "→"
        case .top: "↑"
        case .bottom: "↓"
        }
    }
}

/// Where a stashed window shows, where its slide starts and ends, and where it waits while
/// hidden. Frames are in Accessibility coordinates (top-left origin, y down).
public enum StashGeometry {
    /// Where the window shows: its own size, no larger than the visible area, against `edge`,
    /// and otherwise where it was, kept inside the area.
    public static func shownFrame(_ frame: CGRect, edge: StashEdge, in area: CGRect) -> CGRect {
        let width = min(frame.width, area.width), height = min(frame.height, area.height)
        var x = min(max(frame.minX, area.minX), area.maxX - width)
        var y = min(max(frame.minY, area.minY), area.maxY - height)
        switch edge {
        case .left: x = area.minX
        case .right: x = area.maxX - width
        case .top: y = area.minY
        case .bottom: y = area.maxY - height
        }
        return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
    }

    /// The frame moved just past `edge` of the display, where a slide in starts and a slide
    /// out ends.
    public static func offEdgeFrame(_ frame: CGRect, edge: StashEdge, display: CGRect) -> CGRect {
        var moved = frame
        switch edge {
        case .left: moved.origin.x = display.minX - frame.width
        case .right: moved.origin.x = display.maxX
        case .top: moved.origin.y = display.minY - frame.height
        case .bottom: moved.origin.y = display.maxY
        }
        return moved
    }

    /// Where a hidden window's top-left corner goes: one point inside the display's bottom-right
    /// corner, so all but a sliver is off screen (AeroSpace's technique; macOS keeps windows
    /// from going wholly off screen). When another display lies beyond that corner, the bottom
    /// left instead, with the window's top-right corner one point inside. When displays lie
    /// beyond both (a wider one below), just past the right edge, then the left, with the
    /// window's bottom at the display's bottom, a one-point strip showing.
    public static func parkedOrigin(size: CGSize, display: CGRect, others: [CGRect]) -> CGPoint {
        let right = display.maxX - 1, left = display.minX - size.width + 1
        let candidates = [CGPoint(x: right, y: display.maxY - 1), CGPoint(x: left, y: display.maxY - 1),
                          CGPoint(x: right, y: display.maxY - size.height), CGPoint(x: left, y: display.maxY - size.height)]
        return candidates.first { origin in !others.contains { overlaps($0, CGRect(origin: origin, size: size)) } } ?? candidates[0]
    }

    /// Whether a window at `frame` is waiting where `parkedOrigin` puts windows, on any of
    /// `displays`: a window left there when Segue stopped. macOS pushes a window parked at the
    /// display's bottom up until some of it shows (to y 950 of 982, 2026-11-08), so only the
    /// one-point sliver's side must match; vertically the window may sit anywhere from the
    /// parked spot up to its bottom meeting the display's.
    public static func isParked(_ frame: CGRect, displays: [CGRect], tolerance: CGFloat = 1.5) -> Bool {
        displays.indices.contains { i in
            let display = displays[i]
            let others = displays.indices.filter { $0 != i }.map { displays[$0] }
            let origin = parkedOrigin(size: frame.size, display: display, others: others)
            return abs(frame.minX - origin.x) <= tolerance
                && frame.minY <= origin.y + tolerance && frame.maxY >= display.maxY - tolerance
        }
    }

    /// Where an app stashed with no window yet shows, as a fraction of the visible area: 40%
    /// of it, against the edge.
    public static func defaultUnitFrame(_ edge: StashEdge) -> CGRect {
        switch edge {
        case .left: CGRect(x: 0, y: 0, width: 0.4, height: 1)
        case .right: CGRect(x: 0.6, y: 0, width: 0.4, height: 1)
        case .top: CGRect(x: 0, y: 0, width: 1, height: 0.4)
        case .bottom: CGRect(x: 0, y: 0.6, width: 1, height: 0.4)
        }
    }

    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        return !i.isNull && i.width > 0 && i.height > 0
    }
}

/// The window on an edge, kept in a file so that when Segue starts again the same window goes
/// back on its edge (owner 2026-11-10). macOS keeps a window's number while its app runs; the
/// process ID makes sure it's still that app's.
public struct StashedWindow: Codable, Equatable, Sendable {
    public var windowID: UInt32
    public var pid: Int32
    /// Showing rather than waiting off screen.
    public var shown: Bool

    public init(windowID: UInt32, pid: Int32, shown: Bool) {
        self.windowID = windowID
        self.pid = pid
        self.shown = shown
    }
}

/// Which window is stashed on which edge, and what a hotkey press does.
public struct StashBoard: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        /// What the edge saves: the app, the window's title, and where it shows, as a fraction
        /// of its display's visible area. Kept in a file, so the edge outlives Segue.
        public var saved: Workspace.Slot
        /// The window on the edge now. Nil when none is: after a launch, or once it's closed;
        /// the key then finds or opens a window of the app.
        public var windowID: UInt32?
        public var pid: Int32
        /// Where it shows; updated when it's hidden, so moving or resizing it sticks.
        public var shownFrame: CGRect
        /// The display it belongs to, whole and visible area.
        public var display: CGRect
        public var area: CGRect
        public var isShown: Bool

        public var appName: String { saved.appName }

        public init(saved: Workspace.Slot, windowID: UInt32?, pid: Int32, shownFrame: CGRect, display: CGRect, area: CGRect, isShown: Bool) {
            self.saved = saved
            self.windowID = windowID
            self.pid = pid
            self.shownFrame = shownFrame
            self.display = display
            self.area = area
            self.isShown = isShown
        }

        /// A saved edge with no window on it yet.
        public init(saved: Workspace.Slot) {
            self.init(saved: saved, windowID: nil, pid: 0, shownFrame: .zero, display: .zero, area: .zero, isShown: false)
        }
    }

    public enum Command: Equatable, Sendable {
        /// Nothing on this edge yet: stash the focused window there.
        case stash(StashEdge)
        /// Saved, with no window on it: find or open one of its app's windows and slide it in.
        case summon(StashEdge)
        case show(StashEdge)
        case hide(StashEdge)
    }

    public private(set) var entries: [StashEdge: Entry] = [:]

    public init() {}

    /// Edges saved earlier, none with a window yet.
    public init(saved: [StashEdge: Workspace.Slot]) {
        entries = saved.mapValues { Entry(saved: $0) }
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// What to keep in the file.
    public var saved: [StashEdge: Workspace.Slot] { entries.mapValues(\.saved) }

    /// An edge's key: shows its window when hidden, hides it when shown, brings one when it
    /// has none, and stashes the focused window when the edge is empty.
    public func command(for edge: StashEdge) -> Command {
        guard let entry = entries[edge] else { return .stash(edge) }
        guard entry.windowID != nil else { return .summon(edge) }
        return entry.isShown ? .hide(edge) : .show(edge)
    }

    public func edge(of windowID: UInt32) -> StashEdge? {
        entries.first { $0.value.windowID == windowID }?.key
    }

    /// Puts `entry` on `edge`. A window already stashed on another edge moves: that edge is
    /// emptied and returned.
    @discardableResult
    public mutating func stash(_ entry: Entry, on edge: StashEdge) -> StashEdge? {
        let moved = entry.windowID.flatMap { self.edge(of: $0) }.flatMap { $0 == edge ? nil : $0 }
        if let moved { entries[moved] = nil }
        entries[edge] = entry
        return moved
    }

    /// Saves an app on `edge` with no window yet, in place of what was there: the edge's key
    /// then brings one.
    public mutating func save(_ saved: Workspace.Slot, on edge: StashEdge) {
        entries[edge] = Entry(saved: saved)
    }

    /// `frame` is where it was just showing, so moving or resizing it sticks, in the file too.
    public mutating func setShown(_ edge: StashEdge, _ shown: Bool, frame: CGRect? = nil) {
        guard var entry = entries[edge] else { return }
        entry.isShown = shown
        if let frame {
            entry.shownFrame = frame
            if entry.area.width > 0, entry.area.height > 0 { entry.saved.unitFrame = UnitFrame.fraction(of: frame, in: entry.area) }
        }
        entries[edge] = entry
    }

    /// Puts a window on a saved edge, hidden unless `isShown`: the one found or opened for it,
    /// or the one it had before Segue restarted.
    public mutating func attach(_ edge: StashEdge, windowID: UInt32, pid: Int32, shownFrame: CGRect, display: CGRect, area: CGRect,
                                isShown: Bool = false) {
        guard let saved = entries[edge]?.saved else { return }
        entries[edge] = Entry(saved: saved, windowID: windowID, pid: pid, shownFrame: shownFrame, display: display, area: area, isShown: isShown)
    }

    /// The window on each edge that has one, for the file.
    public var windows: [StashEdge: StashedWindow] {
        entries.compactMapValues { entry in entry.windowID.map { StashedWindow(windowID: $0, pid: entry.pid, shown: entry.isShown) } }
    }

    /// After Segue starts: the saved edges with no window whose window from last time (`last`)
    /// is still open, in the same process and app, not minimized, on this desktop (including
    /// one whose app stayed hidden after a crash). Anything else waits for the edge's key, as
    /// before.
    public func reattachable(_ last: [StashEdge: StashedWindow], among open: [WindowInfo]) -> [StashEdge: WindowInfo] {
        let taken = Set(entries.values.compactMap(\.windowID))
        var found: [StashEdge: WindowInfo] = [:]
        for edge in StashEdge.allCases {
            guard let window = last[edge], let entry = entries[edge], entry.windowID == nil, !taken.contains(window.windowID),
                  let info = open.first(where: { $0.id == window.windowID }), info.pid == window.pid,
                  info.kind == .onScreen || info.kind == .appHidden,
                  info.bundleID == nil || info.bundleID == entry.saved.bundleID,
                  !found.values.contains(where: { $0.id == info.id }) else { continue }
            found[edge] = info
        }
        return found
    }

    /// The edge keeps what it saves but loses its window (closed, or Segue quitting).
    public mutating func detach(_ edge: StashEdge) {
        guard let saved = entries[edge]?.saved else { return }
        entries[edge] = Entry(saved: saved)
    }

    public mutating func detachAll() {
        for edge in entries.keys { detach(edge) }
    }

    /// Moves what's on `from` to `edge`, in place of anything there, keeping its window hidden
    /// or showing. Where it shows is worked out again against the new edge, from where it
    /// showed; an edge with no window yet takes the new edge's default place.
    @discardableResult
    public mutating func move(_ from: StashEdge, to edge: StashEdge) -> Bool {
        guard from != edge, var entry = entries.removeValue(forKey: from) else { return false }
        if entry.area.width > 0, entry.area.height > 0 {
            entry.shownFrame = StashGeometry.shownFrame(entry.shownFrame, edge: edge, in: entry.area)
            entry.saved.unitFrame = UnitFrame.fraction(of: entry.shownFrame, in: entry.area)
        } else {
            entry.saved.unitFrame = StashGeometry.defaultUnitFrame(edge)
        }
        entries[edge] = entry
        return true
    }

    @discardableResult
    public mutating func remove(_ edge: StashEdge) -> Entry? {
        entries.removeValue(forKey: edge)
    }

    /// Moves an edge to `display`: where it shows is worked out again from the saved fraction
    /// of the visible area, so it's the same part of any display. False when it's already there.
    @discardableResult
    public mutating func move(_ edge: StashEdge, to display: CGRect, area: CGRect) -> Bool {
        guard var entry = entries[edge], entry.display != display || entry.area != area else { return false }
        entry.display = display
        entry.area = area
        entry.shownFrame = StashGeometry.shownFrame(UnitFrame.frame(entry.saved.unitFrame, in: area), edge: edge, in: area)
        entries[edge] = entry
        return true
    }

    /// After displays are plugged in, unplugged or rearranged: an edge with a window whose
    /// display is gone moves to the first of `displays` (the main one), so its hidden window
    /// waits on a display that's there. Returns the edges that moved.
    @discardableResult
    public mutating func fit(to displays: [(frame: CGRect, visible: CGRect)]) -> [StashEdge] {
        guard let main = displays.first else { return [] }
        return StashEdge.allCases.filter { edge in
            guard let entry = entries[edge], entry.windowID != nil else { return false }
            let target = displays.first { $0.frame == entry.display } ?? main
            return move(edge, to: target.frame, area: target.visible)
        }
    }

    /// The edges whose window is showing and belongs to another app than `pid`: when another
    /// app comes forward, they slide away.
    public func shownEdges(notOwnedBy pid: Int32) -> [StashEdge] {
        StashEdge.allCases.filter { entries[$0].map { $0.isShown && $0.pid != pid } ?? false }
    }

    /// The edges whose window is hidden and belongs to `pid`.
    public func hiddenEdges(ownedBy pid: Int32) -> [StashEdge] {
        StashEdge.allCases.filter { entries[$0].map { $0.windowID != nil && !$0.isShown && $0.pid == pid } ?? false }
    }

    /// Whether hiding `pid`'s application instead of parking its window off screen is safe:
    /// `edge` must hold a window of `pid`, and it must be the only open (non-minimized) window
    /// of `pid` on any desktop. Another open window — even stashed on another edge — keeps the
    /// app unhidden, since unhiding an app makes macOS clamp off-screen windows back onto screen.
    public func canHideApp(pid: Int32, hiding edge: StashEdge, among windows: [WindowInfo]) -> Bool {
        guard let hiding = entries[edge], hiding.pid == pid, let hidingID = hiding.windowID else { return false }
        return !windows.contains { $0.pid == pid && $0.kind != .minimized && $0.id != hidingID }
    }

    /// Whether `pid` shows anything on screen besides `window` that hiding the app would take
    /// away, such as a floating call panel. `onScreen` is the Window Server's on-screen list,
    /// since the inventory leaves panels out. Menu bar items and tooltips are too small to count.
    public static func showsAnotherWindow(pid: Int32, besides window: WindowID?, among onScreen: [ServerWindow]) -> Bool {
        onScreen.contains { $0.id != window && counts($0, of: pid) }
    }

    static func counts(_ window: ServerWindow, of pid: Int32) -> Bool {
        window.pid == pid && window.layer >= 0 && window.alpha > 0 && min(window.bounds.width, window.bounds.height) >= 40
    }
}

/// The saved edges, as one JSON file beside the workspaces, keyed by edge.
public enum StashStore {
    public static func load(_ url: URL) -> [StashEdge: Workspace.Slot] {
        loadMap(url)
    }

    public static func save(_ saved: [StashEdge: Workspace.Slot], to url: URL) throws {
        try saveMap(saved, to: url)
    }

    /// The edges' windows (`stash-windows.json`): only numbers, no titles.
    public static func loadWindows(_ url: URL) -> [StashEdge: StashedWindow] {
        loadMap(url)
    }

    public static func saveWindows(_ windows: [StashEdge: StashedWindow], to url: URL) throws {
        try saveMap(windows, to: url)
    }

    private static func loadMap<Value: Decodable>(_ url: URL) -> [StashEdge: Value] {
        guard let data = try? Data(contentsOf: url),
              let byName = try? JSONDecoder().decode([String: Value].self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: byName.compactMap { name, value in StashEdge(rawValue: name).map { ($0, value) } })
    }

    private static func saveMap<Value: Encodable>(_ map: [StashEdge: Value], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let byName = Dictionary(uniqueKeysWithValues: map.map { ($0.key.rawValue, $0.value) })
        try encoder.encode(byName).write(to: url, options: .atomic)
    }
}
