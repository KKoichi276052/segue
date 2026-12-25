import CoreGraphics
import Foundation
import Testing
@testable import SegueCore

/// Bugs fixed in listing, focusing, placing and stashing windows, each as a property of any input.
@Suite struct WindowRegressionProperties {
    // MARK: Listing and focusing

    /// A closed window its app keeps ordered out was listed as on another Space (2026-11-02). A
    /// window missing from its app's Accessibility list was dropped with nothing to say it
    /// should be read again (2026-11-03).
    @Test(arguments: Gen.seeds) func everyWindowIsListedOrReadAgainUnlessItsAppPutItAway(seed: UInt64) {
        var g = Gen(seed)
        var server: [ServerWindow] = [], ax: [AXWindowRecord] = []
        var orderedOut: Set<WindowID> = [], listed: [WindowID] = [], unmatched: [WindowID] = []
        for id in (1...WindowID(g.int(1...20))) {
            let pid = Int32(g.int(1...3))
            let bounds = g.frame(in: CGRect(x: 0, y: 0, width: 1512, height: 982))
            let state = g.pick(["matched", "mid-change", "put away", "other Space"])
            server.append(ServerWindow(id: id, pid: pid, ownerName: "App", title: g.word(), bounds: bounds,
                                       isOnScreen: state == "matched" || state == "mid-change"))
            switch state {
            case "matched":
                ax.append(AXWindowRecord(windowID: id, pid: pid, title: nil, frame: bounds, isMinimized: false))
                listed.append(id)
            case "mid-change": unmatched.append(id)
            case "put away": orderedOut.insert(id)
            default: listed.append(id)
            }
        }
        let result = WindowMerger.merge(server: server, ax: ax.shuffled(using: &g),
                                        apps: (1...3).map { AppRecord(pid: $0, name: "App", bundleID: nil) },
                                        axReadPIDs: [1, 2, 3], orderedOut: orderedOut, ownPID: 99)
        #expect(result.windows.map(\.id) == listed)
        #expect(result.unmatched == unmatched)
    }

    /// Focusing a window on another Space left the screen where it was (2026-10-29), and a route
    /// of no steps trapped (2026-12-05).
    @Test(arguments: Gen.seeds) func aSpaceRouteEndsWhereTheWindowIs(seed: UInt64) throws {
        var g = Gen(seed)
        var nextSpace: UInt64 = 1
        let displays = (0..<g.int(1...3)).map { i in
            let spaces = (0..<UInt64(g.int(1...6))).map { nextSpace + $0 }.shuffled(using: &g)
            nextSpace += UInt64(spaces.count)
            return SpaceRoute.Display(id: "\(i)", current: g.pick(spaces), spaces: spaces)
        }
        let window = g.pick(displays.flatMap(\.spaces))
        let route = SpaceRoute.compute(windowSpaces: [window], displays: displays)
        guard !displays.contains(where: { $0.current == window }) else {
            #expect(route == nil, "it's already showing")
            return
        }
        let found = try #require(route)
        let display = try #require(displays.first { $0.id == found.display })
        let start = try #require(display.spaces.firstIndex(of: display.current))
        #expect(found.steps != 0)
        #expect(display.spaces.indices.contains(start + found.steps) && display.spaces[start + found.steps] == window)
    }

    /// Only the closed window's display was looked at, so focus went to a window behind it there
    /// and not to the one used last (2026-12-06).
    @Test(arguments: Gen.seeds) func afterACloseTheFrontmostUsableWindowOnAnyDisplayGetsFocus(seed: UInt64) {
        var g = Gen(seed)
        let main = g.display(), other = g.neighbor(of: main.frame)
        var state = FocusAfterClose.State(frontmostPID: 1)
        var expected: WindowID?
        for id in 1...WindowID(g.int(1...10)) {
            let frame = g.frame(in: g.pick([main.visible, other.visible]))
            let reason = g.pick(["usable", "same app", "stashed", "helper", "minimized"])
            state.inFront.append(g.window(id, pid: reason == "same app" ? 1 : 2, frame: frame, minimized: reason == "minimized",
                                          accessible: reason != "helper"))
            if reason == "stashed" { state.excluded.insert(id) }
            if reason == "usable", expected == nil { expected = id }
        }
        let outcome = FocusAfterClose.decide(.init(id: 50, pid: 1, wasFullScreen: false), state)
        #expect(outcome == expected.map { .focus($0) } ?? .leave(.nothingBehind))
    }

