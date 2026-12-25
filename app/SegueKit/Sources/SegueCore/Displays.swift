import CoreGraphics

/// The order D steps through displays: left to right, then top to bottom
/// for displays that start at the same x; backward is ⌃⌘ , for a window.
public enum DisplayOrder {
    /// The display after `current` (an index into `displays`, nil when unknown) in that order,
    /// wrapping round; nil with fewer than two displays. An unknown current starts at the first.
    public static func next(from current: Int?, among displays: [CGRect], backward: Bool) -> Int? {
        guard displays.count > 1 else { return nil }
        let order = displays.indices.sorted { a, b in
            displays[a].minX != displays[b].minX ? displays[a].minX < displays[b].minX : displays[a].minY < displays[b].minY
        }
        guard let current, let position = order.firstIndex(of: current) else { return order[0] }
        let step = backward ? -1 : 1
        return order[(position + step + order.count) % order.count]
    }
}

/// Where a window goes on another display: the same place and size as fractions of
/// the visible area, kept inside it.
public enum DisplayMove {
    /// `window`'s frame on the display with visible area `to`, from the one with `from`. All
    /// in Accessibility coordinates.
    public static func frame(_ window: CGRect, from: CGRect, to: CGRect) -> CGRect {
        var moved = UnitFrame.frame(UnitFrame.fraction(of: window, in: from), in: to)
        moved.size.width = min(moved.width, to.width)
        moved.size.height = min(moved.height, to.height)
        moved.origin.x = min(max(moved.minX, to.minX), to.maxX - moved.width)
        moved.origin.y = min(max(moved.minY, to.minY), to.maxY - moved.height)
        return moved
    }
}

extension DisplayMove {
    /// The display `window` is on, an index into `displays`: the one holding its center, or
    /// failing that the one it overlaps most; nil when it's on none.
    public static func display(of window: CGRect, among displays: [CGRect]) -> Int? {
        if let index = DisplayPick.display(of: window, among: displays) { return index }
        func overlap(_ i: Int) -> CGFloat {
            let shared = displays[i].intersection(window)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return displays.indices.filter { overlap($0) > 0 }.max { overlap($0) < overlap($1) }
    }

    /// Where the move-to-display keys send `window`: the next display in
    /// `DisplayOrder`, or the previous one, and its frame there at the same place and size as
    /// fractions of the visible area. Nil with fewer than two displays. A window on no display
    /// goes to the first, fitted as if it came from there. All in Accessibility coordinates.
    public static func next(_ window: CGRect, among displays: [(frame: CGRect, visible: CGRect)],
                            backward: Bool) -> (index: Int, frame: CGRect)? {
        let current = display(of: window, among: displays.map(\.frame))
        guard let index = DisplayOrder.next(from: current, among: displays.map(\.frame), backward: backward) else { return nil }
        let to = displays[index].visible
        return (index, frame(window, from: current.map { displays[$0].visible } ?? to, to: to))
    }

    /// Where to put a window that an app kept bigger than asked (a minimum size) so it stays
    /// on the display: flush with the edge it ran past, or with the top left edge when it's
    /// bigger than the whole area. Nil when it's inside already. A point of slack either way.
    public static func keptInside(_ landed: CGRect, in area: CGRect) -> CGPoint? {
        func fit(_ start: CGFloat, _ length: CGFloat, _ areaMin: CGFloat, _ areaMax: CGFloat) -> CGFloat {
            if start + length > areaMax + 1 { return max(areaMin, areaMax - length) }
            if start < areaMin - 1 { return areaMin }
            return start
        }
        let origin = CGPoint(x: fit(landed.minX, landed.width, area.minX, area.maxX),
                             y: fit(landed.minY, landed.height, area.minY, area.maxY))
        return origin == landed.origin ? nil : origin
    }
}

public extension CGRect {
    /// Whether every coordinate of `self` and `other` lies within `tolerance`.
    func isClose(to other: CGRect, tolerance: CGFloat) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}
