// Draws the background of the DMG's Finder window: the drag instruction and an arrow from
// Segue to Applications, in the app icon's colors. release.sh runs it:
//
//   swift app/scripts/dmg-background.swift <out.png> <out@2x.png>
//
// The icon places in app/scripts/dmg-settings.py must match `appX`, `applicationsX` and `iconY`.
import AppKit

let size = CGSize(width: 640, height: 400)
let appX: CGFloat = 170, applicationsX: CGFloat = 470, iconY: CGFloat = 196  // icon centers, from the top
let paper = NSColor(srgbRed: 0.988, green: 0.988, blue: 0.980, alpha: 1)    // the icon's #fcfcfa
let ink = NSColor(srgbRed: 0.078, green: 0.078, blue: 0.075, alpha: 1)      // #141413
let quiet = NSColor(srgbRed: 0.42, green: 0.41, blue: 0.39, alpha: 1)
let rule = NSColor(srgbRed: 0.851, green: 0.839, blue: 0.808, alpha: 1)     // the icon's grid, #d9d6ce
let teal = NSColor(srgbRed: 0.071, green: 0.647, blue: 0.580, alpha: 1)     // #12a594

func draw(scale: CGFloat, to path: String) throws {
    guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                              bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    ctx.scaleBy(x: scale, y: scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    // Flipped, so y is measured from the top as in Finder's icon positions.
    let flip = NSAffineTransform()
    flip.translateX(by: 0, yBy: size.height)
    flip.scaleX(by: 1, yBy: -1)
    flip.concat()

    paper.setFill()
    NSRect(origin: .zero, size: size).fill()

    let centered = NSMutableParagraphStyle()
    centered.alignment = .center
    func text(_ string: String, y: CGFloat, font: NSFont, color: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: centered]
        // Drawn in an unflipped context: flip back around the line.
        NSGraphicsContext.saveGraphicsState()
        let undo = NSAffineTransform()
        undo.translateX(by: 0, yBy: y + font.pointSize)
        undo.scaleX(by: 1, yBy: -1)
        undo.concat()
        (string as NSString).draw(in: NSRect(x: 0, y: 0, width: size.width, height: font.pointSize * 1.5), withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
    }
    text("Drag Segue to Applications", y: 40, font: .systemFont(ofSize: 22, weight: .semibold), color: ink)
    text("Or open it here: Segue offers to move itself.", y: 76, font: .systemFont(ofSize: 13), color: quiet)

    // The arrow: Segue's dashed route with its dot, between the two icons (128 pt wide).
    let start = CGPoint(x: appX + 84, y: iconY), end = CGPoint(x: applicationsX - 84, y: iconY)
    let line = NSBezierPath()
    line.move(to: CGPoint(x: start.x + 12, y: start.y))
    line.line(to: CGPoint(x: end.x - 6, y: end.y))
    line.lineWidth = 4
    line.lineCapStyle = .round
    line.setLineDash([1, 10], count: 2, phase: 0)
    teal.setStroke()
    line.stroke()
    let head = NSBezierPath()
    head.move(to: CGPoint(x: end.x - 14, y: end.y - 12))
    head.line(to: CGPoint(x: end.x, y: end.y))
    head.line(to: CGPoint(x: end.x - 14, y: end.y + 12))
    head.lineWidth = 4
    head.lineCapStyle = .round
    head.lineJoinStyle = .round
    head.stroke()
    teal.withAlphaComponent(0.22).setFill()
    NSBezierPath(ovalIn: NSRect(x: start.x - 9, y: start.y - 9, width: 18, height: 18)).fill()
    teal.setFill()
    NSBezierPath(ovalIn: NSRect(x: start.x - 5, y: start.y - 5, width: 10, height: 10)).fill()

    // A hairline under the header, like the icon's grid.
    let divider = NSBezierPath()
    divider.move(to: CGPoint(x: 48, y: 114))
    divider.line(to: CGPoint(x: size.width - 48, y: 114))
    divider.lineWidth = 1
    divider.setLineDash([6, 5], count: 2, phase: 0)
    rule.setStroke()
    divider.stroke()

    NSGraphicsContext.restoreGraphicsState()
    guard let cgImage = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = size  // points, so the 2x image is marked 144 dpi
    guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: URL(fileURLWithPath: path))
}

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: dmg-background.swift <out.png> <out@2x.png>\n".utf8))
    exit(2)
}
try draw(scale: 1, to: arguments[arguments.startIndex])
try draw(scale: 2, to: arguments[arguments.startIndex + 1])
