import AppKit
import QuartzCore
import SegueCore

/// What the workspace composer shows: the ghosts at their places on the
/// display, the line naming the workspace, the keys, and the search while adding.
public struct ComposerOverlayModel {
    public struct Ghost {
        /// Its place in the composer's list, which clicks and drags report.
        public var index: Int
        /// Fractions of the display's visible area, origin top left.
        public var unitFrame: CGRect
        /// Drawn as a workspace map draws a window: its picture, or its app's icon, dashed
        /// when no window is open for it.
        public var slot: SwitcherModel.WorkspaceCard.Slot
        public var selected: Bool
        /// What it is, so a ghost keeps its layer, and a new one gets its entrance.
        public var key: String

        public init(index: Int, unitFrame: CGRect, slot: SwitcherModel.WorkspaceCard.Slot, selected: Bool, key: String) {
            self.index = index
            self.unitFrame = unitFrame
            self.slot = slot
            self.selected = selected
            self.key = key
        }
    }

    public var title = ""
    /// Back to front.
    public var ghosts: [Ghost] = []
    public var hints: [SwitcherModel.Hint] = []
    /// In the middle of the display while nothing is placed.
    public var emptyText: String?
    /// The search, while adding.
    public var search: SwitcherModel?

    public init() {}
}

/// The workspace composer over one display: the display dimmed, a faint grid of twelfths,
/// and the ghosts, which keys place and the mouse drags. It takes the keyboard without
/// activating Segue, as the launcher does.
public final class ComposerOverlayController {
    public var onKey: ((ComposerKey) -> Void)?
    public var onSearchTextChange: ((String) -> Void)?
    public var onSearchCommand: ((KeyInput) -> Void)?
    public var onChooseRow: ((Int) -> Void)?
    public var onSelectGhost: ((Int) -> Void)?
    /// A ghost dragged to a frame, moving it or resizing it by the edges given.
    public var onDrag: ((Int, CGRect, ComposerEdges) -> Void)?
    /// A ghost let go at the display's left or right edge.
    public var onDropAtEdge: ((Int, ComposerPlacement) -> Void)?

    public private(set) var isShowing = false
    private let panel = OverlayPanel()
    private let canvas = ComposerCanvasView()
    private let search = SwitcherContentView()
    private let glass = NSGlassEffectView()
    private var screen: NSScreen?

    public init() {
        // Under the status pill, which says what went wrong.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        let container = NSView()
        canvas.autoresizingMask = [.width, .height]
        container.addSubview(canvas)
        glass.style = .regular
        glass.appearance = NSAppearance(named: .darkAqua)
        container.addSubview(glass)
        container.addSubview(search)
        panel.contentView = container
        canvas.onKey = { [weak self] in self?.onKey?($0) }
        canvas.onSelect = { [weak self] in self?.onSelectGhost?($0) }
        canvas.onDrag = { [weak self] in self?.onDrag?($0, $1, $2) }
        canvas.onDropAtEdge = { [weak self] in self?.onDropAtEdge?($0, $1) }
        search.onChoose = { [weak self] in self?.onChooseRow?($0) }
        search.searchField.onTextChange = { [weak self] in self?.onSearchTextChange?($0) }
        search.searchField.onCommand = { [weak self] in self?.onSearchCommand?($0) }
        panel.onCommandKey = { [weak self] key in
            guard let self, key == .enter else { return false }
            if isSearching {
                guard (search.searchField.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return false }
                onSearchCommand?(.command(.enter))
            } else {
                onKey?(.save)
            }
            return true
        }
    }

    private var isSearching: Bool { !search.isHidden }

