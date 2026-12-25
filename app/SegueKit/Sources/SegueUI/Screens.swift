import AppKit

/// Which display to use.
public enum Screens {
    /// The screen that contains most of a rect given in Accessibility coordinates (top-left
    /// origin of the primary display, y down), such as a window's frame.
    public static func screen(containingAXRect rect: CGRect) -> NSScreen? {
        guard let primary = NSScreen.screens.first else { return nil }
        let cocoa = CGRect(x: rect.minX, y: primary.frame.height - rect.maxY, width: rect.width, height: rect.height)
        return NSScreen.screens.max { a, b in area(a.frame.intersection(cocoa)) < area(b.frame.intersection(cocoa)) }
            .flatMap { area($0.frame.intersection(cocoa)) > 0 ? $0 : nil }
    }

    public static func withPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }

    private static func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
}
