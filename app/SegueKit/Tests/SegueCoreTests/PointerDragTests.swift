import CoreGraphics
import Testing
@testable import SegueCore

@Suite struct PointerDragTests {
    let move: Set<HotkeySpec.Modifier> = [.control, .option]
    let resize: Set<HotkeySpec.Modifier> = [.control, .option, .shift]
    let frame = CGRect(x: 100, y: 100, width: 800, height: 600)

    func tracker() -> PointerDrag.Tracker { .init(move: move, resize: resize) }

    @Test func onlyTheExactModifiersCount() {
        #expect(PointerDrag.mode(for: [.control, .option], move: move, resize: resize) == .move)
        #expect(PointerDrag.mode(for: [.control, .option, .shift], move: move, resize: resize) == .resize)
        #expect(PointerDrag.mode(for: [.control, .option, .command], move: move, resize: resize) == nil)
        #expect(PointerDrag.mode(for: [.control], move: move, resize: resize) == nil)
        #expect(PointerDrag.mode(for: [.control, .option], move: nil, resize: resize) == nil)
    }

    @Test func parsesModifiersAlone() {
        #expect(HotkeySpec.parseModifiers("ctrl+option") == [.control, .option])
        #expect(HotkeySpec.parseModifiers("Ctrl + Opt + Shift") == [.control, .option, .shift])
        #expect(HotkeySpec.parseModifiers("ctrl+a") == nil)
        #expect(HotkeySpec.parseModifiers("") == nil)
        #expect(HotkeySpec.symbols([.shift, .control, .option]) == "⌃⌥⇧")
        // Hotkeys still parse as before.
        #expect(HotkeySpec.parse("ctrl+option+left") == HotkeySpec(keyCode: 123, modifiers: [.control, .option]))
        #expect(HotkeySpec.parse("left") == nil)
    }

    @Test func holdingTheModifiersAloneGrabsNothing() {
        var t = tracker()
        #expect(t.modifiersChanged([.control], at: .zero).isEmpty)
        #expect(t.modifiersChanged([.control, .option], at: CGPoint(x: 10, y: 10)).isEmpty)
        #expect(t.pointerMoved(to: CGPoint(x: 12, y: 11)).isEmpty) // under the threshold
        #expect(!t.grabbed)
    }

    @Test func movingThePointerGrabsWhereTheModifiersWentDown() {
        var t = tracker()
        _ = t.modifiersChanged([.control, .option], at: CGPoint(x: 10, y: 10))
        #expect(t.pointerMoved(to: CGPoint(x: 15, y: 10)) == [.grab(.move, at: CGPoint(x: 10, y: 10)), .drag(by: CGPoint(x: 5, y: 0))])
        #expect(t.pointerMoved(to: CGPoint(x: 30, y: 40)) == [.drag(by: CGPoint(x: 20, y: 30))])
        #expect(t.modifiersChanged([.control], at: CGPoint(x: 30, y: 40)) == [.drop(at: CGPoint(x: 30, y: 40))])
        #expect(t.modifiersChanged([], at: CGPoint(x: 30, y: 40)).isEmpty)
        #expect(t.pointerMoved(to: CGPoint(x: 50, y: 50)).isEmpty)
    }

    /// ⌃⌥ held on the way to ⌃⌥ ←, with the hand brushing the trackpad after the arrow.
    @Test func aKeyWhileHoldingStopsDraggingUntilTheModifiersAreUp() {
        var t = tracker()
        _ = t.modifiersChanged([.control, .option], at: .zero)
        #expect(t.keyOrClick().isEmpty)
        #expect(t.pointerMoved(to: CGPoint(x: 50, y: 0)).isEmpty)
        // Letting go of ⌥ alone isn't enough.
        _ = t.modifiersChanged([.control], at: .zero)
        _ = t.modifiersChanged([.control, .option], at: .zero)
        #expect(t.pointerMoved(to: CGPoint(x: 50, y: 0)).isEmpty)
        _ = t.modifiersChanged([], at: .zero)
        _ = t.modifiersChanged([.control, .option], at: .zero)
        #expect(t.pointerMoved(to: CGPoint(x: 50, y: 0)).first == .grab(.move, at: .zero))
    }

