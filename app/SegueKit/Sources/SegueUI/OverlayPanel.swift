import AppKit
import QuartzCore
import SegueCore

/// The non-activating panel above the menu bar, on every Space and over full-screen apps.
public final class OverlayPanel: NSPanel {
    public init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isMovable = false
        becomesKeyOnlyIfNeeded = true
    }

    /// The search field needs the keyboard; the panel takes it without activating Segue.
    public override var canBecomeKey: Bool { true }

    public override var canBecomeMain: Bool { false }

    /// ⌘ keys while the panel has the keyboard; returns whether one was used.
    var onCommandKey: ((CommandKey) -> Bool)?

    /// ⌘ W, ⌘ M, ⌘ Q, ⌘ R, ⌘ N, ⌘ ⇧ N, ⌘ , and ⌘ ⌫ reach the window before the search field,
    /// which would ignore them (or, for ⌘ ⌫, delete the text), and before any menu.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let key = Self.commandKey(event), onCommandKey?(key) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// ⌘ alone with W, M, Q, R, N, Z, a comma, delete or return, or ⌘ ⇧ N, on any keyboard layout.
    static func commandKey(_ event: NSEvent) -> CommandKey? {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        // delete (⌫) and return by their keys, which type no character to match.
        if modifiers == .command, event.keyCode == 51 { return .delete }
        if modifiers == .command, event.keyCode == 36 || event.keyCode == 76 { return .enter }
        switch (modifiers, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "w"): return .w
        case (.command, "m"): return .m
        case (.command, "q"): return .q
        case (.command, "r"): return .r
        case (.command, "n"): return .n
        case ([.command, .shift], "n"): return .shiftN
        case (.command, ","): return .comma
        case (.command, "z"): return .z
        default: return nil
        }
    }
}

/// Shows and hides the switchers and the launcher, and times how long a show takes to reach the screen.
public final class SwitcherWindowController {
    public enum ShowKind {
        case tap, hold
    }

    /// Called with the time from the triggering event to the first display frame after the
    /// panel was committed, in milliseconds. That estimates when the panel is on screen.
    public var onFirstFrame: ((ShowKind, Double) -> Void)?
    public var onChoose: ((Int) -> Void)?
    public var onClickOutside: (() -> Void)?
    /// The search text changed (including text an input method is still composing).
    public var onSearchTextChange: ((String) -> Void)?
    /// A navigation key in the search field (arrows, Tab, esc, return), or a ⌘ key (`CommandKey`).
    public var onSearchCommand: ((KeyInput) -> Void)?
    /// Whether a ⌘ key is the launcher's rather than the search field's; nil takes them all.
    /// ⌘ ⌫ is only on a stashed row.
    public var takesCommand: ((CommandKey) -> Bool)?

    /// Keep the panel on screen while hidden, transparent and ignoring the mouse, so a show
    /// never pays for ordering it in (the fallback if pre-warming isn't enough).
    public var keepsPanelOnScreen = false {
        didSet { if !isShowing { surfaces.values.forEach(putAway) } }
    }

    /// Each display has a panel for the switchers and one for the launcher, which keep what they
    /// drew. A single panel redraws and resizes all of it on every move between displays, and
    /// between ⌘ Tab and the launcher.
    struct SurfaceKey: Hashable {
        var display: CGDirectDisplayID
        var launcher: Bool

        init(_ screen: NSScreen, _ mode: SwitcherModel.Mode) {
            display = screen.cgDirectDisplayID ?? kCGNullDirectDisplay
            launcher = mode == .launcher
        }
    }
    private(set) var surfaces: [SurfaceKey: SwitcherSurface] = [:]
    /// The surface that shows, or showed last.
    private var surface: SwitcherSurface?
    public private(set) var isShowing = false
    private var link: CADisplayLink?
    private var pending: (kind: ShowKind, eventTime: CFTimeInterval)?
    /// Where a show's time went, logged with the first frame.
    private var steps: [(String, CFTimeInterval)] = []
    private var outsideMonitor: Any?
    private var currentScreen: NSScreen?

