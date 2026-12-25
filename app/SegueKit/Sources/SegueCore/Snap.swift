import CoreGraphics

/// Global window snapping: the focused window to the left or right part of
/// its display, a quarter of it, or the whole visible area. Pressing left or right again cycles
/// the width through ½, ⅔ and ⅓, as Rectangle and Raycast do; quarters and full don't cycle.
public enum SnapAction: String, CaseIterable, Sendable {
    case left, right, full, topLeft, topRight, bottomLeft, bottomRight

    /// Whether pressing it again cycles through ½, ⅔ and ⅓.
    public var cycles: Bool { self == .left || self == .right }
    /// A part against the right edge, kept flush with it when the app keeps it wider.
    public var isRightSide: Bool { self == .right || self == .topRight || self == .bottomRight }
    /// A part against the bottom edge, kept flush with it when the app keeps it taller.
    public var isBottom: Bool { self == .bottomLeft || self == .bottomRight }
}

public enum Snap {
    /// The widths a left or right press cycles through, as fractions of the visible width.
    public static let cycle: [CGFloat] = [1.0 / 2, 2.0 / 3, 1.0 / 3]

    /// What Segue last did, so the next press of the same key continues the cycle even when
    /// the app kept the window wider than asked (a minimum size).
    public struct Memory: Equatable, Sendable {
        public var windowID: UInt32?
        public var action: SnapAction
        public var step: Int
        /// The window's frame right after the snap, as the app left it.
        public var landed: CGRect

        public init(windowID: UInt32?, action: SnapAction, step: Int, landed: CGRect) {
            self.windowID = windowID
            self.action = action
            self.step = step
            self.landed = landed
        }
    }

    /// The frame for `action` at `step` of the cycle, in `area` (the display's visible area,
    /// top-left origin). Whole points; a right part ends exactly at the right edge.
    public static func frame(_ action: SnapAction, step: Int, in area: CGRect) -> CGRect {
        switch action {
        case .full:
            return area.integral
        case .left, .right:
            let width = (area.width * cycle[((step % cycle.count) + cycle.count) % cycle.count]).rounded()
            let x = action == .left ? area.minX : area.maxX - width
            return CGRect(x: x.rounded(), y: area.minY.rounded(), width: width, height: area.height.rounded())
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            // The left and top quarters take the smaller half of an odd size, so the four
            // meet without overlapping.
            let left = (area.width / 2).rounded(.down), top = (area.height / 2).rounded(.down)
            let width = action.isRightSide ? area.width.rounded() - left : left
            let height = action.isBottom ? area.height.rounded() - top : top
            let x = action.isRightSide ? area.minX + left : area.minX
            let y = action.isBottom ? area.minY + top : area.minY
            return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
        }
    }

    /// Which step of `action`'s cycle a window at `current` is at, or nil. Position and height
    /// must match within `tolerance`, and so must the width.
    static func step(of current: CGRect, _ action: SnapAction, in area: CGRect, tolerance: CGFloat = 2) -> Int? {
        let steps = action.cycles ? Array(cycle.indices) : [0]
        return steps.first { current.isClose(to: frame(action, step: $0, in: area), tolerance: tolerance) }
    }

    /// The next frame and its step. The same window pressed again with the same key, still
    /// where the last snap left it, goes on to the next step; so does a window already at a
    /// step. Anything else starts at ½ (or fills, for full). `staysAtStep`, for ⇧ with a snap
    /// key: a window already at a step stays at it instead.
    public static func next(_ action: SnapAction, current: CGRect, windowID: UInt32?, in area: CGRect,
                            last: Memory?, staysAtStep: Bool = false, tolerance: CGFloat = 2) -> (frame: CGRect, step: Int) {
        guard action.cycles else { return (frame(action, step: 0, in: area), 0) }
        let advance = staysAtStep ? 0 : 1
        let step: Int
        if let last, last.action == action, last.windowID == windowID,
           current.isClose(to: last.landed, tolerance: tolerance) {
            step = (last.step + advance) % cycle.count
        } else if let at = self.step(of: current, action, in: area, tolerance: tolerance) {
            step = (at + advance) % cycle.count
        } else {
            step = 0
        }
        return (frame(action, step: step, in: area), step)
    }
}

extension SnapAction {
    /// Leaves room beside the window to fill: every part but the whole display.
    public var leavesRoom: Bool { self != .full }
}

/// ⇧ with a snap key snaps the window (or keeps it where that key already put it), then opens
/// snap assist beside it.
public enum SnapFillKeys {
    /// ⇧ added to each snap key that leaves room beside the window. A snap key that's off or
    /// already has ⇧ gets none, nor does one whose ⇧ version is one of Segue's other keys
    /// (`taken`), such as a display key set to ⌃⇧⌘ H.
    public static func keys(snap: [SnapAction: HotkeySpec], taken: [HotkeySpec]) -> [SnapAction: HotkeySpec] {
        var keys: [SnapAction: HotkeySpec] = [:]
        for action in SnapAction.allCases where action.leavesRoom {
            guard var spec = snap[action], !spec.modifiers.contains(.shift) else { continue }
            spec.modifiers.insert(.shift)
            guard !taken.contains(spec), !snap.values.contains(spec), !keys.values.contains(spec) else { continue }
            keys[action] = spec
        }
        return keys
    }
}