    public func show(_ model: ComposerOverlayModel, on screen: NSScreen, reduceMotion: Bool) {
        if isShowing { return update(model) }
        isShowing = true
        self.screen = screen
        panel.setFrame(screen.frame, display: false)
        layout(model)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.08 : 0.15
            panel.animator().alphaValue = 1
        }
        DispatchQueue.main.async { [weak self] in self?.focus() }
    }

    public func update(_ model: ComposerOverlayModel) {
        guard isShowing else { return }
        let wasSearching = isSearching
        layout(model)
        if wasSearching != isSearching { focus() }
    }

    public func hide() {
        guard isShowing else { return }
        isShowing = false
        search.searchField.setText("")
        search.didHide()
        canvas.didHide()
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
    }

    public func clearSearchText() {
        search.searchField.setText("")
    }

    /// The display it covers while it shows.
    public var currentScreen: NSScreen? { isShowing ? screen : nil }

    /// Draws offscreen, for checking the layout without showing it.
    public func renderImage(_ model: ComposerOverlayModel, on screen: NSScreen) -> CGImage? {
        self.screen = screen
        panel.setFrame(screen.frame, display: false)
        layout(model)
        let size = screen.frame.size, scale = screen.backingScaleFactor
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // A stand-in for the desktop behind the dimming.
        context.setFillColor(CGColor(red: 0.32, green: 0.4, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
        context.scaleBy(x: scale, y: scale)
        context.saveGState()
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        canvas.layer?.render(in: context)
        context.restoreGState()
        if !search.isHidden, let layer = search.layer {
            let queryLayer = model.search.flatMap {
                search.makeRenderedQueryLayer(query: $0.query, showsSearchBar: true, scale: scale)
            }
            if let queryLayer { layer.addSublayer(queryLayer) }
            defer { queryLayer?.removeFromSuperlayer() }
            context.saveGState()
            let f = search.frame
            context.translateBy(x: f.minX, y: f.maxY)
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(CGColor(gray: 0.12, alpha: 1))
            context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: f.size), cornerWidth: 18, cornerHeight: 18, transform: nil))
            context.fillPath()
            layer.render(in: context)
            context.restoreGState()
        }
        return context.makeImage()
    }

    private func layout(_ model: ComposerOverlayModel) {
        guard let screen else { return }
        let full = screen.frame
        // The visible area (below the menu bar, beside the Dock) in the canvas, which is flipped,
        // drawn a little smaller at its own shape, so the title fits above it and the keys below.
        let visible = screen.visibleFrame
        let room = CGRect(x: visible.minX - full.minX + 48, y: full.maxY - visible.maxY + 64,
                          width: visible.width - 96, height: visible.height - 64 - 72)
        let fit = min(room.width / max(visible.width, 1), room.height / max(visible.height, 1), 1)
        let size = CGSize(width: (visible.width * fit).rounded(), height: (visible.height * fit).rounded())
        let area = CGRect(x: (room.midX - size.width / 2).rounded(), y: (room.midY - size.height / 2).rounded(),
                          width: size.width, height: size.height)
        canvas.frame = CGRect(origin: .zero, size: full.size)
        canvas.update(model, area: area, scale: screen.backingScaleFactor)
        if let searchModel = model.search {
            search.usesGlass = SwitcherWindowController.glassAllowed
            let frame = search.layout(model: searchModel, visible: visible, scale: screen.backingScaleFactor)
                .offsetBy(dx: -full.minX, dy: -full.minY)
            search.frame = frame
            search.isHidden = false
            glass.isHidden = !search.usesGlass
            glass.frame = frame
            glass.cornerRadius = search.cornerRadius
        } else {
            search.isHidden = true
            glass.isHidden = true
        }
    }

    /// The search field while adding, else the canvas, which reads the keys.
    private func focus() {
        guard isShowing else { return }
        panel.makeKey()
        if isSearching {
            panel.makeFirstResponder(search.searchField)
        } else {
            panel.makeFirstResponder(canvas)
        }
    }
}

/// The dimmed display, the grid, and the ghosts; reads the arranging keys and the mouse.
final class ComposerCanvasView: NSView {
    var onKey: ((ComposerKey) -> Void)?
    var onSelect: ((Int) -> Void)?
    var onDrag: ((Int, CGRect, ComposerEdges) -> Void)?
    var onDropAtEdge: ((Int, ComposerPlacement) -> Void)?

