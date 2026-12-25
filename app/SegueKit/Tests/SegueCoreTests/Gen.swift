import CoreGraphics
@testable import SegueCore

/// Seeded random input for the regression properties (`…RegressionProperties.swift`). A test
/// takes a seed as its argument, so a failure names the seed, and running it again gives the
/// same input.
struct Gen: RandomNumberGenerator {
    /// The inputs each property is tried with.
    static let seeds: Range<UInt64> = 0..<100

    private var state: UInt64

    init(_ seed: UInt64) { state = seed }

    /// SplitMix64.
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int { .random(in: range, using: &self) }
    mutating func bool() -> Bool { .random(using: &self) }
    mutating func pick<T>(_ values: [T]) -> T { values[int(0...values.count - 1)] }
    mutating func fraction(_ range: ClosedRange<CGFloat>) -> CGFloat { .random(in: range, using: &self) }
    /// A whole number of points.
    mutating func points(_ range: ClosedRange<Int>) -> CGFloat { CGFloat(int(range)) }
    /// Some of `values`, in a random order.
    mutating func some<T>(_ values: [T], atLeast: Int = 0) -> [T] {
        Array(values.shuffled(using: &self).prefix(int(atLeast...values.count)))
    }

    /// A lowercase word.
    mutating func word(_ length: ClosedRange<Int> = 4...8) -> String {
        String((0..<int(length)).map { _ in pick(Array("abcdefghijklmnopqrstuvwxyz")) })
    }

    /// A display, and the part of it under the menu bar.
    mutating func display(at origin: CGPoint = .zero) -> (frame: CGRect, visible: CGRect) {
        let frame = CGRect(x: origin.x, y: origin.y, width: points(1200...3840), height: points(800...2160))
        let menuBar = points(24...38)
        return (frame, CGRect(x: frame.minX, y: frame.minY + menuBar, width: frame.width, height: frame.height - menuBar))
    }

    /// A display touching `display` along a random side.
    mutating func neighbor(of display: CGRect) -> (frame: CGRect, visible: CGRect) {
        var other = self.display()
        let alongX = display.minX + points(Int(-other.frame.width) + 1...Int(display.width) - 1)
        let alongY = display.minY + points(Int(-other.frame.height) + 1...Int(display.height) - 1)
        let origin = pick([
            CGPoint(x: display.minX - other.frame.width, y: alongY), CGPoint(x: display.maxX, y: alongY),
            CGPoint(x: alongX, y: display.minY - other.frame.height), CGPoint(x: alongX, y: display.maxY),
        ])
        other.visible = other.visible.offsetBy(dx: origin.x, dy: origin.y)
        other.frame.origin = origin
        return other
    }

    /// A window's frame somewhere inside `area`.
    mutating func frame(in area: CGRect) -> CGRect {
        let width = points(100...Int(area.width)), height = points(100...Int(area.height))
        return CGRect(x: area.minX + points(0...Int(area.width - width)), y: area.minY + points(0...Int(area.height - height)),
                      width: width, height: height)
    }

    func window(_ id: WindowID, pid: Int32 = 1, app: String = "App", bundleID: String? = nil, title: String = "",
                frame: CGRect = CGRect(x: 0, y: 0, width: 800, height: 600), minimized: Bool = false, onScreen: Bool = true,
                accessible: Bool = true) -> WindowInfo {
        WindowInfo(id: id, pid: pid, appName: app, bundleID: bundleID, title: title, frame: frame, isMinimized: minimized,
                   isAppHidden: false, isOnScreen: onScreen, hasAccessibilityElement: accessible)
    }
}
