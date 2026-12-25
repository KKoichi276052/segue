import CoreGraphics
import Foundation
import Testing
@testable import SegueCore

@Suite struct StashGeometryTests {
    let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let area = CGRect(x: 0, y: 37, width: 1512, height: 945)

    @Test func shownFrameGoesAgainstTheEdgeAndKeepsItsSize() {
        let frame = CGRect(x: 300, y: 200, width: 600, height: 500)
        #expect(StashGeometry.shownFrame(frame, edge: .left, in: area) == CGRect(x: 0, y: 200, width: 600, height: 500))
        #expect(StashGeometry.shownFrame(frame, edge: .right, in: area) == CGRect(x: 912, y: 200, width: 600, height: 500))
        #expect(StashGeometry.shownFrame(frame, edge: .top, in: area) == CGRect(x: 300, y: 37, width: 600, height: 500))
        #expect(StashGeometry.shownFrame(frame, edge: .bottom, in: area) == CGRect(x: 300, y: 482, width: 600, height: 500))
    }

    @Test func shownFrameStaysInsideTheArea() {
        let big = CGRect(x: -100, y: 0, width: 2000, height: 2000)
        #expect(StashGeometry.shownFrame(big, edge: .right, in: area) == area)
        let low = CGRect(x: 1400, y: 900, width: 400, height: 300)
        #expect(StashGeometry.shownFrame(low, edge: .left, in: area) == CGRect(x: 0, y: 682, width: 400, height: 300))
    }

    @Test func offEdgeIsJustPastTheEdge() {
        let shown = CGRect(x: 0, y: 200, width: 600, height: 500)
        #expect(StashGeometry.offEdgeFrame(shown, edge: .left, display: display).maxX == 0)
        #expect(StashGeometry.offEdgeFrame(shown, edge: .right, display: display).minX == 1512)
        #expect(StashGeometry.offEdgeFrame(shown, edge: .top, display: display).maxY == 0)
        #expect(StashGeometry.offEdgeFrame(shown, edge: .bottom, display: display).minY == 982)
    }

    @Test func anAppWithNoWindowShowsAgainstItsEdge() {
        for edge in StashEdge.allCases {
            let frame = UnitFrame.frame(StashGeometry.defaultUnitFrame(edge), in: area)
            #expect(StashGeometry.shownFrame(frame, edge: edge, in: area) == frame, "already against \(edge)")
        }
        #expect(StashGeometry.defaultUnitFrame(.right) == CGRect(x: 0.6, y: 0, width: 0.4, height: 1))
    }

    @Test func parksInTheBottomRightCorner() {
        let origin = StashGeometry.parkedOrigin(size: CGSize(width: 600, height: 500), display: display, others: [])
        #expect(origin == CGPoint(x: 1511, y: 981))
    }

    @Test func parksBottomLeftWhenADisplayIsToTheRight() {
        let external = CGRect(x: 1512, y: -400, width: 2560, height: 1440)
        let origin = StashGeometry.parkedOrigin(size: CGSize(width: 600, height: 500), display: display, others: [external])
        #expect(origin == CGPoint(x: -599, y: 981))
    }

    @Test func parksOnTheRightEdgeWhenAWiderDisplayIsBelow() {
        let below = CGRect(x: -178, y: 982, width: 1920, height: 1080)
        let size = CGSize(width: 1008, height: 949)
        let origin = StashGeometry.parkedOrigin(size: size, display: display, others: [below])
        #expect(origin == CGPoint(x: 1511, y: 33))
        #expect(!StashGeometry.overlaps(below, CGRect(origin: origin, size: size)))
        #expect(StashGeometry.isParked(CGRect(origin: origin, size: size), displays: [display, below]))
    }

    @Test func recognizesAParkedWindow() {
        let parked = CGRect(x: 1511, y: 981, width: 600, height: 500)
        #expect(StashGeometry.isParked(parked, displays: [display]))
        #expect(!StashGeometry.isParked(CGRect(x: 300, y: 200, width: 600, height: 500), displays: [display]))
    }