    // MARK: Workspaces

    /// A workspace whose window was on another desktop took a different window of the same app
    /// (2026-11-02).
    @Test(arguments: Gen.seeds) func aSlotWhoseWindowIsOnAnotherDesktopIsLeftAlone(seed: UInt64) {
        var g = Gen(seed)
        let count = g.int(1...8)
        let saved = (1...count).map { g.window(WindowID($0), bundleID: "app\(g.int(1...2))", title: "\(g.word()) \($0)00", onScreen: g.bool()) }
        let slots = saved.map {
            Workspace.Slot(bundleID: $0.bundleID!, appPath: "", appName: "", title: $0.title, unitFrame: .zero, display: "")
        }
        // Windows opened since: the ones a slot was wrongly given.
        let opened = (0..<g.int(1...4)).map { g.window(WindowID(100 + $0), bundleID: "app\(g.int(1...2))", title: "\(g.word()) \($0)99") }
        let plan = SlotMatcher.plan(slots, windows: (saved + opened).shuffled(using: &g))
        for (slot, window) in saved.enumerated() {
            #expect(plan.place[slot] == (window.isOnScreen ? window.id : nil))
            #expect(plan.elsewhere.contains(slot) == !window.isOnScreen)
        }
    }

    /// A window that wouldn't shrink to its half overlapped its neighbor or ran off the display
    /// (2026-11-03), and one wider than the display was pushed off its start edge (2026-12-05).
    @Test(arguments: Gen.seeds) func aWindowThatWontShrinkNeitherOverlapsNorLeavesTheDisplay(seed: UInt64) {
        var g = Gen(seed)
        let area = g.display(at: CGPoint(x: g.points(-2000...2000), y: g.points(-2000...2000))).visible
        let sideBySide = g.bool(), length = sideBySide ? area.width : area.height
        let cut = (length * g.pick([1.0 / 3, 1.0 / 2, 2.0 / 3])).rounded()
        let (first, second) = area.divided(atDistance: cut, from: sideBySide ? .minXEdge : .minYEdge)
        let wanted = [first, second], stubborn = g.int(0...1)
        func size(_ r: CGRect) -> CGFloat { sideBySide ? r.width : r.height }
        func resized(to minimum: CGFloat) -> [CGRect] {
            var actual = wanted
            if sideBySide { actual[stubborn].size.width = minimum } else { actual[stubborn].size.height = minimum }
            return actual
        }

        let minimum = g.points(Int(size(wanted[stubborn])) + 13...Int(length) - 50)
        let fitted = LayoutFit.adjust(wanted: wanted, actual: resized(to: minimum), area: area)
        #expect(size(fitted[stubborn]) == minimum)
        #expect(fitted.allSatisfy(area.contains))
        #expect(size(fitted[0]) + size(fitted[1]) == length, "they still meet")
        let shared = fitted[0].intersection(fitted[1])
        #expect(shared.isNull || shared.width == 0 || shared.height == 0)

        let huge = LayoutFit.adjust(wanted: wanted, actual: resized(to: length + g.points(13...800)), area: area)
        #expect(huge[stubborn].origin == area.origin)
    }

