import AppKit
import QuartzCore
import SegueCore

/// What snap assist shows: the spaces beside the windows placed so far,
/// the selected one filled, windows still opening, and the search that fills it.
public struct AssistOverlayModel {
    public struct Opening {
        /// Fractions of the display's visible area, origin top left.
        public var unitFrame: CGRect
        public var text: String

        public init(unitFrame: CGRect, text: String) {
            self.unitFrame = unitFrame
            self.text = text
        }
    }

    /// Fractions of the display's visible area, origin top left.
    public var regions: [CGRect] = []
    public var selectedRegion: Int?
    public var opening: [Opening] = []
    /// What the selected space would show: the window selected in the search.
    public var image: CGImage?
    public var search = SwitcherModel()

    public init() {}
}

/// Snap assist over one display: an outline of each space, which takes no clicks, and the
/// search palette over the selected space, which takes the keyboard without activating Segue,
/// as the launcher does. A click anywhere else ends it.
public final class AssistOverlayController {
    public var onSearchTextChange: ((String) -> Void)?
    /// A navigation key in the search (arrows, Tab, esc, return), ⌘ return or ⌘ Z.
    public var onSearchCommand: ((KeyInput) -> Void)?
    public var onChooseRow: ((Int) -> Void)?
    public var onClickOutside: (() -> Void)?

    public private(set) var isShowing = false
    private let outlinePanel: NSPanel
    private let outlines = AssistOutlineView()
    private let panel = OverlayPanel()
    private let search = SwitcherContentView()
    private let glass = NSGlassEffectView()
    private var screen: NSScreen?
    private var outsideMonitor: Any?

    public init() {
        outlinePanel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Over the windows, so a space shows even where other windows cover it; under the search.
        outlinePanel.level = .floating
        outlinePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        outlinePanel.isOpaque = false
        outlinePanel.backgroundColor = .clear
        outlinePanel.hasShadow = false
        outlinePanel.ignoresMouseEvents = true
        outlinePanel.hidesOnDeactivate = false
        outlinePanel.isReleasedWhenClosed = false
        outlinePanel.animationBehavior = .none
        outlinePanel.contentView = outlines
        // Under the status pill, which says what went wrong.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        let container = NSView()
        glass.style = .regular
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.autoresizingMask = [.width, .height]
        container.addSubview(glass)
        container.addSubview(search)
        panel.contentView = container
        search.onChoose = { [weak self] in self?.onChooseRow?($0) }
        search.searchField.onTextChange = { [weak self] in self?.onSearchTextChange?($0) }
        search.searchField.onCommand = { [weak self] in self?.onSearchCommand?($0) }
        panel.onCommandKey = { [weak self] key in
            guard let self, key == .enter || key == .z,
                  (search.searchField.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return false }
            onSearchCommand?(.command(key))
            return true
        }
    }

    public func show(_ model: AssistOverlayModel, on screen: NSScreen, reduceMotion: Bool) {
        if isShowing { return update(model) }
        isShowing = true
        self.screen = screen
        outlinePanel.setFrame(screen.frame, display: false)
        layout(model, animated: false)
        for p in [outlinePanel, panel] as [NSWindow] {
            p.alphaValue = 0
            p.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.08 : 0.15
            outlinePanel.animator().alphaValue = 1
            panel.animator().alphaValue = 1
        }
        installOutsideMonitor()
        DispatchQueue.main.async { [weak self] in
            guard let self, isShowing else { return }
            panel.makeKey()
            panel.makeFirstResponder(search.searchField)
        }
    }