    /// macOS keeps part of a window on screen, so one parked at y 981 lands higher: Slack,
    /// 1008 × 949, waited at (1511, 950) on a 1512 × 982 display (2026-11-08).
    @Test func recognizesAParkedWindowMacOSPushedUp() {
        #expect(StashGeometry.isParked(CGRect(x: 1511, y: 950, width: 1008, height: 949), displays: [display]))
        #expect(StashGeometry.isParked(CGRect(x: 1511, y: 700, width: 600, height: 500), displays: [display]))
        // On the parking edge but with its bottom above the display's: an ordinary window.
        #expect(!StashGeometry.isParked(CGRect(x: 1511, y: 200, width: 600, height: 500), displays: [display]))
        #expect(!StashGeometry.isParked(CGRect(x: 1400, y: 950, width: 1008, height: 949), displays: [display]))
    }
}

@Suite struct StashBoardTests {
    static func slot(_ app: String = "App", unit: CGRect = CGRect(x: 0, y: 0, width: 0.4, height: 0.6)) -> Workspace.Slot {
        .init(bundleID: "com.example.\(app.lowercased())", appPath: "/Applications/\(app).app", appName: app, title: "\(app) window",
              unitFrame: unit, display: "Built-in Retina Display")
    }

    func entry(_ id: UInt32?, pid: Int32 = 10, shown: Bool = false, area: CGRect = .zero) -> StashBoard.Entry {
        .init(saved: Self.slot(), windowID: id, pid: pid, shownFrame: .zero, display: .zero, area: area, isShown: shown)
    }

    @Test func emptyEdgeStashesThenToggles() {
        var board = StashBoard()
        #expect(board.command(for: .left) == .stash(.left))
        board.stash(entry(1), on: .left)
        #expect(board.command(for: .left) == .show(.left))
        board.setShown(.left, true)
        #expect(board.command(for: .left) == .hide(.left))
        #expect(board.command(for: .right) == .stash(.right))
    }

    @Test func stashingTheSameWindowElsewhereMovesIt() {
        var board = StashBoard()
        board.stash(entry(1), on: .left)
        #expect(board.stash(entry(1), on: .top) == .left)
        #expect(board.entries[.left] == nil)
        #expect(board.edge(of: 1) == .top)
        #expect(board.stash(entry(2), on: .left) == nil)
    }

    @Test func hidingRemembersWhereItWasShown() {
        var board = StashBoard()
        board.stash(entry(1, shown: true), on: .right)
        let moved = CGRect(x: 900, y: 100, width: 500, height: 700)
        board.setShown(.right, false, frame: moved)
        #expect(board.entries[.right]?.shownFrame == moved)
        #expect(board.entries[.right]?.isShown == false)
    }

    @Test func anotherAppComingForwardHidesShownWindows() {
        var board = StashBoard()
        board.stash(entry(1, pid: 10, shown: true), on: .left)
        board.stash(entry(2, pid: 20, shown: true), on: .right)
        board.stash(entry(3, pid: 30, shown: false), on: .top)
        #expect(board.shownEdges(notOwnedBy: 20) == [.left])
        #expect(board.shownEdges(notOwnedBy: 99) == [.left, .right])
    }

    @Test func aSavedEdgeWithNoWindowBringsOne() {
        var board = StashBoard(saved: [.left: Self.slot("Notes")])
        #expect(board.command(for: .left) == .summon(.left))
        #expect(board.entries[.left]?.appName == "Notes")
        board.attach(.left, windowID: 7, pid: 42, shownFrame: CGRect(x: 0, y: 37, width: 600, height: 567), display: .zero, area: .zero)
        #expect(board.command(for: .left) == .show(.left))
        #expect(board.entries[.left]?.saved == Self.slot("Notes"))
    }

    @Test func aClosedWindowLeavesTheEdgeSaved() {
        var board = StashBoard()
        board.stash(entry(1, shown: true), on: .right)
        board.detach(.right)
        #expect(board.command(for: .right) == .summon(.right))
        #expect(board.entries[.right]?.windowID == nil)
        #expect(board.entries[.right]?.isShown == false)
        #expect(board.saved[.right] == Self.slot())
    }