    /// Of four windows in the corners, one that wouldn't shrink in width or height overlapped the
    /// one diagonally opposite, which gave way only to the windows beside it (2026-12-25).
    @Test(arguments: Gen.seeds) func cornerWindowsThatWontShrinkOverlapNoneOfTheOthers(seed: UInt64) {
        var g = Gen(seed)
        let area = g.display(at: CGPoint(x: g.points(-2000...2000), y: g.points(-2000...2000))).visible
        func cut(_ length: CGFloat) -> CGFloat { (length * g.pick([1.0 / 3, 1.0 / 2, 2.0 / 3])).rounded() }
        let (left, right) = area.divided(atDistance: cut(area.width), from: .minXEdge)
        let height = cut(area.height)
        let wanted = [left, right].flatMap { column in
            let (top, bottom) = column.divided(atDistance: height, from: .minYEdge)
            return [top, bottom]
        }
        // Often the same window, too big both ways.
        let wide = g.int(0...3), tall = g.bool() ? wide : g.int(0...3)
        var actual = wanted
        actual[wide].size.width = g.points(Int(wanted[wide].width) + 13...Int(area.width) - 50)
        actual[tall].size.height = g.points(Int(wanted[tall].height) + 13...Int(area.height) - 50)

        let fitted = LayoutFit.adjust(wanted: wanted, actual: actual, area: area)
        #expect(fitted[wide].width == actual[wide].width && fitted[tall].height == actual[tall].height)
        #expect(fitted.allSatisfy(area.contains))
        for i in fitted.indices {
            for j in fitted.indices where j > i {
                let shared = fitted[i].intersection(fitted[j])
                #expect(shared.isNull || shared.width == 0 || shared.height == 0, "\(i) and \(j) overlap by \(shared.size)")
            }
        }
    }

    // MARK: Snapping and dragging

    /// An app that keeps its window wider than asked stopped the cycle when the window had no
    /// ID (2026-12-05). ⇧ with the key moved a window on instead of filling beside it (2026-12-13).
    @Test(arguments: Gen.seeds) func pressingASnapKeyAgainCyclesWhateverSizeTheAppKeeps(seed: UInt64) {
        var g = Gen(seed)
        let area = g.display().visible, action = g.pick([SnapAction.left, .right])
        let id: WindowID? = g.bool() ? 7 : nil
        let minimum = (area.width * g.fraction(0.1...0.95)).rounded()
        var current = area.insetBy(dx: 150, dy: 90), memory: Snap.Memory?
        for press in 0..<7 {
            let next = Snap.next(action, current: current, windowID: id, in: area, last: memory)
            #expect(next.step == press % 3)
            current = next.frame
            current.size.width = max(minimum, current.width)
            if action == .right { current.origin.x = area.maxX - current.width }
            memory = Snap.Memory(windowID: id, action: action, step: next.step, landed: current)
            #expect(Snap.next(action, current: current, windowID: id, in: area, last: memory, staysAtStep: true) == next)
        }
    }

    /// With a small tolerance, the look for a display past the right or bottom edge found the
    /// display itself, so nothing snapped there (2026-12-05).
    @Test(arguments: Gen.seeds) func aDropAtAScreenEdgeSnapsUnlessADisplayIsBeyondIt(seed: UInt64) {
        var g = Gen(seed)
        let display = g.display().frame, tolerance = g.fraction(0.1...3), right = g.bool()
        let y = g.points(60...Int(display.height) - 60)
        let edge = CGPoint(x: right ? display.maxX - 0.05 : display.minX, y: y)
        let snap = PointerDrag.edgeSnap(edge, displays: [display], tolerance: tolerance)
        #expect(snap?.action == (right ? .right : .left) && snap?.display == 0)
        let bottomCorner = CGPoint(x: display.minX + 20, y: display.maxY - 0.05)
        #expect(PointerDrag.edgeSnap(bottomCorner, displays: [display], tolerance: tolerance)?.action == .bottomLeft)

        let beyond = display.offsetBy(dx: right ? display.width : -display.width, dy: 0)
        #expect(PointerDrag.edgeSnap(edge, displays: [display, beyond], tolerance: tolerance) == nil)
    }

