import AppKit
import QuartzCore
import SegueCore

/// A tour card's small looping animation: a sketch of the gesture and
/// what it does, with the card's own keys pressing in time underneath.
///
/// Each frame is drawn from scratch as a function of where it is in the loop, in system
/// colors, so it follows light and dark mode and the accent color, and it has no text to
/// translate beyond the keys and a workspace number. With Reduce Motion on it holds one
/// frame, the one that explains the gesture best. The clock runs only while the panel is on
/// screen. Not recorded clips: they'd go stale when the switchers change, and show default keys.
final class TourIllustration: NSView {
    /// The scenes are drawn in a 260 × 100 sketch and shown at twice that (owner, 2026-11-20:
    /// big enough to read at a glance).
    private static let scale: CGFloat = 2
    private static let sketch = CGSize(width: 260, height: 100)
    static let width: CGFloat = sketch.width * scale
    private static let stageHeight: CGFloat = sketch.height * scale
    private static let capHeight: CGFloat = 24
    private static let capGap: CGFloat = 8

    private var scene: TourScene?
    /// The keycaps, such as ["⌘", "Tab"]; the launcher adds ↩.
    private var caps: [String] = []
    private var startTime = CACurrentMediaTime()
    private var link: CADisplayLink?
    /// Draws this point of the loop (0...1) instead of following the clock.
    var pinnedPhase: CGFloat? {
        didSet { updateClock(); needsDisplay = true }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.stageHeight))
        setAccessibilityElement(false)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    isolated deinit {
        link?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    /// Shows `scene` with `keys` ("⌘ Tab"), from the start of its loop when the scene changes.
    func show(_ scene: TourScene?, keys: String?) {
        var caps = keys.map { $0.split(separator: " ").map(String.init) } ?? []
        if !caps.isEmpty {
            switch scene {
            case .launcher, .fill: caps.append("↩")
            default: break
            }
        }
        guard scene != self.scene || caps != self.caps else { return }
        if scene != self.scene { startTime = CACurrentMediaTime() }
        self.scene = scene
        self.caps = caps
        isHidden = scene == nil
        // VoiceOver reads the keys here, where the keycaps are drawn; on the last card, each
        // step's.
        setAccessibilityRole(.staticText)
        if case .finished(let recap, _) = scene {
            setAccessibilityElement(true)
            setAccessibilityLabel(recap.map(\.spoken).joined(separator: ". "))
        } else {
            setAccessibilityElement(scene != nil && keys != nil)
            setAccessibilityLabel(keys.map { L("Keys: \($0)") })
        }
        invalidateIntrinsicContentSize()
        updateClock()
        needsDisplay = true
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        guard scene != nil else { return NSSize(width: Self.width, height: 0) }
        return NSSize(width: Self.width,
                      height: Self.stageHeight + (caps.isEmpty ? 0 : Self.capGap + Self.capHeight))
    }

    // MARK: Clock

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The fixed point to draw, when there is one.
    private var stillPhase: CGFloat? {
        if let pinnedPhase { return pinnedPhase }
        guard reduceMotion, let scene else { return nil }
        return Self.stillPoint(scene)
    }

    private func updateClock() {
        let onScreen = window?.occlusionState.contains(.visible) == true
        let run = scene != nil && stillPhase == nil && onScreen && !playedOut
        if run, link == nil {
            let link = displayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
            link.add(to: .main, forMode: .common)
            self.link = link
        } else if !run, let link {
            link.invalidate()
            self.link = nil
        }
    }

    @objc private func tick() {
        needsDisplay = true
        if playedOut { updateClock() }
    }

    /// A scene that plays once has reached its end.
    private var playedOut: Bool {
        guard let scene, !Self.loops(scene) else { return false }
        return CACurrentMediaTime() - startTime >= Self.duration(scene)
    }

    @objc private func displayOptionsChanged() {
        updateClock()
        needsDisplay = true
    }

    @objc private func occlusionChanged() { updateClock() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        updateClock()
    }

    // MARK: Timing

    /// Seconds per loop.
    private static func duration(_ scene: TourScene) -> TimeInterval {
        switch scene {
        case .allow: 4.2
        case .previews, .snap: 3.0
        case .fill: 4.0
        case .switchWindows: 3.2
        case .save: 3.4
        case .launcher, .restore: 3.6
        case .finished: 2.4
        }
    }

    /// Whether the scene repeats; the last card's plays once and holds.
    private static func loops(_ scene: TourScene) -> Bool {
        if case .finished = scene { return false }
        return true
    }

    /// The frame Reduce Motion holds.
    private static func stillPoint(_ scene: TourScene) -> CGFloat {
        switch scene {
        case .allow: 0.8
        case .previews: 0.7
        case .switchWindows: 0.45
        case .launcher: 0.5
        case .snap: 0.4
        // The space outlined, with its search.
        case .fill: 0.5
        case .save: 0.4
        case .restore: 0.6
        case .finished: 1
        }
    }

    /// Whether keycap `i` of `n` is down at `t`. Every cap but the last is held around the
    /// last one's tap, like a modifier.
    private static func isDown(_ scene: TourScene, _ i: Int, of n: Int, at t: CGFloat) -> Bool {
        let last = i == n - 1
        let span: Range<CGFloat>
        switch scene {
        case .switchWindows: span = last ? 0.22..<0.30 : 0.12..<0.62
        case .launcher:
            // The launcher key, then ↩ after typing.
            span = last ? 0.62..<0.68 : i == n - 2 ? 0.12..<0.20 : 0.08..<0.22
        case .snap: span = last ? 0.26..<0.34 : 0.20..<0.40
        case .fill:
            // ⇧ and the snap key, then ↩ once a name is typed.
            span = last ? 0.56..<0.62 : i == n - 2 ? 0.12..<0.20 : 0.08..<0.22
        case .save: span = last ? 0.20..<0.27 : 0.10..<0.56
        // ⌥ let go as the switcher fades, before the windows move back.
        case .restore: span = last ? 0.22..<0.28 : 0.14..<0.44
        case .allow, .previews, .finished: return false
        }
        return span.contains(t)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let scene, let context = NSGraphicsContext.current?.cgContext else { return }
        let still = stillPhase
        let elapsed = CGFloat((CACurrentMediaTime() - startTime) / Self.duration(scene))
        let loops = Self.loops(scene)
        let t = still ?? (loops ? elapsed.truncatingRemainder(dividingBy: 1) : min(elapsed, 1))

        let stage = CGRect(x: 0.5, y: 0.5, width: bounds.width - 1, height: Self.stageHeight - 1)
        let stagePath = NSBezierPath(roundedRect: stage, xRadius: 12, yRadius: 12)
        NSColor.controlAccentColor.withAlphaComponent(0.08).setFill()
        stagePath.fill()
        NSColor.separatorColor.setStroke()
        stagePath.lineWidth = 0.5
        stagePath.stroke()

        // Fades in and out at the ends of the loop, so the jump back to the start is soft.
        let fade = still == nil && loops ? min(ramp(t, 0, 0.05), 1 - ramp(t, 0.95, 1)) : 1
        context.saveGState()
        stagePath.addClip()
        if case .finished(let recap, let snap) = scene {
            drawFinished(stage, t, recap, snap)
            context.restoreGState()
            return
        }
        // Shadows ignore this scale, so the scenes multiply theirs by it.
        context.scaleBy(x: Self.scale, y: Self.scale)
        faded(fade) {
            let area = CGRect(origin: .zero, size: Self.sketch).insetBy(dx: 10, dy: 8)
            switch scene {
            case .allow: drawAllow(area, t)
            case .previews: drawPreviews(area, t)
            case .switchWindows: drawSwitchWindows(area, t)
            case .launcher: drawLauncher(area, t)
            case .snap(let action): drawSnap(area, t, action)
            case .fill(let action): drawFill(area, t, action)
            case .save: drawSave(area, t)
            case .restore(let number): drawRestore(area, t, number ?? 1)
            case .finished: break
            }
        }
        context.restoreGState()

        if !caps.isEmpty { drawCaps(y: Self.stageHeight + Self.capGap, scene: scene, t: t) }
    }

    // MARK: Scenes

    private static let blue = NSColor.systemBlue, orange = NSColor.systemOrange, green = NSColor.systemGreen

    /// ⌘ held, Tab tapped: the switcher, then the other window comes forward.
    private func drawSwitchWindows(_ d: CGRect, _ t: CGFloat) {
        let a = CGRect(x: d.minX + 16, y: d.minY + 4, width: 120, height: 60)
        let b = CGRect(x: d.minX + 104, y: d.minY + 20, width: 120, height: 60)
        let swapped = t >= 0.64
        if swapped {
            drawWindow(a, hue: Self.blue)
            drawWindow(b, hue: Self.orange, lift: 1 - ramp(t, 0.64, 0.76))
        } else {
            drawWindow(b, hue: Self.orange)
            drawWindow(a, hue: Self.blue)
        }
        let hud = min(ramp(t, 0.24, 0.29), 1 - ramp(t, 0.62, 0.67))
        if hud > 0 {
            faded(hud) {
                drawSwitcher(center: CGPoint(x: d.midX, y: d.midY), cards: 2, card: CGSize(width: 36, height: 30),
                             selected: 1) { i, r in
                    drawAppIcon(r.insetBy(dx: 9, dy: 6), hue: i == 0 ? Self.blue : Self.orange)
                }
            }
        }
    }

    /// The launcher key, a few letters, the first row, ↩: that window comes forward.
    private func drawLauncher(_ d: CGRect, _ t: CGFloat) {
        let a = CGRect(x: d.minX + 6, y: d.minY + 6, width: 128, height: 64)
        let c = CGRect(x: d.maxX - 126, y: d.minY + 16, width: 120, height: 62)
        if t >= 0.68 {
            drawWindow(a, hue: Self.blue)
            drawWindow(c, hue: Self.green, lift: 1 - ramp(t, 0.68, 0.8))
        } else {
            drawWindow(c, hue: Self.green)
            drawWindow(a, hue: Self.blue)
        }
        let shown = min(ramp(t, 0.15, 0.21), 1 - ramp(t, 0.64, 0.69))
        guard shown > 0 else { return }
        faded(shown) {
            let panel = CGRect(x: d.midX - 72, y: d.minY + 2, width: 144, height: 66)
            drawFloatingPanel(panel)
            let field = CGRect(x: panel.minX + 6, y: panel.minY + 6, width: panel.width - 12, height: 13)
            NSColor.quaternarySystemFill.setFill()
            NSBezierPath(roundedRect: field, xRadius: 3, yRadius: 3).fill()
            // A magnifier, then the letters typed so far as small blocks.
            NSColor.secondaryLabelColor.setStroke()
            let lens = NSBezierPath(ovalIn: CGRect(x: field.minX + 4, y: field.minY + 3, width: 6, height: 6))
            lens.lineWidth = 1.2
            lens.stroke()
            let typed = t < 0.30 ? 0 : t < 0.36 ? 1 : t < 0.42 ? 2 : 3
            NSColor.labelColor.withAlphaComponent(0.7).setFill()
            for k in 0..<typed {
                NSBezierPath(roundedRect: CGRect(x: field.minX + 15 + CGFloat(k) * 7, y: field.minY + 3.5, width: 5, height: 6),
                             xRadius: 1, yRadius: 1).fill()
            }
            if typed < 3 || (t * 8).truncatingRemainder(dividingBy: 1) < 0.5 {
                NSColor.controlAccentColor.setFill()
                CGRect(x: field.minX + 15 + CGFloat(typed) * 7, y: field.minY + 2.5, width: 1, height: 8).fill()
            }
            guard typed > 0 else { return }
            let hues = [Self.green, Self.blue, Self.orange]
            for row in 0..<3 {
                let r = CGRect(x: panel.minX + 6, y: field.maxY + 4 + CGFloat(row) * 13, width: panel.width - 12, height: 12)
                if row == 0 {
                    NSColor.controlAccentColor.withAlphaComponent(t >= 0.62 ? 0.45 : 0.25).setFill()
                    NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
                }
                drawAppIcon(CGRect(x: r.minX + 3, y: r.minY + 2, width: 8, height: 8), hue: hues[row])
                bar(CGRect(x: r.minX + 15, y: r.midY - 1.5, width: [62, 48, 54][row], height: 3))
            }
        }
    }

    /// The snap key: an outline where it goes, then the window moves there.
    private func drawSnap(_ d: CGRect, _ t: CGFloat, _ action: SnapAction) {
        // Another window, on the side the snap doesn't go to.
        let otherX = action.isRightSide ? d.minX + 4 : d.maxX - 96
        drawWindow(CGRect(x: otherX, y: d.minY + 2, width: 92, height: 46), hue: Self.orange)
        let start = CGRect(x: d.midX - 62, y: d.midY - 28, width: 124, height: 60)
        let target = Snap.frame(action, step: 0, in: d.insetBy(dx: 1, dy: 1))
        let outline = min(ramp(t, 0.26, 0.32), 1 - ramp(t, 0.48, 0.56))
        if outline > 0 { drawOutline(target, alpha: outline) }
        drawWindow(lerp(start, target, ramp(t, 0.30, 0.50)), hue: Self.blue)
    }

    /// ⇧ with the snap key: the window snaps, the space beside it is outlined with a search;
    /// a few letters, ↩, and another window moves into the space.
    private func drawFill(_ d: CGRect, _ t: CGFloat, _ action: SnapAction) {
        let area = d.insetBy(dx: 1, dy: 1)
        let target = Snap.frame(action, step: 0, in: area)
        let unit = AssistGeometry.unitFrame(target, in: area)
        let space = AssistGeometry.regions(around: [unit]).first.map { AssistGeometry.frame($0, in: area) }
            ?? area.insetBy(dx: area.width / 4, dy: 0)
        // The window that goes there, behind until it moves.
        let start = CGRect(x: target.midX - 30, y: target.midY - 12, width: 96, height: 46)
        let moved = ramp(t, 0.62, 0.78)
        let blue = lerp(CGRect(x: d.midX - 62, y: d.midY - 28, width: 124, height: 60), target, ramp(t, 0.14, 0.30))
        if moved > 0 {
            drawWindow(blue, hue: Self.blue)
            drawWindow(lerp(start, space.insetBy(dx: 0.5, dy: 0.5), moved), hue: Self.orange, lift: 1 - moved)
        } else {
            drawWindow(start, hue: Self.orange)
            drawWindow(blue, hue: Self.blue)
        }
        let outline = min(ramp(t, 0.30, 0.36), 1 - ramp(t, 0.66, 0.74))
        if outline > 0 { drawOutline(space, alpha: outline) }
        // The search over the space: a few letters, the first row, ↩.
        let shown = min(ramp(t, 0.34, 0.40), 1 - ramp(t, 0.58, 0.63))
        guard shown > 0 else { return }
        faded(shown) {
            let width = min(space.width - 12, 104)
            let panel = CGRect(x: space.midX - width / 2, y: space.midY - 21, width: width, height: 42)
            drawFloatingPanel(panel)
            let field = CGRect(x: panel.minX + 5, y: panel.minY + 5, width: panel.width - 10, height: 11)
            NSColor.quaternarySystemFill.setFill()
            NSBezierPath(roundedRect: field, xRadius: 3, yRadius: 3).fill()
            let typed = t < 0.42 ? 0 : t < 0.47 ? 1 : t < 0.52 ? 2 : 3
            NSColor.labelColor.withAlphaComponent(0.7).setFill()
            for k in 0..<typed {
                NSBezierPath(roundedRect: CGRect(x: field.minX + 4 + CGFloat(k) * 7, y: field.minY + 2.5, width: 5, height: 6),
                             xRadius: 1, yRadius: 1).fill()
            }
            guard typed > 0 else { return }
            for row in 0..<2 {
                let r = CGRect(x: panel.minX + 5, y: field.maxY + 3 + CGFloat(row) * 10, width: panel.width - 10, height: 9)
                if row == 0 {
                    NSColor.controlAccentColor.withAlphaComponent(t >= 0.56 ? 0.45 : 0.25).setFill()
                    NSBezierPath(roundedRect: r, xRadius: 2.5, yRadius: 2.5).fill()
                }
                drawAppIcon(CGRect(x: r.minX + 2, y: r.minY + 1.5, width: 6, height: 6), hue: row == 0 ? Self.orange : Self.green)
                bar(CGRect(x: r.minX + 12, y: r.midY - 1.5, width: (r.width - 18) * (row == 0 ? 0.7 : 0.5), height: 3))
            }
        }
    }

    /// ⌥ Tab, ＋ Save this screen, let go: the windows flash and a check shows.
    private func drawSave(_ d: CGRect, _ t: CGFloat) {
        let (left, right) = Self.savedLayout(d)
        drawWindow(left, hue: Self.blue)
        drawWindow(right, hue: Self.orange)
        let hud = min(ramp(t, 0.22, 0.27), 1 - ramp(t, 0.55, 0.60))
        if hud > 0 {
            faded(hud) {
                drawSwitcher(center: CGPoint(x: d.midX, y: d.midY), cards: 2, card: CGSize(width: 40, height: 30),
                             selected: 1) { i, r in
                    if i == 0 { drawLayout(r, number: nil) } else { drawPlus(r) }
                }
            }
        }
        let flash = ramp(t, 0.58, 0.64) * (1 - ramp(t, 0.80, 0.90))
        if flash > 0 {
            drawOutline(left.insetBy(dx: -1.5, dy: -1.5), alpha: flash, dashed: false)
            drawOutline(right.insetBy(dx: -1.5, dy: -1.5), alpha: flash, dashed: false)
        }
        let badge = ramp(t, 0.60, 0.68)
        if badge > 0 { drawCheck(center: CGPoint(x: d.midX, y: d.midY), radius: 11 * (0.6 + 0.4 * badge), alpha: badge) }
    }

    /// Windows moved away; ⌥ Tab selects the workspace, letting go brings it back: they go back
    /// into their outlines. The save card is after it, as in the switcher.
    private func drawRestore(_ d: CGRect, _ t: CGFloat, _ number: Int) {
        let (left, right) = Self.savedLayout(d)
        let movedLeft = CGRect(x: d.midX - 6, y: d.minY + 26, width: 96, height: 50)
        let movedRight = CGRect(x: d.minX + 14, y: d.minY + 6, width: 88, height: 46)
        let outline = min(ramp(t, 0.40, 0.46), 1 - ramp(t, 0.66, 0.76))
        if outline > 0 {
            drawOutline(left, alpha: outline)
            drawOutline(right, alpha: outline)
        }
        let p = ramp(t, 0.46, 0.66)
        drawWindow(lerp(movedRight, right, p), hue: Self.orange)
        drawWindow(lerp(movedLeft, left, p), hue: Self.blue)
        let hud = min(ramp(t, 0.24, 0.29), 1 - ramp(t, 0.44, 0.49))
        if hud > 0 {
            faded(hud) {
                drawSwitcher(center: CGPoint(x: d.midX, y: d.midY), cards: 2, card: CGSize(width: 40, height: 30),
                             selected: 0) { i, r in
                    if i == 0 { drawLayout(r, number: number) } else { drawPlus(r) }
                }
            }
        }
    }

    /// Segue's icon dragged from the helper into System Settings' list, then its switch on.
    private func drawAllow(_ d: CGRect, _ t: CGFloat) {
        // System Settings on the right: a sidebar, and the list with one app already in it.
        let settings = CGRect(x: d.minX + 82, y: d.minY, width: d.width - 82, height: d.height)
        drawWindow(settings, hue: NSColor.gray, detail: false)
        let sidebar = CGRect(x: settings.minX, y: settings.minY + 9, width: 34, height: settings.height - 9)
        NSColor.quaternarySystemFill.setFill()
        sidebar.fill()
        for k in 0..<4 { bar(CGRect(x: sidebar.minX + 5, y: sidebar.minY + 7 + CGFloat(k) * 8, width: 22, height: 3)) }
        let list = CGRect(x: sidebar.maxX + 8, y: settings.minY + 18, width: settings.maxX - sidebar.maxX - 16, height: 44)
        NSColor.controlBackgroundColor.setFill()
        let listPath = NSBezierPath(roundedRect: list, xRadius: 4, yRadius: 4)
        listPath.fill()
        NSColor.separatorColor.setStroke()
        listPath.lineWidth = 0.5
        listPath.stroke()
        let row0 = CGRect(x: list.minX, y: list.minY + 2, width: list.width, height: 20)
        let row1 = row0.offsetBy(dx: 0, dy: 20)
        drawAppIcon(CGRect(x: row0.minX + 6, y: row0.midY - 6, width: 12, height: 12), hue: NSColor.gray)
        bar(CGRect(x: row0.minX + 24, y: row0.midY - 1.5, width: 36, height: 3))
        drawSwitch(in: row0, on: 1)

        // The helper beside it, with Segue's icon to drag.
        let tile = CGRect(x: d.minX + 2, y: d.midY - 26, width: 66, height: 52)
        drawFloatingPanel(tile)
        let home = CGRect(x: tile.midX - 13, y: tile.midY - 13, width: 26, height: 26)
        let slot = CGRect(x: row1.minX + 5, y: row1.midY - 7, width: 14, height: 14)

        let landed = t >= 0.46
        let rowIn = ramp(t, 0.46, 0.52)
        if landed {
            faded(rowIn) {
                drawSegueIcon(slot)
                bar(CGRect(x: row1.minX + 24, y: row1.midY - 1.5, width: 30, height: 3))
                drawSwitch(in: row1, on: ramp(t, 0.64, 0.70))
            }
        }
        // The icon stays in the tile, faint while a copy is dragged.
        faded(t >= 0.16 && t < 0.46 ? 0.35 : 1) { drawSegueIcon(home) }
        let drag = ramp(t, 0.16, 0.44)
        if t >= 0.16 && !landed { faded(0.85) { drawSegueIcon(lerp(home, slot, drag)) } }

        // The pointer: to the icon, along with it, then to the switch and a click.
        let rest = CGPoint(x: tile.maxX + 10, y: tile.maxY + 4)
        let grab = CGPoint(x: home.midX, y: home.midY)
        let drop = CGPoint(x: slot.midX, y: slot.midY)
        let toggle = CGPoint(x: row1.maxX - 13, y: row1.midY)
        var pointer: CGPoint
        if t < 0.16 { pointer = lerp(rest, grab, ramp(t, 0.04, 0.14)) }
        else if t < 0.46 { pointer = lerp(grab, drop, drag) }
        else { pointer = lerp(drop, toggle, ramp(t, 0.50, 0.60)) }
        let pressed = (0.14..<0.46).contains(t) || (0.61..<0.66).contains(t)
        drawPointer(at: pointer, pressed: pressed)
    }

    /// The switcher's cards, app icons first, then pictures of the windows.
    private func drawPreviews(_ d: CGRect, _ t: CGFloat) {
        let hues = [Self.blue, Self.orange, Self.green]
        let p = ramp(t, 0.30, 0.46)
        drawSwitcher(center: CGPoint(x: d.midX, y: d.midY), cards: 3, card: CGSize(width: 62, height: 46),
                     selected: 1) { i, r in
            if p < 1 { faded(1 - p) { drawAppIcon(CGRect(x: r.midX - 10, y: r.midY - 10, width: 20, height: 20), hue: hues[i]) } }
            if p > 0 { faded(p) { drawWindow(r.insetBy(dx: 5, dy: 5), hue: hues[i], shadow: false) } }
        }
    }

    // MARK: Pieces

    /// The last card: a tile for each step, its picture and keys, coming in one after another;
    /// a check pops onto each step that was done, and skipped ones stay faint. Drawn at full
    /// size, with each tile's picture in the sketch's scale.
    private func drawFinished(_ stage: CGRect, _ t: CGFloat, _ recap: [TourRecap], _ snap: SnapAction) {
        guard let context = NSGraphicsContext.current?.cgContext, !recap.isEmpty else { return }
        let margin: CGFloat = 16, gap: CGFloat = 10
        let tileWidth = (stage.width - 2 * margin - CGFloat(recap.count - 1) * gap) / CGFloat(recap.count)
        for (i, item) in recap.enumerated() {
            let start = 0.04 + CGFloat(i) * 0.11
            let shown = ramp(t, start, start + 0.18)
            guard shown > 0 else { continue }
            let tile = CGRect(x: stage.minX + margin + CGFloat(i) * (tileWidth + gap),
                              y: stage.minY + 24 + 8 * (1 - shown), width: tileWidth, height: 152)
            faded(shown * (item.done ? 1 : 0.45)) {
                let path = NSBezierPath(roundedRect: tile, xRadius: 10, yRadius: 10)
                NSColor.windowBackgroundColor.setFill()
                path.fill()
                NSColor.separatorColor.setStroke()
                path.lineWidth = 0.5
                path.stroke()

                let picture = CGRect(x: tile.minX + 8, y: tile.minY + 12, width: tile.width - 16, height: 86)
                // At the sketch's scale while the pictures fit, as with five tiles; smaller with six.
                let scale = min(Self.scale, picture.width / Self.pictogramWidth)
                context.saveGState()
                context.translateBy(x: picture.minX, y: picture.minY)
                context.scaleBy(x: scale, y: scale)
                drawPictogram(item, snap, in: CGRect(x: 0, y: 0, width: picture.width / scale,
                                                     height: picture.height / scale))
                context.restoreGState()

                if let keys = item.keys {
                    drawKeycaps(keys.split(separator: " ").map(String.init), centerX: tile.midX,
                                y: tile.maxY - 32, height: 20, fontSize: 11, maxWidth: tile.width - 6) { _ in false }
                }
            }
            let tick = ramp(t, start + 0.15, start + 0.28)
            if item.done && tick > 0 {
                drawCheck(center: CGPoint(x: tile.maxX - 4, y: tile.minY + 4), radius: 11 * (0.6 + 0.4 * tick),
                          alpha: tick)
            }
        }
    }

    /// How wide a step's picture is drawn for, in the sketch's units: a tile of five.
    private static let pictogramWidth: CGFloat = 36.5

    /// A step's picture on the last card, in `b` (about 37 × 43 in the sketch's units).
    private func drawPictogram(_ item: TourRecap, _ snap: SnapAction, in b: CGRect) {
        let center = CGPoint(x: b.midX, y: b.midY)
        switch item.step {
        case .switchWindows:
            drawWindow(CGRect(x: b.minX, y: b.minY + 4, width: 26, height: 20), hue: Self.blue, detail: false)
            drawWindow(CGRect(x: b.maxX - 26, y: b.minY + 10, width: 26, height: 20), hue: Self.orange, detail: false)
            drawSwitcher(center: CGPoint(x: b.midX, y: b.maxY - 10), cards: 2, card: CGSize(width: 10, height: 10),
                         selected: 1) { i, r in
                drawAppIcon(r.insetBy(dx: 2, dy: 2), hue: i == 0 ? Self.blue : Self.orange)
            }
        case .launcher:
            let panel = b.insetBy(dx: 0, dy: 5)
            drawFloatingPanel(panel)
            let field = CGRect(x: panel.minX + 3, y: panel.minY + 3, width: panel.width - 6, height: 7)
            NSColor.quaternarySystemFill.setFill()
            NSBezierPath(roundedRect: field, xRadius: 2, yRadius: 2).fill()
            let lens = NSBezierPath(ovalIn: CGRect(x: field.minX + 2, y: field.minY + 1.5, width: 4, height: 4))
            lens.lineWidth = 0.8
            NSColor.secondaryLabelColor.setStroke()
            lens.stroke()
            let hues = [Self.green, Self.blue, Self.orange]
            for row in 0..<3 {
                let r = CGRect(x: panel.minX + 3, y: field.maxY + 2 + CGFloat(row) * 7, width: panel.width - 6, height: 6)
                if row == 0 {
                    NSColor.controlAccentColor.withAlphaComponent(0.2).setFill()
                    NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5).fill()
                }
                drawAppIcon(CGRect(x: r.minX + 1.5, y: r.minY + 1, width: 4, height: 4), hue: hues[row])
                bar(CGRect(x: r.minX + 8, y: r.midY - 1, width: (r.width - 12) * [0.8, 0.6, 0.7][row], height: 2))
            }
        case .snap:
            // A display, with the window in the snap key's place.
            let screen = drawMiniDisplay(in: b)
            let target = Snap.frame(snap, step: 0, in: screen.insetBy(dx: 1.5, dy: 1.5))
            drawWindow(target.insetBy(dx: 0.5, dy: 0.5), hue: Self.blue, detail: false, shadow: false)
        case .fill:
            // The snapped window, and another in the space beside it.
            let screen = drawMiniDisplay(in: b)
            let area = screen.insetBy(dx: 1.5, dy: 1.5)
            let action = snap.leavesRoom ? snap : .left
            let target = Snap.frame(action, step: 0, in: area)
            drawWindow(target.insetBy(dx: 0.5, dy: 0.5), hue: Self.blue, detail: false, shadow: false)
            if let unit = AssistGeometry.regions(around: [AssistGeometry.unitFrame(target, in: area)]).first {
                let space = AssistGeometry.frame(unit, in: area).insetBy(dx: 0.5, dy: 0.5)
                drawWindow(space, hue: Self.orange, detail: false, shadow: false)
                drawOutline(space, alpha: 0.9)
            }
        case .save:
            drawSwitcher(center: center, cards: 1, card: CGSize(width: 28, height: 22), selected: 0) { _, r in
                drawPlus(r)
            }
        case .restore:
            drawSwitcher(center: center, cards: 1, card: CGSize(width: 28, height: 22), selected: 0) { _, r in
                drawLayout(r, number: nil)
            }
        }
    }

    /// A small display on its stand, for the last card; returns its screen.
    private func drawMiniDisplay(in b: CGRect) -> CGRect {
        let center = CGPoint(x: b.midX, y: b.midY)
        let screen = CGRect(x: b.minX, y: center.y - 15, width: b.width, height: 24)
        let path = NSBezierPath(roundedRect: screen, xRadius: 2.5, yRadius: 2.5)
        NSColor.quaternarySystemFill.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 0.8
        path.stroke()
        NSColor.separatorColor.setFill()
        CGRect(x: center.x - 3, y: screen.maxY, width: 6, height: 4).fill()
        NSBezierPath(roundedRect: CGRect(x: center.x - 8, y: screen.maxY + 4, width: 16, height: 1.5),
                     xRadius: 0.75, yRadius: 0.75).fill()
        return screen
    }

    private static func savedLayout(_ d: CGRect) -> (CGRect, CGRect) {
        let w = (d.width - 10) / 2
        return (CGRect(x: d.minX + 2, y: d.minY + 2, width: w, height: d.height - 4),
                CGRect(x: d.minX + 8 + w, y: d.minY + 2, width: w, height: d.height - 4))
    }

    /// A window: a body, a title bar in its color and a couple of lines of content.
    private func drawWindow(_ r: CGRect, hue: NSColor, lift: CGFloat = 0, detail: Bool = true, shadow: Bool = true) {
        let r = r.insetBy(dx: -2 * lift, dy: -2 * lift)
        let body = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        NSGraphicsContext.saveGraphicsState()
        if shadow {
            let s = NSShadow()
            s.shadowBlurRadius = (3 + 4 * lift) * Self.scale
            s.shadowOffset = NSSize(width: 0, height: (-1 - 2 * lift) * Self.scale)
            s.shadowColor = NSColor.black.withAlphaComponent(0.18 + 0.12 * lift)
            s.set()
        }
        NSColor.windowBackgroundColor.setFill()
        body.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        body.addClip()
        let titleBar = min(9, r.height * 0.22)
        hue.withAlphaComponent(0.4).setFill()
        CGRect(x: r.minX, y: r.minY, width: r.width, height: titleBar).fill()
        if detail && r.height > 30 {
            for (k, part) in [0.62, 0.42, 0.52].enumerated() {
                let y = r.minY + titleBar + 7 + CGFloat(k) * 7
                if y + 3 < r.maxY - 3 { bar(CGRect(x: r.minX + 7, y: y, width: (r.width - 14) * part, height: 3)) }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        body.lineWidth = 0.5
        body.stroke()
    }

    /// A panel floating over the windows: the switchers, the launcher, the helper.
    private func drawFloatingPanel(_ r: CGRect) {
        let path = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
        NSGraphicsContext.saveGraphicsState()
        let s = NSShadow()
        s.shadowBlurRadius = 8 * Self.scale
        s.shadowOffset = NSSize(width: 0, height: -2 * Self.scale)
        s.shadowColor = NSColor.black.withAlphaComponent(0.25)
        s.set()
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }

    /// A row of cards in a floating panel, `selected` outlined in the accent color.
    private func drawSwitcher(center: CGPoint, cards: Int, card: CGSize, selected: Int?,
                              content: (Int, CGRect) -> Void) {
        let gap: CGFloat = 6, pad: CGFloat = 7
        let width = CGFloat(cards) * card.width + CGFloat(cards - 1) * gap + 2 * pad
        let panel = CGRect(x: center.x - width / 2, y: center.y - card.height / 2 - pad,
                           width: width, height: card.height + 2 * pad)
        drawFloatingPanel(panel)
        for i in 0..<cards {
            let r = CGRect(x: panel.minX + pad + CGFloat(i) * (card.width + gap), y: panel.minY + pad,
                           width: card.width, height: card.height)
            let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
            (i == selected ? NSColor.controlAccentColor.withAlphaComponent(0.18) : NSColor.quaternarySystemFill).setFill()
            path.fill()
            content(i, r)
            if i == selected {
                NSColor.controlAccentColor.setStroke()
                path.lineWidth = 1.5
                path.stroke()
            }
        }
    }

    /// A workspace card's picture: two windows side by side, and its number.
    private func drawLayout(_ r: CGRect, number: Int?) {
        let inner = r.insetBy(dx: 5, dy: 5)
        let w = (inner.width - 2) / 2
        Self.blue.withAlphaComponent(0.45).setFill()
        NSBezierPath(roundedRect: CGRect(x: inner.minX, y: inner.minY, width: w, height: inner.height), xRadius: 1.5, yRadius: 1.5).fill()
        Self.orange.withAlphaComponent(0.45).setFill()
        NSBezierPath(roundedRect: CGRect(x: inner.minX + w + 2, y: inner.minY, width: w, height: inner.height), xRadius: 1.5, yRadius: 1.5).fill()
        guard let number else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9, weight: .bold),
                                                     .foregroundColor: NSColor.labelColor]
        let text = "\(number)" as NSString
        let size = text.size(withAttributes: attrs)
        let badge = CGRect(x: r.minX + 2, y: r.minY + 2, width: size.width + 6, height: size.height)
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(roundedRect: badge, xRadius: 3, yRadius: 3).fill()
        text.draw(at: CGPoint(x: badge.minX + 3, y: badge.minY), withAttributes: attrs)
    }

    /// The ＋ card.
    private func drawPlus(_ r: CGRect) {
        let c = CGPoint(x: r.midX, y: r.midY), arm: CGFloat = 6
        let plus = NSBezierPath()
        plus.move(to: CGPoint(x: c.x - arm, y: c.y))
        plus.line(to: CGPoint(x: c.x + arm, y: c.y))
        plus.move(to: CGPoint(x: c.x, y: c.y - arm))
        plus.line(to: CGPoint(x: c.x, y: c.y + arm))
        plus.lineWidth = 2
        plus.lineCapStyle = .round
        NSColor.controlAccentColor.setStroke()
        plus.stroke()
    }

    private func drawAppIcon(_ r: CGRect, hue: NSColor) {
        hue.setFill()
        NSBezierPath(roundedRect: r, xRadius: r.width * 0.24, yRadius: r.width * 0.24).fill()
        NSColor.white.withAlphaComponent(0.75).setFill()
        NSBezierPath(ovalIn: r.insetBy(dx: r.width * 0.3, dy: r.height * 0.3)).fill()
    }

    private func drawSegueIcon(_ r: CGRect) {
        NSApp.applicationIconImage?.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1,
                                         respectFlipped: true, hints: nil)
    }

    /// A small on/off switch at the right end of `row`; `on` 0...1 slides it.
    private func drawSwitch(in row: CGRect, on: CGFloat) {
        let track = CGRect(x: row.maxX - 22, y: row.midY - 5, width: 18, height: 10)
        let path = NSBezierPath(roundedRect: track, xRadius: 5, yRadius: 5)
        NSColor.quaternaryLabelColor.setFill()
        path.fill()
        if on > 0 {
            NSColor.controlAccentColor.withAlphaComponent(on).setFill()
            path.fill()
        }
        let knob = CGRect(x: track.minX + 1 + on * 8, y: track.minY + 1, width: 8, height: 8)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: knob).fill()
    }

    /// Where something is going, in the accent color.
    private func drawOutline(_ r: CGRect, alpha: CGFloat, dashed: Bool = true) {
        let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        NSColor.controlAccentColor.withAlphaComponent(0.12 * alpha).setFill()
        if dashed { path.fill() }
        NSColor.controlAccentColor.withAlphaComponent(alpha).setStroke()
        path.lineWidth = dashed ? 1.5 : 2
        if dashed { path.setLineDash([4, 3], count: 2, phase: 0) }
        path.stroke()
    }

    private func drawCheck(center c: CGPoint, radius: CGFloat, alpha: CGFloat) {
        NSColor.systemGreen.withAlphaComponent(alpha).setFill()
        NSBezierPath(ovalIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)).fill()
        let tick = NSBezierPath()
        tick.move(to: CGPoint(x: c.x - radius * 0.45, y: c.y))
        tick.line(to: CGPoint(x: c.x - radius * 0.1, y: c.y + radius * 0.35))
        tick.line(to: CGPoint(x: c.x + radius * 0.45, y: c.y - radius * 0.35))
        tick.lineWidth = 2
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        NSColor.white.withAlphaComponent(alpha).setStroke()
        tick.stroke()
    }

    /// The arrow pointer, its tip at `p`; a little smaller while the button is down.
    private func drawPointer(at p: CGPoint, pressed: Bool) {
        let s: CGFloat = pressed ? 0.85 : 1
        let shape: [(CGFloat, CGFloat)] = [(0, 0), (0, 14), (3.5, 10.5), (6, 16), (8.2, 15), (5.8, 9.6), (10.2, 9.6)]
        let points = shape.map { CGPoint(x: p.x + $0.0 * s, y: p.y + $0.1 * s) }
        let arrow = NSBezierPath()
        arrow.move(to: points[0])
        points.dropFirst().forEach { arrow.line(to: $0) }
        arrow.close()
        arrow.lineJoinStyle = .round
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 2 * Self.scale
        shadow.shadowOffset = NSSize(width: 0, height: -Self.scale)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.set()
        NSColor.black.setFill()
        arrow.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.setStroke()
        arrow.lineWidth = 1
        arrow.stroke()
    }

    /// The keycaps under the picture, pressed in time with it.
    private func drawCaps(y: CGFloat, scene: TourScene, t: CGFloat) {
        drawKeycaps(caps, centerX: bounds.midX, y: y, height: Self.capHeight, fontSize: 13) {
            Self.isDown(scene, $0, of: caps.count, at: t)
        }
    }

    /// A row of keycaps centred on `centerX`; `isDown(i)` draws cap i pressed.
    /// Wider than `maxWidth`, the caps get smaller to fit, as on the last card's six tiles.
    private func drawKeycaps(_ caps: [String], centerX: CGFloat, y: CGFloat, height: CGFloat, fontSize: CGFloat,
                             maxWidth: CGFloat = .infinity, isDown: (Int) -> Bool) {
        func measure(_ fontSize: CGFloat) -> (attrs: [NSAttributedString.Key: Any], widths: [CGFloat], spacing: CGFloat, total: CGFloat) {
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
                                                         .foregroundColor: NSColor.labelColor]
            let pad = fontSize * 1.2, minimum = fontSize * 2.1, spacing = fontSize * 0.4
            let widths = caps.map { max(minimum, ($0 as NSString).size(withAttributes: attrs).width + pad) }
            return (attrs, widths, spacing, widths.reduce(0, +) + CGFloat(caps.count - 1) * spacing)
        }
        var fit = measure(fontSize)
        if fit.total > maxWidth { fit = measure(max(8, (fontSize * maxWidth / fit.total).rounded(.down))) }
        let (attrs, widths, spacing, total) = fit
        var x = (centerX - total / 2).rounded()
        for (i, cap) in caps.enumerated() {
            let down = isDown(i)
            let r = CGRect(x: x + 0.5, y: y + (down ? 1.5 : 0.5), width: widths[i] - 1, height: height - 2)
            if !down {
                // The key's edge, which a pressed key loses.
                NSColor.separatorColor.setFill()
                NSBezierPath(roundedRect: r.offsetBy(dx: 0, dy: 1.5), xRadius: 5, yRadius: 5).fill()
            }
            let path = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
            (down ? NSColor.controlAccentColor.withAlphaComponent(0.3) : NSColor.controlBackgroundColor).setFill()
            path.fill()
            (down ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
            path.lineWidth = 1
            path.stroke()
            let size = (cap as NSString).size(withAttributes: attrs)
            (cap as NSString).draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
            x += widths[i] + spacing
        }
    }

    private func bar(_ r: CGRect) {
        NSColor.tertiaryLabelColor.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
    }

    /// Draws `body` as one layer at `alpha`, so overlapping parts don't show through.
    private func faded(_ alpha: CGFloat, _ body: () -> Void) {
        guard alpha > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        guard alpha < 1 else { return body() }
        context.saveGState()
        context.setAlpha(alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

/// 0 before `a`, 1 after `b`, eased in between.
private func ramp(_ t: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
    let x = min(max((t - a) / (b - a), 0), 1)
    return x * x * (3 - 2 * x)
}

private func lerp(_ a: CGFloat, _ b: CGFloat, _ p: CGFloat) -> CGFloat { a + (b - a) * p }

private func lerp(_ a: CGPoint, _ b: CGPoint, _ p: CGFloat) -> CGPoint {
    CGPoint(x: lerp(a.x, b.x, p), y: lerp(a.y, b.y, p))
}

private func lerp(_ a: CGRect, _ b: CGRect, _ p: CGFloat) -> CGRect {
    CGRect(x: lerp(a.minX, b.minX, p), y: lerp(a.minY, b.minY, p),
           width: lerp(a.width, b.width, p), height: lerp(a.height, b.height, p))
}