    @Test func hidingSavesWhereItShowedAsAFraction() {
        var board = StashBoard()
        let area = CGRect(x: 0, y: 37, width: 1512, height: 945)
        board.stash(entry(1, shown: true, area: area), on: .left)
        board.setShown(.left, false, frame: CGRect(x: 0, y: 37, width: 756, height: 945))
        #expect(board.saved[.left]?.unitFrame == CGRect(x: 0, y: 0, width: 0.5, height: 1))
    }

    static let builtIn = (frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 33, width: 1512, height: 949))
    static let external = (frame: CGRect(x: 1512, y: -400, width: 2560, height: 1440), visible: CGRect(x: 1512, y: -400, width: 2560, height: 1440))

    func rightThird() -> StashBoard {
        var board = StashBoard(saved: [.right: Self.slot(unit: CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1))])
        board.attach(.right, windowID: 1, pid: 10, shownFrame: CGRect(x: 1008, y: 33, width: 504, height: 949),
                     display: Self.builtIn.frame, area: Self.builtIn.visible)
        return board
    }

    @Test func anEdgeMovedToAnotherDisplayShowsAsTheSamePartOfIt() {
        var board = rightThird()
        let moved = board.move(.right, to: Self.external.frame, area: Self.external.visible)
        #expect(moved)
        #expect(board.entries[.right]?.display == Self.external.frame)
        #expect(board.entries[.right]?.shownFrame == CGRect(x: 3219, y: -400, width: 853, height: 1440))
        let again = board.move(.right, to: Self.external.frame, area: Self.external.visible)
        #expect(!again)
    }

    @Test func aDisplayUnpluggedMovesItsEdgeToTheMainOne() {
        var board = rightThird()
        board.move(.right, to: Self.external.frame, area: Self.external.visible)
        let bothThere = board.fit(to: [Self.builtIn, Self.external])
        #expect(bothThere.isEmpty)
        let unplugged = board.fit(to: [Self.builtIn])
        #expect(unplugged == [.right])
        #expect(board.entries[.right]?.display == Self.builtIn.frame)
        #expect(board.entries[.right]?.shownFrame == CGRect(x: 1008, y: 33, width: 504, height: 949))
    }

    @Test func savingAnAppReplacesTheEdgeWithNoWindow() {
        var board = StashBoard()
        board.stash(entry(1, shown: true), on: .left)
        board.save(Self.slot("Notes"), on: .left)
        #expect(board.command(for: .left) == .summon(.left))
        #expect(board.edge(of: 1) == nil)
        #expect(board.saved[.left] == Self.slot("Notes"))
    }

    /// A stash key on a stashed row in the launcher moves it: a hidden window stays
    /// hidden, against its new edge, the same size.
    @Test func movingAnEdgeKeepsItsWindowAndShowsItAgainstTheNewEdge() {
        let area = CGRect(x: 0, y: 37, width: 1512, height: 945)
        var board = StashBoard()
        var hidden = entry(1, area: area)
        hidden.shownFrame = CGRect(x: 0, y: 37, width: 500, height: 945)
        board.stash(hidden, on: .left)
        let moved = board.move(.left, to: .right)
        #expect(moved)
        #expect(board.entries[.left] == nil)
        #expect(board.edge(of: 1) == .right)
        #expect(board.command(for: .right) == .show(.right), "still hidden")
        #expect(board.entries[.right]?.shownFrame == CGRect(x: 1012, y: 37, width: 500, height: 945))
        #expect(board.entries[.right]?.saved.unitFrame == UnitFrame.fraction(of: CGRect(x: 1012, y: 37, width: 500, height: 945), in: area))
        let ownEdge = board.move(.right, to: .right)
        let emptyEdge = board.move(.top, to: .left)
        #expect(!ownEdge, "its own edge isn't a move")
        #expect(!emptyEdge, "nothing on the edge")
    }

    @Test func movingAnEdgeWithNoWindowTakesTheNewEdgesPlace() {
        var board = StashBoard(saved: [.top: Self.slot("Notes")])
        let moved = board.move(.top, to: .bottom)
        #expect(moved)
        #expect(board.command(for: .bottom) == .summon(.bottom))
        #expect(board.saved[.bottom]?.unitFrame == StashGeometry.defaultUnitFrame(.bottom))
        #expect(board.saved[.bottom]?.appName == "Notes")
    }

    @Test func freeingAnEdgeForgetsIt() {
        var board = StashBoard(saved: [.top: Self.slot()])
        board.remove(.top)
        #expect(board.command(for: .top) == .stash(.top))
        #expect(board.saved.isEmpty)
    }

    // Segue restarting (owner 2026-11-10: a stashed window was back in ⌘ Tab after a relaunch).

    static func window(_ id: UInt32, pid: Int32 = 10, app: String = "App", minimized: Bool = false,
                       appHidden: Bool = false, onScreen: Bool = true) -> WindowInfo {
        .init(id: id, pid: pid, appName: app, bundleID: "com.example.\(app.lowercased())", title: "\(app) window",
              frame: CGRect(x: 0, y: 33, width: 600, height: 500), isMinimized: minimized, isAppHidden: appHidden,
              isOnScreen: onScreen, hasAccessibilityElement: true)
    }

    @Test func remembersEachEdgesWindowAndWhetherItShows() {
        var board = StashBoard(saved: [.top: Self.slot()])
        board.stash(entry(7, pid: 20), on: .left)
        board.stash(entry(8, pid: 21, shown: true), on: .right)
        #expect(board.windows == [.left: StashedWindow(windowID: 7, pid: 20, shown: false),
                                  .right: StashedWindow(windowID: 8, pid: 21, shown: true)])
    }

    @Test func aRelaunchFindsTheSameWindowsStillOpen() {
        let board = StashBoard(saved: [.left: Self.slot(), .top: Self.slot()])
        let last: [StashEdge: StashedWindow] = [.left: .init(windowID: 7, pid: 10, shown: false),
                                                .top: .init(windowID: 9, pid: 10, shown: true)]
        let found = board.reattachable(last, among: [Self.window(5), Self.window(7), Self.window(9)])
        #expect(found.mapValues(\.id) == [.left: 7, .top: 9])
    }

    @Test func aRelaunchLeavesWindowsThatAreGoneOrElsewhere() {
        let board = StashBoard(saved: [.left: Self.slot(), .right: Self.slot(), .top: Self.slot(), .bottom: Self.slot()])
        let last: [StashEdge: StashedWindow] = [.left: .init(windowID: 1, pid: 10, shown: false),
                                                .right: .init(windowID: 2, pid: 10, shown: false),
                                                .top: .init(windowID: 3, pid: 10, shown: false),
                                                .bottom: .init(windowID: 4, pid: 10, shown: false)]
        let open = [
            Self.window(1, pid: 99),            // the app quit and the number went to another process
            Self.window(2, app: "Other"),       // another app's window
            Self.window(3, minimized: true),    // minimized since
            Self.window(4, onScreen: false),    // on another desktop
        ]
        #expect(board.reattachable(last, among: open).isEmpty)
        #expect(board.reattachable(last, among: []).isEmpty)
    }

    @Test func aRelaunchOnlyFillsSavedEdgesWithNoWindow() {
        var board = StashBoard(saved: [.left: Self.slot()])
        board.stash(entry(3), on: .right)
        let last: [StashEdge: StashedWindow] = [.left: .init(windowID: 7, pid: 10, shown: false),
                                                .right: .init(windowID: 7, pid: 10, shown: false),
                                                .bottom: .init(windowID: 8, pid: 10, shown: false)]
        // Right has a window already, bottom isn't saved any more.
        #expect(board.reattachable(last, among: [Self.window(7), Self.window(8)]).mapValues(\.id) == [.left: 7])
    }

    @Test func attachingCanKeepAWindowShowing() {
        var board = StashBoard(saved: [.left: Self.slot()])
        board.attach(.left, windowID: 7, pid: 10, shownFrame: .zero, display: .zero, area: .zero, isShown: true)
        #expect(board.command(for: .left) == .hide(.left))
    }

    @Test func aRelaunchReattachesAnAppHiddenWindow() {
        let board = StashBoard(saved: [.left: Self.slot()])
        let last: [StashEdge: StashedWindow] = [.left: .init(windowID: 7, pid: 10, shown: false)]
        let open = [Self.window(7, pid: 10, appHidden: true, onScreen: false)]
        #expect(board.reattachable(last, among: open).mapValues(\.id) == [.left: 7])
    }

    @Test func canHideAppOnlyWhenNoOtherNonMinimizedWindowIsOpen() {
        var board = StashBoard()
        board.stash(entry(1, pid: 10, shown: false), on: .left)

        // Single-window app (plus windows of unrelated apps): safe to hide.
        #expect(board.canHideApp(pid: 10, hiding: .left, among: [Self.window(1, pid: 10), Self.window(2, pid: 20)]))
        // Minimized sibling stays minimized when hidden: still safe.
        #expect(board.canHideApp(pid: 10, hiding: .left, among: [Self.window(1, pid: 10), Self.window(2, pid: 10, minimized: true)]))
        // Another visible window of the same app: must not hide the app.
        #expect(!board.canHideApp(pid: 10, hiding: .left, among: [Self.window(1, pid: 10), Self.window(2, pid: 10)]))
        // Another window on another desktop: must not hide the app.
        #expect(!board.canHideApp(pid: 10, hiding: .left, among: [Self.window(1, pid: 10), Self.window(2, pid: 10, onScreen: false)]))
        // Another non-stashed window in an already-hidden app: must not hide the app.
        #expect(!board.canHideApp(pid: 10, hiding: .left, among: [Self.window(1, pid: 10), Self.window(2, pid: 10, appHidden: true, onScreen: false)]))

        // Two windows of the same app (even both stashed): must not hide the app, because
        // unhiding one makes macOS clamp the other off-screen parked window back on screen.
        board.stash(entry(2, pid: 10, shown: true), on: .right)
        let both = [Self.window(1, pid: 10), Self.window(2, pid: 10)]
        #expect(!board.canHideApp(pid: 10, hiding: .left, among: both))
        board.setShown(.right, false)
        #expect(!board.canHideApp(pid: 10, hiding: .right, among: both))
        #expect(board.hiddenEdges(ownedBy: 10) == [.left, .right])

        // Edge without a window ID falls back to off-screen parking.
        board.stash(entry(nil, pid: 30, shown: false), on: .top)
        #expect(!board.canHideApp(pid: 30, hiding: .top, among: []))
    }

    @Test func aPanelOnScreenKeepsTheAppFromBeingHidden() {
        func shown(_ id: UInt32, pid: Int32 = 10, size: CGSize = .init(width: 260, height: 180), layer: Int = 0, alpha: Double = 1) -> ServerWindow {
            .init(id: id, pid: pid, ownerName: "App", title: nil, bounds: CGRect(origin: .zero, size: size), isOnScreen: true, layer: layer, alpha: alpha)
        }
        func another(_ other: ServerWindow) -> Bool {
            StashBoard.showsAnotherWindow(pid: 10, besides: 1, among: [shown(1), other])
        }
        #expect(another(shown(2, layer: 3)))    // a floating call panel
        #expect(another(shown(2)))              // a window opened since the last snapshot
        #expect(!another(shown(1)))             // only the window itself
        #expect(!another(shown(2, pid: 20)))    // another app's
        #expect(!another(shown(2, size: .init(width: 60, height: 37), layer: 25)))  // a menu bar item
        #expect(!another(shown(2, alpha: 0)))   // invisible
        #expect(!another(shown(2, layer: -2_147_483_603)))  // the desktop
    }
}

@Suite struct StashStoreTests {
    @Test func savedEdgesRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stash-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved: [StashEdge: Workspace.Slot] = [.left: StashBoardTests.slot("Notes"), .bottom: StashBoardTests.slot("Ghostty")]
        try StashStore.save(saved, to: url)
        #expect(StashStore.load(url) == saved)
    }

    @Test func aMissingFileIsNoEdges() {
        #expect(StashStore.load(URL(fileURLWithPath: "/nonexistent/stash.json")).isEmpty)
    }

    @Test func windowsRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stash-windows-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let windows: [StashEdge: StashedWindow] = [.left: .init(windowID: 7, pid: 20, shown: false), .top: .init(windowID: 9, pid: 21, shown: true)]
        try StashStore.saveWindows(windows, to: url)
        #expect(StashStore.loadWindows(url) == windows)
        #expect(StashStore.loadWindows(URL(fileURLWithPath: "/nonexistent/stash-windows.json")).isEmpty)
    }
}
