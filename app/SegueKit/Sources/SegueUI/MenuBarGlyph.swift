import AppKit

/// Segue's mark for the menu bar: the route S ending in a dot, as a template image so the
/// menu bar tints it. The dot carries the state: solid when running, a triangle when
/// something needs attention.
///
/// Geometry is app/Branding/segue-menubar-template.svg (a 312-unit viewBox starting at 100,
/// the mark 8 units right of centre), drawn in a 340-unit box so it sits at about the size of
/// the system's menu bar symbols.
enum MenuBarGlyph {
    enum Variant {
        case running, warning
    }

    static func image(_ variant: Variant) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            let transform = NSAffineTransform()
            transform.scale(by: rect.width / 340)
            transform.translateX(by: -78, yBy: -86)
            transform.concat()
            NSColor.black.set()
            route().stroke()
            dot(variant)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = switch variant {
        case .running: "Segue"
        case .warning: L("Segue, needs attention")
        }
        return image
    }

    /// The S: a top bar, a half turn left, a middle bar, a half turn right, a bottom bar
    /// that stops short of the dot.
    private static func route() -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 352, y: 150))
        path.line(to: NSPoint(x: 200, y: 150))
        // y points down here, so angle 270 is the top of a circle and 90 the bottom.
        path.appendArc(withCenter: NSPoint(x: 200, y: 203), radius: 53, startAngle: 270, endAngle: 90, clockwise: true)
        path.line(to: NSPoint(x: 312, y: 256))
        path.appendArc(withCenter: NSPoint(x: 312, y: 309), radius: 53, startAngle: 270, endAngle: 90, clockwise: false)
        path.line(to: NSPoint(x: 236, y: 362))
        path.lineWidth = 56
        path.lineCapStyle = .round
        return path
    }

    private static func dot(_ variant: Variant) {
        let centre = NSPoint(x: 150, y: 362)
        switch variant {
        case .running:
            NSBezierPath(ovalIn: square(centre, radius: 30)).fill()
        case .warning:
            let radius: CGFloat = 46
            let triangle = NSBezierPath()
            for (index, degrees) in [-90.0, 30.0, 150.0].enumerated() {
                let angle = degrees * .pi / 180
                let point = NSPoint(x: centre.x + radius * cos(angle), y: centre.y + 4 + radius * sin(angle))
                if index == 0 { triangle.move(to: point) } else { triangle.line(to: point) }
            }
            triangle.close()
            triangle.lineWidth = 12
            triangle.lineJoinStyle = .round
            triangle.fill()
            triangle.stroke()
        }
    }

    private static func square(_ centre: NSPoint, radius: CGFloat) -> NSRect {
        NSRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
    }
}
