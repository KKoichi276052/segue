import AppKit
import QuartzCore

/// Draws a stashed window's slide: an image of the window moving between
/// just past a screen edge and where it shows, in a transparent panel covering the display, so
/// the image is cut off at the edge as a window sliding off would be. The real window moves
/// only once, before or after the slide, so the slide costs what any layer animation costs.
public final class StashOverlay {
    private let panel: NSPanel
    private let imageLayer = CALayer()
    private var slideID = 0
    /// Set while a superseded slide's `done` runs, so its `finish()` leaves the overlay alone.
    private var keepsImage = false

    public init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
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
        view.layer?.addSublayer(imageLayer)
        panel.contentView = view
        imageLayer.contentsGravity = .resize
        imageLayer.shadowColor = CGColor(gray: 0, alpha: 1)
        imageLayer.shadowOpacity = 0.35
        imageLayer.shadowRadius = 18
        imageLayer.shadowOffset = CGSize(width: 0, height: -6)
    }

    /// Slides `image` from `from` to `to`, both in Accessibility coordinates, over the display
    /// whose whole frame (also Accessibility coordinates) is `display`. The image is on screen
    /// at `from` when this returns, so the real window can move away underneath it. `done`
    /// runs when the slide ends; the image stays until `finish`.
    public func slide(_ image: CGImage, from: CGRect, to: CGRect, display: CGRect, duration: Double, easeIn: Bool,
                      done: @escaping @MainActor () -> Void) {
        guard let screen = Self.screen(for: display) else { done(); return }
        func local(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX - display.minX, y: display.maxY - r.maxY, width: r.width, height: r.height)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(screen.frame, display: false)
        imageLayer.contents = image
        imageLayer.frame = local(from)
        CATransaction.commit()
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        CATransaction.flush()

        let end = local(to)
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: imageLayer.position)
        animation.toValue = NSValue(point: CGPoint(x: end.midX, y: end.midY))
        animation.duration = duration
        // Sliding in starts fast and settles, so it reads as quick; sliding out speeds up.
        animation.timingFunction = easeIn ? CAMediaTimingFunction(controlPoints: 0.5, 0, 0.9, 0.5)
                                          : CAMediaTimingFunction(controlPoints: 0.15, 0.85, 0.3, 1)
        slideID += 1
        let id = slideID
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.slideID != id else { done(); return }
                // A newer slide (another edge's) took the overlay, or it was taken away: the
                // caller still finishes its work (it frees the edge), but mustn't take away
                // the newer slide's image.
                self.keepsImage = true
                defer { self.keepsImage = false }
                done()
            }
        }
        imageLayer.position = CGPoint(x: end.midX, y: end.midY)
        imageLayer.add(animation, forKey: "slide")
        CATransaction.commit()
    }

    /// Takes the image away.
    public func finish() {
        guard !keepsImage else { return }
        slideID += 1
        imageLayer.removeAnimation(forKey: "slide")
        panel.orderOut(nil)
        imageLayer.contents = nil
    }

    private static func screen(for display: CGRect) -> NSScreen? {
        guard let primary = NSScreen.screens.first else { return nil }
        return NSScreen.screens.first { s in
            CGRect(x: s.frame.minX, y: primary.frame.height - s.frame.maxY, width: s.frame.width, height: s.frame.height) == display
        }
    }
}