    @Test func aKeyDuringADragLetsGo() {
        var t = tracker()
        _ = t.modifiersChanged([.control, .option], at: .zero)
        _ = t.pointerMoved(to: CGPoint(x: 50, y: 0))
        #expect(t.keyOrClick() == [.release])
        #expect(t.pointerMoved(to: CGPoint(x: 80, y: 0)).isEmpty)
    }

    @Test func aKeyWithNoModifiersIsIgnored() {
        var t = tracker()
        #expect(t.keyOrClick().isEmpty)
        _ = t.modifiersChanged([.control, .option], at: .zero)
        #expect(!t.pointerMoved(to: CGPoint(x: 50, y: 0)).isEmpty)
    }

    @Test func addingShiftTurnsAMoveIntoAResizeFromThere() {
        var t = tracker()
        _ = t.modifiersChanged([.control, .option], at: .zero)
        _ = t.pointerMoved(to: CGPoint(x: 50, y: 0))
        #expect(t.modifiersChanged([.control, .option, .shift], at: CGPoint(x: 50, y: 0)) == [.release])
        #expect(t.pointerMoved(to: CGPoint(x: 60, y: 0)) == [.grab(.resize, at: CGPoint(x: 50, y: 0)), .drag(by: CGPoint(x: 10, y: 0))])
    }

    @Test func theStashModifiersNeverMove() {
        var t = tracker()
        _ = t.modifiersChanged([.control, .option, .command], at: .zero)
        #expect(t.pointerMoved(to: CGPoint(x: 50, y: 50)).isEmpty)
    }

    @Test func nearestCorner() {
        #expect(PointerDrag.nearestCorner(of: frame, to: CGPoint(x: 150, y: 120)) == .topLeft)
        #expect(PointerDrag.nearestCorner(of: frame, to: CGPoint(x: 850, y: 120)) == .topRight)
        #expect(PointerDrag.nearestCorner(of: frame, to: CGPoint(x: 150, y: 650)) == .bottomLeft)
        #expect(PointerDrag.nearestCorner(of: frame, to: CGPoint(x: 850, y: 650)) == .bottomRight)
    }

    @Test func movingOffsetsTheFrame() {
        #expect(PointerDrag.moved(frame, by: CGPoint(x: -30, y: 20)) == CGRect(x: 70, y: 120, width: 800, height: 600))
    }

    @Test func resizingKeepsTheOppositeCorner() {
        let br = PointerDrag.resized(frame, from: .bottomRight, by: CGPoint(x: 50, y: -100))
        #expect(br == CGRect(x: 100, y: 100, width: 850, height: 500))
        let tl = PointerDrag.resized(frame, from: .topLeft, by: CGPoint(x: 50, y: -100))
        #expect(tl == CGRect(x: 150, y: 0, width: 750, height: 700))
        #expect(tl.maxX == frame.maxX && tl.maxY == frame.maxY)
        let tr = PointerDrag.resized(frame, from: .topRight, by: CGPoint(x: 50, y: 50))
        #expect(tr.minX == frame.minX && tr.maxY == frame.maxY && tr.width == 850 && tr.height == 550)
    }

    @Test func resizingStopsAtTheMinimumWithoutMovingTheAnchor() {
        let tl = PointerDrag.resized(frame, from: .topLeft, by: CGPoint(x: 2000, y: 2000), minimum: CGSize(width: 574, height: 400))
        #expect(tl == CGRect(x: 326, y: 300, width: 574, height: 400))
    }

    @Test func anchoringALargerWindowKeepsTheOppositeCorner() {
        let landed = PointerDrag.anchored(CGSize(width: 574, height: 600), start: frame, corner: .bottomLeft)
        #expect(landed == CGRect(x: 326, y: 100, width: 574, height: 600))
    }
}

@Suite struct WindowUnderPointerTests {
    func window(_ id: UInt32, pid: Int32 = 10, _ bounds: CGRect, layer: Int = 0, alpha: Double = 1) -> ServerWindow {
        ServerWindow(id: id, pid: pid, ownerName: "App", title: nil, bounds: bounds, isOnScreen: true, layer: layer, alpha: alpha)
    }

    @Test func theFrontmostWindowThere() {
        let windows = [window(1, CGRect(x: 0, y: 0, width: 100, height: 100)), window(2, CGRect(x: 0, y: 0, width: 500, height: 500))]
        #expect(PointerDrag.windowUnder(CGPoint(x: 50, y: 50), frontToBack: windows, ownPID: 99)?.id == 1)
        #expect(PointerDrag.windowUnder(CGPoint(x: 200, y: 200), frontToBack: windows, ownPID: 99)?.id == 2)
        #expect(PointerDrag.windowUnder(CGPoint(x: 600, y: 600), frontToBack: windows, ownPID: 99) == nil)
    }

