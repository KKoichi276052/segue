import CoreGraphics
import Testing
@testable import SegueCore

@Suite struct SnapTests {
    /// A 1512 × 945 visible area below a 37 pt menu bar.
    let area = CGRect(x: 0, y: 37, width: 1512, height: 945)

    @Test func halvesAndFull() {
        #expect(Snap.frame(.left, step: 0, in: area) == CGRect(x: 0, y: 37, width: 756, height: 945))
        #expect(Snap.frame(.right, step: 0, in: area) == CGRect(x: 756, y: 37, width: 756, height: 945))
        #expect(Snap.frame(.full, step: 0, in: area) == area)
    }

    @Test func rightPartsEndAtTheRightEdge() {
        for step in 0..<3 {
            #expect(Snap.frame(.right, step: step, in: area).maxX == area.maxX)
        }
        #expect(Snap.frame(.right, step: 1, in: area).width == 1008)
        #expect(Snap.frame(.right, step: 2, in: area).width == 504)
    }

    @Test func aWindowAnywhereStartsAtHalf() {
        let next = Snap.next(.left, current: CGRect(x: 200, y: 100, width: 800, height: 600), windowID: 1, in: area, last: nil)
        #expect(next.step == 0)
        #expect(next.frame == Snap.frame(.left, step: 0, in: area))
    }

    @Test func pressingAgainCyclesHalfTwoThirdsOneThird() {
        var current = CGRect(x: 200, y: 100, width: 800, height: 600)
        var steps: [Int] = []
        var memory: Snap.Memory?
        for _ in 0..<4 {
            let next = Snap.next(.left, current: current, windowID: 7, in: area, last: memory)
            steps.append(next.step)
            current = next.frame
            memory = .init(windowID: 7, action: .left, step: next.step, landed: next.frame)
        }
        #expect(steps == [0, 1, 2, 0])
    }

    @Test func aWindowAlreadyAtAStepContinuesWithoutMemory() {
        let twoThirds = Snap.frame(.right, step: 1, in: area)
        #expect(Snap.next(.right, current: twoThirds, windowID: 1, in: area, last: nil).step == 2)
    }

    @Test func snapAndFillKeepsAWindowAlreadyAtAStep() {
        // ⇧ with a snap key: a window already there stays, with or without memory.
        let twoThirds = Snap.frame(.right, step: 1, in: area)
        let kept = Snap.next(.right, current: twoThirds, windowID: 1, in: area, last: nil, staysAtStep: true)
        #expect(kept.step == 1)
        #expect(kept.frame == twoThirds)
        // Kept wider by the app: memory knows its step.
        let wide = CGRect(x: 0, y: 37, width: 1100, height: 945)
        let memory = Snap.Memory(windowID: 3, action: .left, step: 1, landed: wide)
        #expect(Snap.next(.left, current: wide, windowID: 3, in: area, last: memory, staysAtStep: true).step == 1)
        // Anywhere else, it snaps to ½ as the snap key does.
        let loose = CGRect(x: 200, y: 100, width: 800, height: 600)
        #expect(Snap.next(.left, current: loose, windowID: 1, in: area, last: nil, staysAtStep: true).frame
            == Snap.frame(.left, step: 0, in: area))
    }

    @Test func memoryCoversAnAppThatKeptItWider() {
        // Asked for ⅓ (504 pt) but the app's minimum width is 574: it landed wider.
        let landed = CGRect(x: 0, y: 37, width: 574, height: 945)
        let memory = Snap.Memory(windowID: 3, action: .left, step: 2, landed: landed)
        #expect(Snap.next(.left, current: landed, windowID: 3, in: area, last: memory).step == 0)
        // Without memory it isn't recognized as any step, so it starts again at ½ too.
        #expect(Snap.next(.left, current: landed, windowID: 3, in: area, last: nil).step == 0)
        // Clamped at ⅔: memory moves it on to ⅓, where position alone wouldn't know.
        let wide = CGRect(x: 0, y: 37, width: 1100, height: 945)
        let atTwoThirds = Snap.Memory(windowID: 3, action: .left, step: 1, landed: wide)
        #expect(Snap.next(.left, current: wide, windowID: 3, in: area, last: atTwoThirds).step == 2)
    }

    @Test func memoryIsForTheSameWindowKeyAndPlace() {
        let half = Snap.frame(.left, step: 0, in: area)
        let memory = Snap.Memory(windowID: 3, action: .left, step: 0, landed: half)
        // Another window at the same frame is still recognized by its frame.
        #expect(Snap.next(.left, current: half, windowID: 4, in: area, last: memory).step == 1)
        // The other key starts its own cycle.
        #expect(Snap.next(.right, current: half, windowID: 3, in: area, last: memory).step == 0)
        // Moved by hand since: starts again.
        let moved = half.offsetBy(dx: 40, dy: 0)
        #expect(Snap.next(.left, current: moved, windowID: 3, in: area, last: memory).step == 0)
    }

    @Test func fullAlwaysFills() {
        let next = Snap.next(.full, current: area, windowID: 1, in: area, last: nil)
        #expect(next.frame == area)
    }

    @Test func otherDisplayOrigins() {
        // An external display to the left of the primary one, in top-left coordinates.
        let external = CGRect(x: -2560, y: -400, width: 2560, height: 1415)
        #expect(Snap.frame(.left, step: 0, in: external) == CGRect(x: -2560, y: -400, width: 1280, height: 1415))
        #expect(Snap.frame(.right, step: 2, in: external).maxX == 0)
    }
}