    public init() {}

    private func surface(for key: SurfaceKey) -> SwitcherSurface {
        if let surface = surfaces[key] { return surface }
        let surface = SwitcherSurface()
        let content = surface.content
        content.onChoose = { [weak self] in self?.onChoose?($0) }
        content.searchField.onTextChange = { [weak self] in self?.onSearchTextChange?($0) }
        content.searchField.onCommand = { [weak self] in self?.onSearchCommand?($0) }
        surface.panel.onCommandKey = { [weak self, unowned content] key in
            guard let self, let onSearchCommand,
                  (content.searchField.currentEditor() as? NSTextView)?.hasMarkedText() != true,
                  takesCommand?(key) ?? true else { return false }
            onSearchCommand(.command(key))
            return true
        }
        surfaces[key] = surface
        return surface
    }

    /// Drops the panels of displays that are gone.
    public func removeSurfaces(except screens: [NSScreen]) {
        let ids = Set(screens.map { $0.cgDirectDisplayID ?? kCGNullDirectDisplay })
        for (key, gone) in surfaces where !ids.contains(key.display) {
            gone.panel.orderOut(nil)
            surfaces[key] = nil
            if surface === gone { surface = nil }
        }
    }

    /// Draws `model` once, invisibly, on `screen`, so the first real show doesn't pay for creating
    /// the window's backing store and the first render (44–66 ms otherwise).
    public func prewarm(on screen: NSScreen, model: SwitcherModel) {
        guard !isShowing else { return }
        let warmed = surface(for: SurfaceKey(screen, model.mode))
        surface = warmed
        layout(on: screen, model: model)
        warmed.park()
        warmed.panel.displayIfNeeded()
        CATransaction.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
            guard !(isShowing && surface === warmed) else { return }
            putAway(warmed)
        }
    }

    public func show(_ model: SwitcherModel, on screen: NSScreen, kind: ShowKind, eventTime: CFTimeInterval, reduceMotion: Bool) {
        let signpost = Log.signposter.beginInterval("show")
        defer { Log.signposter.endInterval("show", signpost) }
        if isShowing {
            update(model)
            return
        }
        isShowing = true
        steps = [("event", eventTime), ("show called", CACurrentMediaTime())]
        openTop = nil
        let surface = surface(for: SurfaceKey(screen, model.mode))
        self.surface = surface
        let panel = surface.panel
        layout(on: screen, model: model)
        steps.append(("layout", CACurrentMediaTime()))
        panel.ignoresMouseEvents = false
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        steps.append(("order front", CACurrentMediaTime()))
        // Fade in over about 100 ms, so a release just after the show delay doesn't read
        // as a flash. Hiding is instant.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.08 : 0.1
            panel.animator().alphaValue = 1
        }
        CATransaction.flush()
        steps.append(("flush", CACurrentMediaTime()))
        pending = (kind, eventTime)
        DispatchQueue.main.async { [weak self] in self?.noteStep("main thread free") }
        waitForFrame(of: surface)
    }

    private func waitForFrame(of surface: SwitcherSurface) {
        link?.invalidate()
        link = surface.content.displayLink(target: self, selector: #selector(frame(_:)))
        link?.add(to: .main, forMode: .common)
    }

    /// Adds a named moment to the current show's timing log, until its first frame.
    public func noteStep(_ name: String) {
        guard pending != nil else { return }
        steps.append((name, CACurrentMediaTime()))
    }

    /// Gives the search field the keyboard without activating Segue: the app in front stays
    /// in front.
    public func takeKeyboard() {
        guard isShowing, let surface else { return }
        let field = surface.content.searchField
        surface.panel.makeKey()
        if surface.panel.firstResponder !== field.currentEditor() {
            surface.panel.makeFirstResponder(field)
        }
    }

    public func clearSearchText() {
        surface?.content.searchField.setText("")
    }

    public func update(_ model: SwitcherModel) {
        guard isShowing, let screen = currentScreen else { return }
        redraw(model, on: screen)
    }

    /// Moves the showing panel to `screen` (D in the workspace switcher), laid out
    /// afresh there.
    public func move(to screen: NSScreen, model: SwitcherModel) {
        guard isShowing, screen != currentScreen else { return }
        openTop = nil
        redraw(model, on: screen)
    }

    /// Redraws while showing, on another panel when the display changed or a hold became the
    /// launcher.
    private func redraw(_ model: SwitcherModel, on screen: NSScreen) {
        let next = surface(for: SurfaceKey(screen, model.mode))
        guard let old = surface, old !== next else { return layout(on: screen, model: model) }
        surface = next
        layout(on: screen, model: model)
        next.panel.ignoresMouseEvents = false
        next.panel.alphaValue = 1
        next.panel.orderFrontRegardless()
        clear(old)
        if link != nil { waitForFrame(of: next) }
    }

    /// The display the panel is on while it shows.
    public var screen: NSScreen? { isShowing ? currentScreen : nil }

    /// Where the panel is while it shows, in screen coordinates.
    public var frame: CGRect? { isShowing ? surface?.panel.frame : nil }

    /// Whether the panel has the keyboard: the launcher takes it, a ⌘ Tab hold doesn't.
    public var hasKeyboard: Bool { isShowing && surface?.panel.isKeyWindow == true }

    public func hide() {
        guard isShowing else { return }
        isShowing = false
        link?.invalidate()
        link = nil
        pending = nil
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        outsideMonitor = nil
        if let surface { clear(surface) }
    }

    /// Takes a panel that was showing off the screen, its search emptied.
    private func clear(_ surface: SwitcherSurface) {
        surface.content.searchField.setText("")
        surface.content.didHide()
        surface.restFocus()
        let wasKey = surface.panel.isKeyWindow
        surface.stopFade()
        if keepsPanelOnScreen && !wasKey {
            surface.park()
        } else {
            // Ordering out is what gives the keyboard back to the app in front; a parked panel
            // that stayed key would keep receiving typing.
            surface.panel.orderOut(nil)
            if keepsPanelOnScreen {
                DispatchQueue.main.async { [self] in if !(isShowing && self.surface === surface) { surface.park() } }
            }
        }
    }

    private func putAway(_ surface: SwitcherSurface) {
        keepsPanelOnScreen ? surface.park() : surface.panel.orderOut(nil)
    }

    /// The large workspace preview's size in points on `screen`, to
    /// capture its windows as sharp as it draws them.
    public func largePreviewSize(_ size: SwitcherModel.PreviewSize, on screen: NSScreen) -> CGSize {
        SwitcherContentView.largePreviewSize(visible: screen.visibleFrame, size: size)
    }

    /// The columns of the grid on screen, while the panel shows `mode`; nil otherwise.
    public func drawnColumns(for mode: SwitcherModel.Mode) -> Int? {
        guard isShowing, let drawn = surface?.content.drawnColumns, drawn.mode == mode else { return nil }
        return drawn.columns
    }

    /// Columns the grid would have for `count` cards on `screen`, for ▲ ▼ before a layout.
    public func columns(forCount count: Int, showsSearchBar: Bool, largePreview: SwitcherModel.PreviewSize? = nil,
                        on screen: NSScreen) -> Int {
        SwitcherContentView.grid(count: count, visible: screen.visibleFrame, showsSearchBar: showsSearchBar, largePreview: largePreview).columns
    }

    /// Renders the switcher's layers offscreen, for checking layout without showing the panel
    /// or capturing the screen.
    public func renderImage(_ model: SwitcherModel, on screen: NSScreen) -> CGImage? {
        let view = SwitcherContentView()
        let frame = view.layout(model: model, visible: screen.visibleFrame, scale: screen.backingScaleFactor)
        view.searchField.stringValue = model.query
        if let queryLayer = view.makeRenderedQueryLayer(query: model.query, showsSearchBar: model.showsSearchBar,
                                                        scale: screen.backingScaleFactor) {
            view.layer?.addSublayer(queryLayer)
        }
        view.layoutSubtreeIfNeeded()
        view.display()
        guard let layer = view.layer else { return nil }
        let scale = screen.backingScaleFactor
        let width = Int(frame.width * scale), height = Int(frame.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 0.85, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // The view is flipped: draw with the origin at the top left.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        layer.render(in: context)
        return context.makeImage()
    }

    /// The top edge while open, so the panel doesn't jump as a search changes its height.
    private var openTop: CGFloat?
    /// What `openTop` was kept for: turning a ⌘ Tab hold into the launcher moves the panel.
    private var openMode: SwitcherModel.Mode?

    /// Glass unless the owner asked for less transparency or more contrast.
    static var glassAllowed: Bool {
        let workspace = NSWorkspace.shared
        return !workspace.accessibilityDisplayShouldReduceTransparency && !workspace.accessibilityDisplayShouldIncreaseContrast
    }

    private func layout(on screen: NSScreen, model: SwitcherModel) {
        currentScreen = screen
        guard let surface else { return }
        let (panel, content, glass) = (surface.panel, surface.content, surface.glass)
        content.usesGlass = Self.glassAllowed
        var frame = content.layout(model: model, visible: screen.visibleFrame, scale: screen.backingScaleFactor)
        if model.mode != openMode {
            openTop = nil
            openMode = model.mode
        }
        if isShowing {
            if let openTop { frame.origin.y = max(openTop - frame.height, screen.visibleFrame.minY) } else { openTop = frame.maxY }
        }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        let hideGlass = !content.usesGlass
        if glass.isHidden != hideGlass { glass.isHidden = hideGlass }
        if glass.cornerRadius != content.cornerRadius { glass.cornerRadius = content.cornerRadius }
        let glassFrame = CGRect(origin: .zero, size: frame.size)
        if glass.frame != glassFrame { glass.frame = glassFrame }
    }

    @objc private func frame(_ link: CADisplayLink) {
        link.invalidate()
        self.link = nil
        guard let pending else { return }
        self.pending = nil
        steps.append(("frame callback", CACurrentMediaTime()))
        steps.append(("frame shown", link.targetTimestamp))
        let parts = zip(steps.dropFirst(), steps).map { "\($0.0.0) +\(fmt(($0.0.1 - $0.1.1) * 1000))" }
        Log.ui.notice("show steps (ms): \(parts.joined(separator: ", "), privacy: .public)")
        onFirstFrame?(pending.kind, (link.targetTimestamp - pending.eventTime) * 1000)
        // After the first frame: it opens a connection to the window server.
        installOutsideMonitor()
    }

    private func installOutsideMonitor() {
        guard outsideMonitor == nil else { return }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                Log.ui.info("click outside the switcher")
                self?.onClickOutside?()
            }
        }
    }
}

/// A display's panel for the switchers, or for the launcher: its window, Liquid Glass and content.
final class SwitcherSurface {
    let panel = OverlayPanel()
    let content = SwitcherContentView()
    /// Liquid Glass behind the content, dark, at the panel's shape.
    let glass = NSGlassEffectView()
    /// Holds the focus while nobody is searching. Without a first responder, AppKit sets up
    /// text editing in the search field every time the panel is ordered in.
    private let focusRest = FocusRestView()

    init() {
        let container = NSView()
        glass.style = .regular
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.autoresizingMask = [.width, .height]
        container.addSubview(glass)
        container.addSubview(content)
        container.addSubview(focusRest)
        panel.contentView = container
        restFocus()
    }

    func restFocus() { panel.makeFirstResponder(focusRest) }

    /// On screen but transparent, ignoring the mouse.
    func park() {
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
    }

    /// Ends a fade-in still running, so it can't make a hidden or parked panel visible again.
    func stopFade() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 0
        }
    }

    private final class FocusRestView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }
}