    @Test func looksThroughSegueAndInvisibleWindowsButNotTheDock() {
        let behind = window(3, CGRect(x: 0, y: 0, width: 500, height: 500))
        let own = window(1, pid: 99, CGRect(x: 0, y: 0, width: 500, height: 500), layer: 101)
        let clear = window(2, CGRect(x: 0, y: 0, width: 500, height: 500), layer: 25, alpha: 0)
        #expect(PointerDrag.windowUnder(CGPoint(x: 50, y: 50), frontToBack: [own, clear, behind], ownPID: 99)?.id == 3)
        let dock = window(4, pid: 20, CGRect(x: 0, y: 400, width: 500, height: 100), layer: 20)
        #expect(PointerDrag.windowUnder(CGPoint(x: 50, y: 450), frontToBack: [dock, behind], ownPID: 99) == nil)
    }
}

@Suite struct DropAtEdgeTests {
    let move: Set<HotkeySpec.Modifier> = [.control, .option]
    let resize: Set<HotkeySpec.Modifier> = [.control, .option, .shift]

    @Test func onlyLettingGoOfAMoveDrops() {
        var t = PointerDrag.Tracker(move: move, resize: resize)
        _ = t.modifiersChanged(move, at: .zero)
        _ = t.pointerMoved(to: CGPoint(x: 50, y: 0))
        // Adding ⌘ (the stash keys) isn't letting go.
        #expect(t.modifiersChanged([.control, .option, .command], at: .zero) == [.release])

        var r = PointerDrag.Tracker(move: move, resize: resize)
        _ = r.modifiersChanged(resize, at: .zero)
        _ = r.pointerMoved(to: CGPoint(x: 50, y: 0))
        // Letting go of ⇧ turns a resize into a move; letting go of a resize never snaps.
        #expect(r.modifiersChanged(move, at: CGPoint(x: 50, y: 0)) == [.release])
        _ = r.modifiersChanged(resize, at: CGPoint(x: 50, y: 0))
        _ = r.pointerMoved(to: CGPoint(x: 90, y: 0))
        #expect(r.modifiersChanged([.control, .shift], at: .zero) == [.release])
    }

    @Test func aKeyStillCancelsWithoutDropping() {
        var t = PointerDrag.Tracker(move: move, resize: resize)
        _ = t.modifiersChanged(move, at: .zero)
        _ = t.pointerMoved(to: CGPoint(x: 50, y: 0))
        #expect(t.keyOrClick() == [.release])
        #expect(t.modifiersChanged([], at: .zero).isEmpty)
    }

    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)

    @Test func theLeftAndRightEdgesSnapToHalves() {
        #expect(PointerDrag.edgeSnap(CGPoint(x: 0, y: 400), displays: [laptop])?.action == .left)
        #expect(PointerDrag.edgeSnap(CGPoint(x: 1511, y: 400), displays: [laptop])?.action == .right)
        #expect(PointerDrag.edgeSnap(CGPoint(x: 1511.5, y: 400), displays: [laptop])?.action == .right)
        #expect(PointerDrag.edgeSnap(CGPoint(x: 700, y: 400), displays: [laptop]) == nil)
        #expect(PointerDrag.edgeSnap(CGPoint(x: 1490, y: 400), displays: [laptop]) == nil)
        // The top and bottom edges don't snap.
        #expect(PointerDrag.edgeSnap(CGPoint(x: 700, y: 0), displays: [laptop]) == nil)
        // Small tolerance still detects right edge without self-collision.
        #expect(PointerDrag.edgeSnap(CGPoint(x: 1511.8, y: 400), displays: [laptop], tolerance: 0.4)?.action == .right)
    }

    @Test func anEdgeWithADisplayBeyondItIsntAScreenEdge() {
        let external = CGRect(x: 1512, y: -300, width: 2560, height: 1440)
        let displays = [laptop, external]
        #expect(PointerDrag.edgeSnap(CGPoint(x: 1511, y: 400), displays: displays) == nil)
        #expect(PointerDrag.edgeSnap(CGPoint(x: 1512, y: 400), displays: displays) == nil)
        #expect(PointerDrag.edgeSnap(CGPoint(x: 4071, y: 400), displays: displays)! == (.right, 1))
        #expect(PointerDrag.edgeSnap(CGPoint(x: 0, y: 400), displays: displays)! == (.left, 0))
        // Below the external display's bottom, the laptop's right edge is a screen edge again.
        #expect(PointerDrag.edgeSnap(CGPoint(x: 1511, y: 920), displays: [laptop, CGRect(x: 1512, y: -300, width: 2560, height: 1200)])?.action == .right)
    }
}