    private let dim = CALayer()
    private let areaLayer = CALayer()
    private let gridLayer = CAShapeLayer()
    private var ghostLayers: [String: GhostLayer] = [:]
    private var announcedGhost: String?
    private let titles = MapTitles()
    private let titleBackground = CALayer()
    private let title = CATextLayer()
    private let hintBackground = CALayer()
    private let hints = HintBarLayer()
    private let empty = CATextLayer()
    private var model = ComposerOverlayModel()
    private var area = CGRect.zero
    /// The ghost being dragged: its index, its frame and the pointer when the drag started,
    /// and the edges it moves.
    private var drag: (index: Int, start: CGRect, from: CGPoint, edges: ComposerEdges)?
    private var dragging = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        dim.backgroundColor = CGColor(gray: 0, alpha: 0.62)
        layer?.addSublayer(dim)
        areaLayer.backgroundColor = CGColor(gray: 0, alpha: 0.35)
        areaLayer.borderColor = CGColor(gray: 1, alpha: 0.22)
        areaLayer.borderWidth = 1
        areaLayer.cornerRadius = 10
        layer?.addSublayer(areaLayer)
        gridLayer.fillColor = nil
        gridLayer.lineWidth = 1
        areaLayer.addSublayer(gridLayer)
        for background in [titleBackground, hintBackground] {
            background.backgroundColor = CGColor(gray: 0, alpha: 0.78)
            background.cornerRadius = 14
            layer?.addSublayer(background)
        }
        title.fontSize = 14
        title.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        title.foregroundColor = CGColor(gray: 1, alpha: 1)
        title.alignmentMode = .center
        titleBackground.addSublayer(title)
        hintBackground.addSublayer(hints)
        empty.fontSize = 18
        empty.font = NSFont.systemFont(ofSize: 18, weight: .medium)
        empty.foregroundColor = CGColor(gray: 1, alpha: 0.7)
        empty.alignmentMode = .center
        layer?.addSublayer(empty)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("Segue workspace composer"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(_ model: ComposerOverlayModel, area: CGRect, scale: CGFloat) {
        let previous = self.model
        self.model = model
        self.area = area
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dim.frame = bounds
        areaLayer.frame = area
        let path = CGMutablePath()
        for i in 1..<12 {
            let x = (area.width * CGFloat(i) / 12).rounded() + 0.5, y = (area.height * CGFloat(i) / 12).rounded() + 0.5
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: area.height))
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: area.width, y: y))
        }
        gridLayer.path = path
        gridLayer.frame = CGRect(origin: .zero, size: area.size)
        gridLayer.strokeColor = CGColor(gray: 1, alpha: dragging ? 0.14 : 0.05)

        title.contentsScale = scale
        title.string = model.title
        let titleWidth = ((model.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold)]).width
            + 32).rounded(.up)
        titleBackground.frame = CGRect(x: (area.midX - titleWidth / 2).rounded(), y: area.minY - 44, width: titleWidth, height: 30)
        title.frame = CGRect(x: 0, y: 6, width: titleWidth, height: 18)

        let hintWidth = min(area.width - 40, 980)
        hintBackground.frame = CGRect(x: (area.midX - hintWidth / 2).rounded(), y: area.maxY + 18, width: hintWidth, height: 34)
        hintBackground.isHidden = model.hints.isEmpty
        hints.update(hints: model.hints, frame: CGRect(x: 12, y: 7, width: hintWidth - 24, height: 20), scale: scale)

        empty.contentsScale = scale
        empty.string = model.emptyText ?? ""
        empty.isHidden = model.emptyText == nil
        empty.frame = CGRect(x: area.minX, y: area.midY - 12, width: area.width, height: 24)
        CATransaction.commit()

        // Placing with a key glides; a drag follows the pointer.
        let animates = !dragging && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        titles.update([model.ghosts.map(\.slot)])
        var used = Set<String>()
        for (order, ghost) in model.ghosts.enumerated() {
            let rect = frame(of: ghost.unitFrame).insetBy(dx: 3, dy: 3)
            let isNew = ghostLayers[ghost.key] == nil
            let layer = ghostLayers[ghost.key] ?? {
                let layer = GhostLayer()
                ghostLayers[ghost.key] = layer
                self.layer?.insertSublayer(layer, below: titleBackground)
                return layer
            }()
            let moved = previous.ghosts.first { $0.key == ghost.key }.map { $0.unitFrame != ghost.unitFrame } ?? false
            CATransaction.begin()
            CATransaction.setDisableActions(!(animates && moved))
            CATransaction.setAnimationDuration(0.16)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            layer.zPosition = CGFloat(order)
            layer.update(ghost, rect: rect, titles: titles, scale: scale)
            CATransaction.commit()
            if isNew { layer.settle() }
            used.insert(ghost.key)
        }
        for (key, layer) in ghostLayers where !used.contains(key) {
            layer.clearImage()
            layer.removeFromSuperlayer()
            ghostLayers[key] = nil
        }
        announceSelection()
        window?.invalidateCursorRects(for: self)
    }

    func didHide() {
        announcedGhost = nil
        for layer in ghostLayers.values {
            layer.clearImage()
            layer.removeFromSuperlayer()
        }
        ghostLayers.removeAll()
    }

    private func announceSelection() {
        guard model.search == nil, !dragging, let selected = model.ghosts.first(where: \.selected) else { return }
        let size = ComposerGeometry.sizeLabel(selected.unitFrame)
        let slot = selected.slot
        let name = slot.title.isEmpty || slot.title == slot.appName ? slot.appName : "\(slot.appName), \(slot.title)"
        let summary = "\(selected.index + 1): \(name), \(size)"
        guard summary != announcedGhost else { return }
        announcedGhost = summary
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: summary, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func frame(of unit: CGRect) -> CGRect {
        CGRect(x: area.minX + unit.minX * area.width, y: area.minY + unit.minY * area.height,
               width: unit.width * area.width, height: unit.height * area.height).integral
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let arrows: [UInt16: Direction] = [123: .left, 124: .right, 125: .down, 126: .up]
        if let direction = arrows[event.keyCode] {
            switch modifiers {
            case []:
                let placement: ComposerPlacement = switch direction {
                case .left: .left
                case .right: .right
                case .up: .top
                case .down: .bottom
                }
                onKey?(.place(placement))
            case [.shift]: onKey?(.resize(direction))
            case [.option]: onKey?(.move(direction))
            default: break
            }
            return
        }
        switch event.keyCode {
        case 48 where modifiers.isSubset(of: [.shift]): return onKey?(.next(backward: modifiers == [.shift])) ?? ()
        case 51, 117: return onKey?(.remove) ?? ()
        case 36, 76: return onKey?(.save) ?? ()
        case 53: return onKey?(.escape) ?? ()
        default: break
        }
        guard modifiers.isEmpty, let character = event.charactersIgnoringModifiers?.lowercased() else { return }
        let key: ComposerKey? = switch character {
        case "a", "n", "+": .add
        case "u": .place(.topLeft)
        case "i": .place(.topRight)
        case "j": .place(.bottomLeft)
        case "k": .place(.bottomRight)
        case "f": .place(.full)
        default: Int(character).flatMap { (1...9).contains($0) ? .select($0) : nil }
        }
        if let key { onKey?(key) }
    }

    // MARK: Mouse

    /// The ghost under `point`, front first, and which of its edges it's near (all of them
    /// in the middle, which moves it).
    private func hit(_ point: CGPoint) -> (index: Int, frame: CGRect, edges: ComposerEdges)? {
        for ghost in model.ghosts.reversed() {
            let rect = frame(of: ghost.unitFrame)
            guard rect.insetBy(dx: -4, dy: -4).contains(point) else { continue }
            let margin = min(10, rect.width / 4, rect.height / 4)
            var edges: ComposerEdges = []
            if point.x < rect.minX + margin { edges.insert(.left) }
            if point.x > rect.maxX - margin { edges.insert(.right) }
            if point.y < rect.minY + margin { edges.insert(.top) }
            if point.y > rect.maxY - margin { edges.insert(.bottom) }
            return (ghost.index, ghost.unitFrame, edges.isEmpty ? .all : edges)
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = hit(point) else { return }
        onSelect?(hit.index)
        drag = (hit.index, hit.frame, point, hit.edges)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, area.width > 0, area.height > 0 else { return }
        dragging = true
        let point = convert(event.locationInWindow, from: nil)
        let dx = (point.x - drag.from.x) / area.width, dy = (point.y - drag.from.y) / area.height
        var r = drag.start
        if drag.edges == .all {
            r = r.offsetBy(dx: dx, dy: dy)
        } else {
            var minX = r.minX, maxX = r.maxX, minY = r.minY, maxY = r.maxY
            if drag.edges.contains(.left) { minX += dx }
            if drag.edges.contains(.right) { maxX += dx }
            if drag.edges.contains(.top) { minY += dy }
            if drag.edges.contains(.bottom) { maxY += dy }
            r = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
        onDrag?(drag.index, r, drag.edges)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            drag = nil
            if dragging {
                dragging = false
                update(model, area: area, scale: window?.backingScaleFactor ?? 2)
            }
        }
        guard let drag, dragging, drag.edges == .all else { return }
        // Let go at the left or right edge: that half, as a window dragged there with ⌃⌥.
        let point = convert(event.locationInWindow, from: nil)
        if point.x <= area.minX + 6 { onDropAtEdge?(drag.index, .left) }
        if point.x >= area.maxX - 6 { onDropAtEdge?(drag.index, .right) }
    }

    override func resetCursorRects() {
        for ghost in model.ghosts {
            let rect = frame(of: ghost.unitFrame)
            let margin = min(10, rect.width / 4, rect.height / 4)
            addCursorRect(rect.insetBy(dx: margin, dy: margin), cursor: .openHand)
            addCursorRect(CGRect(x: rect.minX - 4, y: rect.minY, width: margin + 4, height: rect.height), cursor: .resizeLeftRight)
            addCursorRect(CGRect(x: rect.maxX - margin, y: rect.minY, width: margin + 4, height: rect.height), cursor: .resizeLeftRight)
            addCursorRect(CGRect(x: rect.minX + margin, y: rect.minY - 4, width: rect.width - 2 * margin, height: margin + 4),
                          cursor: .resizeUpDown)
            addCursorRect(CGRect(x: rect.minX + margin, y: rect.maxY - margin, width: rect.width - 2 * margin, height: margin + 4),
                          cursor: .resizeUpDown)
        }
    }
}

/// One ghost: the window's picture (or its app's icon) at its place, its number, an accent
/// ring and its size while selected.
nonisolated final class GhostLayer: CALayer {
    private let slot = SlotLayer()
    private let ring = CALayer()
    private let badge = CALayer()
    private let badgeText = CATextLayer()
    private let sizeBackground = CALayer()
    private let sizeText = CATextLayer()

    override init() {
        super.init()
        shadowColor = CGColor(gray: 0, alpha: 1)
        shadowOpacity = 0.45
        shadowRadius = 14
        shadowOffset = CGSize(width: 0, height: -4)
        addSublayer(slot)
        ring.borderWidth = 3
        ring.cornerRadius = 6
        addSublayer(ring)
        badge.cornerRadius = 12
        addSublayer(badge)
        for text in [badgeText, sizeText] {
            text.font = NSFont.systemFont(ofSize: 12, weight: .bold)
            text.fontSize = 12
            text.foregroundColor = CGColor(gray: 1, alpha: 1)
            text.alignmentMode = .center
        }
        badge.addSublayer(badgeText)
        sizeBackground.backgroundColor = CGColor(gray: 0, alpha: 0.75)
        sizeBackground.cornerRadius = 11
        addSublayer(sizeBackground)
        sizeBackground.addSublayer(sizeText)
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @MainActor
    func update(_ ghost: ComposerOverlayModel.Ghost, rect: CGRect, titles: MapTitles, scale: CGFloat) {
        frame = rect
        let bounds = CGRect(origin: .zero, size: rect.size)
        let accent = NSColor.controlAccentColor.cgColor
        badge.frame = CGRect(x: 8, y: 8, width: 24, height: 24)
        slot.update(slot: ghost.slot, rect: bounds, region: bounds, badge: badge.frame, detail: true, titles: titles, scale: scale)
        // A ghost is a little see-through, so what's behind it shows where they overlap.
        slot.opacity = ghost.selected ? 1 : 0.88
        ring.frame = bounds.insetBy(dx: -1.5, dy: -1.5)
        ring.borderColor = ghost.selected ? accent : CGColor(gray: 1, alpha: 0.25)
        ring.borderWidth = ghost.selected ? 3 : 1
        badge.backgroundColor = ghost.selected ? accent : CGColor(gray: 0, alpha: 0.75)
        badgeText.contentsScale = scale
        badgeText.string = "\(ghost.index + 1)"
        badgeText.frame = CGRect(x: 0, y: 4, width: 24, height: 16)
        let size = ComposerGeometry.sizeLabel(ghost.unitFrame)
        let width = ((size as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .bold)]).width + 20).rounded(.up)
        sizeBackground.isHidden = !ghost.selected || rect.width < width + 50
        sizeBackground.frame = CGRect(x: rect.width - width - 8, y: 8, width: width, height: 22)
        sizeText.contentsScale = scale
        sizeText.string = size
        sizeText.frame = CGRect(x: 0, y: 3, width: width, height: 16)
    }

    func clearImage() {
        slot.clearImage()
    }

    /// A new ghost settles into its place: grows the last few percent as it fades in.
    func settle() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        var animations: [CAAnimation] = [fade]
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.94
            grow.toValue = 1
            animations.append(grow)
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = 0.2
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        add(group, forKey: "settle")
    }
}