    /// Letting go snapped by where the pointer last moved, not where it was let go (2026-12-05).
    @Test(arguments: Gen.seeds) func aMovedWindowIsDroppedWhereThePointerIs(seed: UInt64) {
        var g = Gen(seed)
        let keys: Set<HotkeySpec.Modifier> = [.control, .option]
        var tracker = PointerDrag.Tracker(move: keys, resize: nil)
        _ = tracker.modifiersChanged(keys, at: .zero)
        for _ in 0..<g.int(1...5) { _ = tracker.pointerMoved(to: CGPoint(x: g.points(10...1500), y: g.points(10...900))) }
        let end = CGPoint(x: g.points(10...1500), y: g.points(10...900))
        #expect(tracker.modifiersChanged(g.pick([[], [.control], [.option]]), at: end) == [.drop(at: end)])
    }

    // MARK: Workspace composer

    /// Dragging a ghost's edge past the opposite one pinned it instead of flipping (2026-12-05).
    @Test(arguments: Gen.seeds) func draggingAnEdgePastTheOppositeOneFlipsTheGhost(seed: UInt64) {
        var g = Gen(seed)
        let low = g.fraction(0...0.4), high = g.fraction(low + 0.15...1)
        // Right or bottom dragged from beyond `high` back to `low`; left or top the other way.
        let far = g.bool(), horizontal = g.bool()
        let (start, length) = far ? (high, low - high) : (high, low - high)
        let edges: ComposerEdges = horizontal ? (far ? .right : .left) : (far ? .bottom : .top)
        let frame = horizontal ? CGRect(x: start, y: 0.25, width: length, height: 0.5)
            : CGRect(x: 0.25, y: start, width: 0.5, height: length)
        let result = ComposerGeometry.snap(frame, moving: edges, others: [])
        let near = ComposerGeometry.snapDistance + 0.0001
        #expect(abs((horizontal ? result.minX : result.minY) - low) <= near)
        #expect(abs((horizontal ? result.maxX : result.maxY) - high) <= near)
    }

    /// An empty size read "0/1" (2026-12-05).
    @Test(arguments: 0...12) func aSizeReadsAsItsFractionInLowestTerms(twelfths: Int) throws {
        let label = ComposerGeometry.sizeLabel(CGRect(x: 0, y: 0, width: CGFloat(twelfths) / 12, height: 1))
        let width = try #require(label.components(separatedBy: " × ").first)
        let named = ["½": 6, "⅓": 4, "⅔": 8, "¼": 3, "¾": 9, "⅙": 2, "⅚": 10, "0": 0, "1": 12]
        let parts = width.split(separator: "/").compactMap { Int($0) }
        #expect(named[width] == twelfths || (parts.count == 2 && parts[1] == 12 && parts[0] == twelfths), "\(label)")
    }

    // MARK: Snap assist