@Suite struct CornerDropTests {
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    /// The owner's external display, above the laptop.
    let above = CGRect(x: -521, y: -1440, width: 2560, height: 1440)

    func drop(_ x: CGFloat, _ y: CGFloat, _ displays: [CGRect]? = nil) -> SnapAction? {
        PointerDrag.edgeSnap(CGPoint(x: x, y: y), displays: displays ?? [laptop])?.action
    }

    @Test func theFourCornersSnapToQuarters() {
        #expect(drop(0, 0) == .topLeft)
        #expect(drop(1511, 0) == .topRight)
        #expect(drop(0, 981) == .bottomLeft)
        #expect(drop(1511, 981) == .bottomRight)
    }

    @Test func aCornerReachesAlongBothEdges() {
        // Along the left edge, near the top or bottom.
        #expect(drop(0, 35) == .topLeft)
        #expect(drop(0, 950) == .bottomLeft)
        // Along the top or bottom edge, near the left or right.
        #expect(drop(30, 0) == .topLeft)
        #expect(drop(1480, 981) == .bottomRight)
        // Past the corner along an edge: a half again, or nothing on the top and bottom edges.
        #expect(drop(0, 45) == .left)
        #expect(drop(60, 0) == nil)
        #expect(drop(700, 981) == nil)
    }

    @Test func withADisplayAboveTheTopCornersStillWorkAlongTheSides() {
        let displays = [laptop, above]
        // The top edge leads to the display above, so it isn't a screen edge...
        #expect(drop(30, 0, displays) == nil)
        // ...but the left and right edges are, near the top.
        #expect(drop(0, 10, displays) == .topLeft)
        #expect(drop(1511, 10, displays) == .topRight)
        #expect(drop(1511, 981, displays) == .bottomRight)
    }
}

@Suite struct QuarterSnapTests {
    let area = CGRect(x: 0, y: 37, width: 1512, height: 945)

    @Test func quartersFillTheirCorner() {
        #expect(Snap.frame(.topLeft, step: 0, in: area) == CGRect(x: 0, y: 37, width: 756, height: 472))
        #expect(Snap.frame(.topRight, step: 0, in: area) == CGRect(x: 756, y: 37, width: 756, height: 472))
        #expect(Snap.frame(.bottomLeft, step: 0, in: area) == CGRect(x: 0, y: 509, width: 756, height: 473))
        let br = Snap.frame(.bottomRight, step: 0, in: area)
        #expect(br.maxX == area.maxX && br.maxY == area.maxY)
    }

    @Test func quartersMeetWithoutOverlapping() {
        for area in [area, CGRect(x: 0, y: 33, width: 1511, height: 949), CGRect(x: -521, y: -1415, width: 2560, height: 1415)] {
            let tl = Snap.frame(.topLeft, step: 0, in: area), br = Snap.frame(.bottomRight, step: 0, in: area)
            #expect(tl.maxX == br.minX && tl.maxY == br.minY)
            #expect(br.maxX == area.maxX && br.maxY == area.maxY)
        }
    }

    @Test func pressingAQuarterAgainStaysThere() {
        let first = Snap.next(.topRight, current: CGRect(x: 100, y: 100, width: 500, height: 400), windowID: 1, in: area, last: nil)
        let memory = Snap.Memory(windowID: 1, action: .topRight, step: first.step, landed: first.frame)
        let again = Snap.next(.topRight, current: first.frame, windowID: 1, in: area, last: memory)
        #expect(again.frame == first.frame && again.step == 0)
    }

    @Test func whichSidesAreFlush() {
        #expect(SnapAction.allCases.filter(\.isRightSide) == [.right, .topRight, .bottomRight])
        #expect(SnapAction.allCases.filter(\.isBottom) == [.bottomLeft, .bottomRight])
        #expect(SnapAction.allCases.filter(\.cycles) == [.left, .right])
    }
}
