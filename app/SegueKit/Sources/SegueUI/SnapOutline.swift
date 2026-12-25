import AppKit
import QuartzCore

/// Where a moved window will land if let go now: a translucent rounded
/// rectangle over that half of the screen, as macOS shows when a window is dragged to the edge.
/// It sits just behind the window being moved, so the window stays in view on top of it.
public final class SnapOutline {
    private let panel: NSPanel
    private let box = CALayer()
    private var shown: CGRect?

    public init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        let view = NSView()
        view.wantsLayer = true
        view.layer?.addSublayer(box)
        panel.contentView = view
        box.cornerRadius = 12
        box.cornerCurve = .continuous
        box.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        box.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
        box.borderWidth = 1
        box.shadowColor = CGColor(gray: 0, alpha: 1)
        box.shadowOpacity = 0.25
        box.shadowRadius = 10
    }

    /// Shows the outline at `rect` (Accessibility coordinates) behind window `behind`, or hides
    /// it when `rect` is nil.
    public func show(_ rect: CGRect?, behind windowNumber: Int?) {
        guard rect != shown else { return }
        shown = rect
        guard let rect, let primary = NSScreen.screens.first else {
            panel.orderOut(nil)
            return
        }
        // A little inside the area, so its edge reads as an outline and not the screen's edge.
        let inset: CGFloat = 6
        let cocoa = CGRect(x: rect.minX, y: primary.frame.height - rect.maxY, width: rect.width, height: rect.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(cocoa, display: false)
        box.frame = CGRect(origin: .zero, size: cocoa.size).insetBy(dx: inset, dy: inset)
        box.shadowPath = CGPath(roundedRect: box.bounds, cornerWidth: box.cornerRadius, cornerHeight: box.cornerRadius, transform: nil)
        CATransaction.commit()
        if let windowNumber {
            panel.order(.below, relativeTo: windowNumber)
        } else {
            panel.orderFrontRegardless()
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.12
        box.add(fade, forKey: "fade")
    }
}