    public func update(_ model: AssistOverlayModel) {
        guard isShowing else { return }
        layout(model, animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    public func hide() {
        guard isShowing else { return }
        isShowing = false
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        outsideMonitor = nil
        search.searchField.setText("")
        search.didHide()
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        outlinePanel.orderOut(nil)
    }

    public func clearSearchText() {
        search.searchField.setText("")
    }

    /// Takes the keyboard back, after an app that was opening came forward.
    public func refocus() {
        guard isShowing else { return }
        panel.makeKey()
        panel.makeFirstResponder(search.searchField)
    }

    /// Draws offscreen, for checking the layout without showing it.
    public func renderImage(_ model: AssistOverlayModel, on screen: NSScreen) -> CGImage? {
        self.screen = screen
        outlinePanel.setFrame(screen.frame, display: false)
        layout(model, animated: false)
        let size = screen.frame.size, scale = screen.backingScaleFactor
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // A stand-in for the desktop and the window the run started from.
        context.setFillColor(CGColor(red: 0.32, green: 0.4, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
        context.scaleBy(x: scale, y: scale)
        context.saveGState()
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        outlines.layer?.render(in: context)
        context.restoreGState()
        let f = panel.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        if let layer = search.layer {
            let queryLayer = search.makeRenderedQueryLayer(query: model.search.query, showsSearchBar: true, scale: scale)
            if let queryLayer { layer.addSublayer(queryLayer) }
            defer { queryLayer?.removeFromSuperlayer() }
            context.saveGState()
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

    private func layout(_ model: AssistOverlayModel, animated: Bool) {
        guard let screen else { return }
        let full = screen.frame, visible = screen.visibleFrame
        // The visible area in the outline view, which is flipped and covers the whole display.
        let area = CGRect(x: visible.minX - full.minX, y: full.maxY - visible.maxY, width: visible.width, height: visible.height)
        outlines.frame = CGRect(origin: .zero, size: full.size)
        outlines.update(model, area: area, scale: screen.backingScaleFactor, animated: animated)
        search.usesGlass = SwitcherWindowController.glassAllowed
        let laid = search.layout(model: model.search, visible: visible, scale: screen.backingScaleFactor)
        search.frame = CGRect(origin: .zero, size: laid.size)
        glass.frame = search.frame
        glass.isHidden = !search.usesGlass
        glass.cornerRadius = search.cornerRadius
        panel.setFrame(paletteFrame(size: laid.size, model: model, visible: visible), display: true)
    }

    /// Over the selected space, a sixth of the way down it, on the display; in the middle of
    /// the display when there's no room left. At the bottom of the space when choosing among
    /// windows, whose image the space shows.
    private func paletteFrame(size: CGSize, model: AssistOverlayModel, visible: CGRect) -> CGRect {
        let margin: CGFloat = 16
        var midX = visible.midX, top = visible.maxY - visible.height / 5
        if let i = model.selectedRegion, model.regions.indices.contains(i) {
            let u = model.regions[i]
            midX = visible.minX + u.midX * visible.width
            let regionTop = visible.maxY - u.minY * visible.height
            top = model.search.mode == .choose
                ? regionTop - u.height * visible.height + size.height + margin
                : regionTop - u.height * visible.height / 6
        }
        let x = min(max(midX - size.width / 2, visible.minX + margin), visible.maxX - size.width - margin)
        let y = min(max(top - size.height, visible.minY + margin), visible.maxY - size.height - margin)
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    private func installOutsideMonitor() {
        guard outsideMonitor == nil else { return }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.onClickOutside?() }
        }
    }
}

/// The spaces: the selected one filled with the accent color, the others dashed; and the
/// windows still opening, named.
final class AssistOutlineView: NSView {
    private var spaces: [CAShapeLayer] = []
    private var openings: [(shape: CAShapeLayer, text: CATextLayer)] = []
    private let picture = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        picture.contentsGravity = .resizeAspect
        picture.cornerRadius = 12
        picture.masksToBounds = true
        layer?.addSublayer(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func update(_ model: AssistOverlayModel, area: CGRect, scale: CGFloat, animated: Bool) {
        guard let root = layer else { return }
        func rect(_ u: CGRect) -> CGRect {
            CGRect(x: area.minX + u.minX * area.width, y: area.minY + u.minY * area.height,
                   width: u.width * area.width, height: u.height * area.height).insetBy(dx: 6, dy: 6)
        }
        let accent = NSColor.controlAccentColor
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.16 : 0)
        CATransaction.setDisableActions(!animated)
        // The selected space, then the others that don't overlap one already drawn: after a
        // quarter, the other quarters, not the halves around them.
        var shown: [(frame: CGRect, selected: Bool)] = []
        if let i = model.selectedRegion, model.regions.indices.contains(i) { shown.append((model.regions[i], true)) }
        for (i, u) in model.regions.enumerated() where i != model.selectedRegion {
            if !shown.contains(where: { AssistGeometry.overlaps($0.frame, u) }) { shown.append((u, false)) }
        }
        picture.contents = model.image
        picture.contentsScale = scale
        picture.isHidden = model.image == nil
        if let space = shown.first, space.selected { picture.frame = rect(space.frame).insetBy(dx: 3, dy: 3) }
        while spaces.count < shown.count {
            let shape = CAShapeLayer()
            root.insertSublayer(shape, below: picture)
            spaces.append(shape)
        }
        while spaces.count > shown.count { spaces.removeLast().removeFromSuperlayer() }
        for (i, space) in shown.enumerated() {
            let shape = spaces[i]
            let selected = space.selected
            shape.contentsScale = scale
            shape.path = CGPath(roundedRect: rect(space.frame), cornerWidth: 12, cornerHeight: 12, transform: nil)
            shape.fillColor = selected ? accent.withAlphaComponent(0.2).cgColor : NSColor.white.withAlphaComponent(0.04).cgColor
            shape.strokeColor = selected ? accent.withAlphaComponent(0.9).cgColor : NSColor.white.withAlphaComponent(0.45).cgColor
            shape.lineWidth = selected ? 2.5 : 1.5
            shape.lineDashPattern = selected ? nil : [6, 5]
            shape.shadowColor = CGColor(gray: 0, alpha: 1)
            shape.shadowOpacity = selected ? 0.25 : 0
            shape.shadowRadius = 10
            shape.shadowOffset = .zero
        }
        while openings.count < model.opening.count {
            let shape = CAShapeLayer(), text = CATextLayer()
            text.alignmentMode = .center
            text.fontSize = 15
            text.font = NSFont.systemFont(ofSize: 15, weight: .medium)
            text.foregroundColor = NSColor.white.cgColor
            text.shadowColor = CGColor(gray: 0, alpha: 1)
            text.shadowOpacity = 0.6
            text.shadowRadius = 3
            text.shadowOffset = .zero
            root.addSublayer(shape)
            root.addSublayer(text)
            openings.append((shape, text))
        }
        while openings.count > model.opening.count {
            let last = openings.removeLast()
            last.shape.removeFromSuperlayer()
            last.text.removeFromSuperlayer()
        }
        for (i, opening) in model.opening.enumerated() {
            let r = rect(opening.unitFrame)
            let (shape, text) = openings[i]
            shape.contentsScale = scale
            shape.path = CGPath(roundedRect: r, cornerWidth: 12, cornerHeight: 12, transform: nil)
            shape.fillColor = accent.withAlphaComponent(0.1).cgColor
            shape.strokeColor = accent.withAlphaComponent(0.8).cgColor
            shape.lineWidth = 2
            shape.lineDashPattern = [8, 6]
            text.contentsScale = scale
            text.string = opening.text
            text.frame = CGRect(x: r.minX + 12, y: r.midY - 10, width: max(r.width - 24, 0), height: 22)
        }
        CATransaction.commit()
    }
}
