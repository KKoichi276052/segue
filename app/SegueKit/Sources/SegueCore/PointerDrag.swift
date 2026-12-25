import CoreGraphics

/// Moving and resizing the window under the pointer while holding a modifier, with no click.
/// Holding the move modifiers (⌃⌥) and moving the pointer moves
/// the window; holding the resize modifiers (⌃⌥⇧) resizes it from the corner nearest the
/// pointer. Coordinates are Accessibility ones: top-left origin, y pointing down.
public enum PointerDrag {
    public enum Mode: String, Sendable {
        case move, resize
    }

    public enum Corner: Sendable {
        case topLeft, topRight, bottomLeft, bottomRight

        var isLeft: Bool { self == .topLeft || self == .bottomLeft }
        var isTop: Bool { self == .topLeft || self == .topRight }
    }

    /// The smallest size Segue asks for; apps with a larger minimum keep theirs.
    public static let minimumSize = CGSize(width: 100, height: 50)

    /// Which mode the held modifiers ask for. Only the exact set counts, so ⌃⌥⌘ is
    /// neither ⌃⌥ nor ⌃⌥⇧.
    public static func mode(for held: Set<HotkeySpec.Modifier>, move: Set<HotkeySpec.Modifier>?,
                            resize: Set<HotkeySpec.Modifier>?) -> Mode? {
        if let move, held == move { return .move }
        if let resize, held == resize { return .resize }
        return nil
    }

    public static func nearestCorner(of frame: CGRect, to point: CGPoint) -> Corner {
        let left = point.x < frame.midX
        let top = point.y < frame.midY
        switch (left, top) {
        case (true, true): return .topLeft
        case (false, true): return .topRight
        case (true, false): return .bottomLeft
        case (false, false): return .bottomRight
        }
    }

    public static func moved(_ start: CGRect, by delta: CGPoint) -> CGRect {
        start.offsetBy(dx: delta.x, dy: delta.y).integral
    }

    /// `start` with `corner` dragged by `delta` and the opposite corner kept where it was.
    /// Never smaller than `minimum`.
    public static func resized(_ start: CGRect, from corner: Corner, by delta: CGPoint,
                               minimum: CGSize = minimumSize) -> CGRect {
        let width = max(minimum.width, start.width + (corner.isLeft ? -delta.x : delta.x)).rounded()
        let height = max(minimum.height, start.height + (corner.isTop ? -delta.y : delta.y)).rounded()
        return anchored(CGSize(width: width, height: height), start: start, corner: corner)
    }

    /// Where a window of `size` goes so the corner opposite `corner` stays where it was in
    /// `start`: an app that kept the window larger than asked mustn't push that corner away.
    public static func anchored(_ size: CGSize, start: CGRect, corner: Corner) -> CGRect {
        CGRect(x: (corner.isLeft ? start.maxX - size.width : start.minX).rounded(),
               y: (corner.isTop ? start.maxY - size.height : start.minY).rounded(),
               width: size.width, height: size.height)
    }

    /// Follows the modifiers, keys and pointer, and says when to grab a window, drag it and
    /// let it go.
    ///
    /// Holding the modifiers alone does nothing: a window is grabbed only once the pointer
    /// moves `threshold` points, so ⌃⌥ on the way to a drawer key (⌃⌥ H) neither moves nor
    /// focuses anything. Any key or click while modifiers are held lets go and stops dragging
    /// until every modifier is up.
    public struct Tracker: Sendable {
        public enum Action: Equatable, Sendable {
            /// Grab the window under `at` (where the modifiers went down) in `mode`.
            case grab(Mode, at: CGPoint)
            /// The pointer is now `by` away from where the window was grabbed.
            case drag(by: CGPoint)
            /// The modifiers were let go during a move, with the pointer at `at`: let go of the
            /// window, snapping it to a half if the pointer is at a screen edge.
            case drop(at: CGPoint)
            case release
        }

        public var move: Set<HotkeySpec.Modifier>?
        public var resize: Set<HotkeySpec.Modifier>?
        public var threshold: CGFloat

        public private(set) var mode: Mode?
        public private(set) var grabbed = false
        /// A key or click came while modifiers were held; nothing moves until they're all up.
        public private(set) var disarmed = false
        public private(set) var held: Set<HotkeySpec.Modifier> = []
        private var origin: CGPoint = .zero
        private var pointer: CGPoint = .zero

        public init(move: Set<HotkeySpec.Modifier>?, resize: Set<HotkeySpec.Modifier>?, threshold: CGFloat = 4) {
            self.move = move
            self.resize = resize
            self.threshold = threshold
        }

        /// Whether pointer moves matter right now; when false they can be ignored cheaply.
        public var isArmed: Bool { mode != nil && !disarmed }