    private let quarters = [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0), CGPoint(x: 0, y: 0.5), CGPoint(x: 0.5, y: 0.5)]
        .map { CGRect(origin: $0, size: CGSize(width: 0.5, height: 0.5)) }
    private let app = ComposerPick(source: .app, bundleID: "b", appPath: "", appName: "App", title: "")

    /// A window that couldn't be moved kept its space, so nothing else could go there (2026-12-05).
    @Test(arguments: Gen.seeds) func aWindowThatWontMoveGivesItsSpaceBack(seed: UInt64) {
        var g = Gen(seed)
        var s = AssistState()
        _ = s.open(from: app, window: 1, frame: g.pick(quarters))
        // The first space leaves others, so the run goes on.
        let (regions, members) = (s.regions, s.members)
        _ = s.place(app, window: 2, previous: g.bool() ? CGRect(x: 0, y: 0, width: 500, height: 400) : nil)
        #expect(s.regions != regions)
        _ = s.moved(2, landedAt: nil)
        #expect(s.isActive && s.regions == regions && s.members == members)
    }

    /// A full display showed a search with nowhere to put a window (2026-12-03). An app that
    /// failed to open ended the run with others still being waited for, which moved their
    /// windows whenever they came (2026-12-05).
    @Test(arguments: Gen.seeds) func aRunAlwaysHasASpaceAndLeavesNothingWaiting(seed: UInt64) {
        var g = Gen(seed)
        var s = AssistState()
        var nextWindow: WindowID = 1, waiting: Set<Int> = [], landing: [WindowID: CGRect] = [:]
        func note(_ effects: [AssistEffect]) {
            for effect in effects {
                switch effect {
                case .open(_, let token): waiting.insert(token)
                case .stopOpening(let token): waiting.remove(token)
                case .move(let window, let frame): landing[window] = frame
                default: break
                }
            }
        }
        for _ in 0..<80 {
            if !s.isActive && !s.isFinishing {
                nextWindow += 1
                landing = [:]
                note(s.open(from: app, window: nextWindow, frame: g.pick(quarters + [CGRect(x: 0, y: 0, width: 0.5, height: 1)])))
            }
            nextWindow += 1
            switch g.int(0...8) {
            case 0, 1, 2:
                _ = s.setResults([nextWindow])
                note(s.handleSearch(g.bool() ? .enter : .command(.enter)))
                note(s.place(app, window: g.bool() ? nextWindow : nil, previous: nil))
            case 3: note(s.handleSearch(.tab(backward: g.bool())))
            case 4: note(s.handleSearch(.command(.z)))
            case 5:
                guard let token = waiting.min() else { break }
                waiting.remove(token)
                note(g.bool() ? s.openFailed(token: token) : s.opened(token: token, window: nextWindow))
            case 6, 7:
                guard let (window, frame) = landing.min(by: { $0.key < $1.key }) else { break }
                landing[window] = nil
                note(s.moved(window, landedAt: g.int(0...3) == 0 ? nil : frame))
            default: if g.int(0...4) == 0 { note(s.dismiss()) }
            }
            if s.isActive { #expect(s.region != nil, "a search always has a space to fill") }
            if !s.isActive && !s.isFinishing { #expect(waiting.isEmpty, "no window is still waited for once the run is over") }
        }
    }

    // MARK: Stash

    /// A window left parked when Segue stopped wasn't found again, since macOS had pushed it up
    /// from the exact spot (2026-11-08).
    @Test(arguments: Gen.seeds) func aParkedWindowIsFoundHoweverFarMacOSPushedItUp(seed: UInt64) {
        var g = Gen(seed)
        let main = g.display(), other = g.neighbor(of: main.frame), displays = g.bool() ? [main.frame] : [main.frame, other.frame]
        let size = g.frame(in: main.visible).size
        let origin = StashGeometry.parkedOrigin(size: size, display: main.frame, others: Array(displays.dropFirst()))
        let highest = main.frame.maxY - size.height
        let pushed = CGRect(origin: CGPoint(x: origin.x, y: highest + ((origin.y - highest) * g.fraction(0...1)).rounded(.down)), size: size)
        #expect(StashGeometry.isParked(pushed, displays: displays))
        #expect(!StashGeometry.isParked(g.frame(in: main.visible.insetBy(dx: 5, dy: 5)), displays: displays), "a window on screen isn't parked")
    }

    /// With a wider display below, a hidden window waited in plain sight on it (2026-11-04).
    @Test(arguments: Gen.seeds) func aHiddenWindowNeverWaitsOnAnotherDisplay(seed: UInt64) {
        var g = Gen(seed)
        let main = g.display()
        let below = CGRect(x: main.frame.minX - g.points(1...800), y: main.frame.maxY, width: main.frame.width + 1600, height: 1000)
        let other = g.bool() ? below : g.neighbor(of: main.frame).frame
        let size = g.frame(in: main.visible).size
        let parked = CGRect(origin: StashGeometry.parkedOrigin(size: size, display: main.frame, others: [other]), size: size)
        #expect(!StashGeometry.overlaps(parked, other))
        #expect(parked.intersection(main.frame).width <= 1, "only a sliver shows")
    }

    private func board(_ g: inout Gen, on display: (frame: CGRect, visible: CGRect)) -> StashBoard {
        var board = StashBoard()
        for (i, edge) in g.some(StashEdge.allCases, atLeast: 1).enumerated() {
            let frame = StashGeometry.shownFrame(g.frame(in: display.visible), edge: edge, in: display.visible)
            let slot = Workspace.Slot(bundleID: "app\(i)", appPath: "/\(i).app", appName: "App", title: g.word(),
                                      unitFrame: UnitFrame.fraction(of: frame, in: display.visible), display: "Display")
            board.stash(.init(saved: slot, windowID: UInt32(i + 1), pid: Int32(i + 10), shownFrame: frame, display: display.frame,
                              area: display.visible, isShown: g.bool()), on: edge)
        }
        return board
    }

    /// A stashed window stayed with an unplugged display, and macOS pulled it back partly on
    /// screen (2026-11-04).
    @Test(arguments: Gen.seeds) func stashedWindowsMoveToADisplayThatsThere(seed: UInt64) throws {
        var g = Gen(seed)
        let main = g.display(), unplugged = g.neighbor(of: main.frame)
        var board = board(&g, on: unplugged)
        let edges = Set(board.entries.keys)
        #expect(Set(board.fit(to: [main])) == edges)
        for (edge, entry) in board.entries {
            #expect(entry.display == main.frame && entry.area == main.visible)
            #expect(main.visible.contains(entry.shownFrame))
            #expect(StashGeometry.shownFrame(entry.shownFrame, edge: edge, in: main.visible) == entry.shownFrame, "against its edge")
        }
        #expect(board.fit(to: [main]).isEmpty, "nothing moves twice")
    }

    /// After a restart, stashed windows came back as ordinary ones (2026-11-10). One window
    /// goes back on one edge, the same one each time (2026-12-05).
    @Test(arguments: Gen.seeds) func stashedWindowsGoBackOnTheirEdgesAfterARestart(seed: UInt64) throws {
        var g = Gen(seed)
        let before = board(&g, on: g.display())
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let edgesFile = folder.appending(path: "stash.json"), windowsFile = folder.appending(path: "stash-windows.json")
        try StashStore.save(before.saved, to: edgesFile)
        try StashStore.saveWindows(before.windows, to: windowsFile)

        let after = StashBoard(saved: StashStore.load(edgesFile)), last = StashStore.loadWindows(windowsFile)
        #expect(after.saved == before.saved && last == before.windows)
        var open: [WindowInfo] = [], expected: [StashEdge: WindowID] = [:]
        for (edge, entry) in before.entries.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let id = try #require(entry.windowID), since = g.pick(["still open", "closed", "another app's", "minimized"])
            if since == "closed" { continue }
            open.append(g.window(id, pid: since == "another app's" ? 99 : entry.pid, bundleID: entry.saved.bundleID, minimized: since == "minimized"))
            if since == "still open" { expected[edge] = id }
        }
        #expect(after.reattachable(last, among: open.shuffled(using: &g)).mapValues(\.id) == expected)

        // A file that names one window on every edge.
        let slot = try #require(before.saved.values.first)
        let everyEdge = StashBoard(saved: Dictionary(uniqueKeysWithValues: StashEdge.allCases.map { ($0, slot) }))
        let same = Dictionary(uniqueKeysWithValues: StashEdge.allCases.map { ($0, StashedWindow(windowID: 5, pid: 5, shown: false)) })
        let found = everyEdge.reattachable(same, among: [g.window(5, pid: 5, bundleID: slot.bundleID)])
        #expect(Array(found.keys) == [.left])
    }
}