        public mutating func modifiersChanged(_ modifiers: Set<HotkeySpec.Modifier>, at point: CGPoint) -> [Action] {
            let letGoOfKeys = modifiers.isStrictSubset(of: held)
            held = modifiers
            if modifiers.isEmpty { disarmed = false }
            let next = PointerDrag.mode(for: modifiers, move: move, resize: resize)
            guard next != mode else { return [] }
            // Changing mode (adding ⇧) lets go and starts again from here, so a move can turn
            // into a resize without letting go of the keys. Letting go of a move's keys drops
            // the window where the pointer is.
            let drops = mode == .move && next == nil && letGoOfKeys
            let actions: [Action] = grabbed ? [drops ? .drop(at: point) : .release] : []
            grabbed = false
            mode = next
            origin = point
            pointer = point
            return actions
        }

        public mutating func pointerMoved(to point: CGPoint) -> [Action] {
            guard let mode, !disarmed else { return [] }
            pointer = point
            let delta = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            if grabbed { return [.drag(by: delta)] }
            guard (delta.x * delta.x + delta.y * delta.y).squareRoot() >= threshold else { return [] }
            grabbed = true
            return [.grab(mode, at: origin), .drag(by: delta)]
        }

        /// A key or a mouse button went down.
        public mutating func keyOrClick() -> [Action] {
            guard !held.isEmpty else { return [] }
            disarmed = true
            guard grabbed else { return [] }
            grabbed = false
            return [.release]
        }

        /// Forgets everything (turning the feature off).
        public mutating func reset() -> [Action] {
            let actions: [Action] = grabbed ? [.release] : []
            self = Tracker(move: move, resize: resize, threshold: threshold)
            return actions
        }
    }
}

extension PointerDrag {
    /// The window under `point`, from on-screen windows front to back, or nil when the
    /// frontmost thing there isn't an ordinary window (the Dock, the menu bar, a menu).
    /// Windows of `ownPID` (Segue's overlays) and invisible ones are looked through.
    public static func windowUnder(_ point: CGPoint, frontToBack windows: [ServerWindow], ownPID: Int32) -> ServerWindow? {
        guard let front = windows.first(where: { $0.pid != ownPID && $0.alpha > 0 && $0.bounds.contains(point) }),
              front.layer == 0 else { return nil }
        return front
    }
}

extension PointerDrag {
    /// How far from a screen corner, along the edge, the pointer still counts as in the corner.
    public static let cornerSize: CGFloat = 40

    /// Where a window dropped at `pointer` snaps, as in macOS: a quarter when the
    /// pointer is in a corner of the screen, the left or right half at the left or right edge.
    /// An edge with another display beyond it isn't a screen edge: the pointer passes through
    /// it. A corner is where a screen edge meets the display's top or bottom (or its left or
    /// right), within `cornerSize`, so the top-left corner of a laptop with a display above it
    /// still counts along its left edge. `displays` are whole display frames; returns the index
    /// of the display too.
    public static func edgeSnap(_ pointer: CGPoint, displays: [CGRect], tolerance: CGFloat = 2,
                                cornerSize: CGFloat = cornerSize) -> (action: SnapAction, display: Int)? {
        guard let index = displays.firstIndex(where: { $0.insetBy(dx: -0.5, dy: -0.5).contains(pointer) }) else { return nil }
        let onOtherDisplay = { (p: CGPoint) in
            displays.indices.contains { $0 != index && displays[$0].insetBy(dx: -0.5, dy: -0.5).contains(p) }
        }
        let f = displays[index], p = pointer
        let left = p.x <= f.minX + tolerance && !onOtherDisplay(CGPoint(x: f.minX - tolerance - 1, y: p.y))
        let right = p.x >= f.maxX - 1 - tolerance && !onOtherDisplay(CGPoint(x: f.maxX + tolerance, y: p.y))
        let top = p.y <= f.minY + tolerance && !onOtherDisplay(CGPoint(x: p.x, y: f.minY - tolerance - 1))
        let bottom = p.y >= f.maxY - 1 - tolerance && !onOtherDisplay(CGPoint(x: p.x, y: f.maxY + tolerance))
        let nearLeft = p.x <= f.minX + cornerSize, nearRight = p.x >= f.maxX - 1 - cornerSize
        let nearTop = p.y <= f.minY + cornerSize, nearBottom = p.y >= f.maxY - 1 - cornerSize
        let action: SnapAction? =
            (left && nearTop) || (top && nearLeft) ? .topLeft
            : (right && nearTop) || (top && nearRight) ? .topRight
            : (left && nearBottom) || (bottom && nearLeft) ? .bottomLeft
            : (right && nearBottom) || (bottom && nearRight) ? .bottomRight
            : left ? .left
            : right ? .right
            : nil
        return action.map { ($0, index) }
    }
}
