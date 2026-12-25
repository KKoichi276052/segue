import AppKit
import QuartzCore
import SegueCore

/// The small helper that sits beside System Settings while a permission is being set up:
/// Segue's icon to drag into the pane's list, one line on what to do
/// next, and whether macOS has granted it yet. Fallbacks show only after a drop that missed or
/// a while with no progress. It never activates Segue, so System Settings stays in front while
/// you drag and flip the switch; the setup window remains the keyboard route. What each state
/// says is HelperScreen's job.
@MainActor
final class PermissionHelperPanel: NSObject, NSWindowDelegate {
    struct Callbacks {
        var perform: (HelperScreen.Action) -> Void
        /// The helper's close button.
        var closed: () -> Void
    }

    static let width: CGFloat = 260
    /// How long without a grant before the fallback is offered.
    private static let stallSeconds: TimeInterval = 8

    private let panel: NSPanel
    private let callbacks: Callbacks
    private let appURL: URL?
    private var kind: PermissionKind = .control
    private var granted = false
    private var drop: HelperScreen.Drop?
    private var stalled = false
    private var stallTimer: Timer?
    private var settingsFrame: CGRect?
    private var screen: HelperScreen?
    private var actions: [HelperScreen.Action] = []

    private let doneIcon = NSImageView()
    private let tileRow: NSStackView
    private let tile: AppDragTile
    private let leftArrow = NSImageView()
    private let rightArrow = NSImageView()
    private let headline = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let detailRow: NSStackView
    private let buttonRow = NSStackView()

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
        // The bundle that's actually running: its code signature is what macOS grants.
        let bundle = Bundle.main.bundleURL
        appURL = bundle.pathExtension == "app" ? bundle : nil
        tile = AppDragTile(appURL: appURL ?? bundle)
        tileRow = NSStackView(views: [leftArrow, tile, rightArrow])
        detailRow = NSStackView(views: [spinner, detail])
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                        styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel, .fullSizeContentView],
                        backing: .buffered, defer: true)
        super.init()
        tile.onDragEnded = { [weak self] accepted, point in
            guard let self else { return }
            drop = HelperScreen.drop(accepted: accepted, at: point, settings: settingsFrame)
            restartStallTimer()
            render()
        }

        panel.title = L("Set up Segue")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        buildContent()
    }

    /// What to show: the permission, and whether macOS reports it granted.
    func update(kind: PermissionKind, granted: Bool) {
        if kind != self.kind {
            drop = nil
            restartStallTimer()
        }
        if stallTimer == nil && !stalled { restartStallTimer() }
        self.kind = kind
        self.granted = granted
        render()
    }

    /// Shows the helper beside System Settings' window (AppKit coordinates), or moves it there.
    func show(besideSettings settings: CGRect) {
        settingsFrame = settings
        if let content = panel.contentView, content.fittingSize != content.frame.size {
            panel.setContentSize(content.fittingSize)
        }
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: settings.midX, y: settings.midY)) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = PermissionGuide.helperOrigin(helper: panel.frame.size, settings: settings, visible: visible)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        // An arrow on the tile's side that faces Settings.
        let side = PermissionGuide.side(of: panel.frame, settings: settings)
        leftArrow.isHidden = side != .right
        rightArrow.isHidden = side != .left
        if !panel.isVisible {
            panel.orderFrontRegardless()
            NSAccessibility.post(element: panel, notification: .created)
            if let screen = self.screen { announce(screen) }
        }
    }

    func hide() {
        stallTimer?.invalidate()
        stallTimer = nil
        stalled = false
        drop = nil
        tile.pulses = false
        spinner.stopAnimation(nil)
        if panel.isVisible { panel.orderOut(nil) }
    }

    func windowWillClose(_ notification: Notification) {
        stallTimer?.invalidate()
        stallTimer = nil
        callbacks.closed()
    }

    private func restartStallTimer() {
        stalled = false
        stallTimer?.invalidate()
        stallTimer = Timer.scheduledTimer(withTimeInterval: Self.stallSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stalled = true
                self?.stallTimer = nil
                self?.render()
            }
        }
    }

    // MARK: Content

    private func buildContent() {
        doneIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        doneIcon.symbolConfiguration = .init(pointSize: 34, weight: .regular)
        doneIcon.contentTintColor = .systemGreen

        for (arrow, name) in [(leftArrow, "arrow.left"), (rightArrow, "arrow.right")] {
            arrow.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            arrow.symbolConfiguration = .init(pointSize: 15, weight: .semibold)
            arrow.contentTintColor = .tertiaryLabelColor
            arrow.isHidden = true
        }
        tileRow.spacing = 10
        tileRow.alignment = .centerY
        tileRow.isHidden = appURL == nil

        let textWidth = Self.width - 40
        headline.font = .systemFont(ofSize: 15, weight: .semibold)
        headline.alignment = .center
        headline.preferredMaxLayoutWidth = textWidth
        detail.alignment = .center
        detail.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize + 1)
        detail.preferredMaxLayoutWidth = textWidth - 24
        spinner.style = .spinning
        spinner.controlSize = .small
        detailRow.spacing = 6
        detailRow.alignment = .centerY
        buttonRow.spacing = 8

        let stack = NSStackView(views: [doneIcon, tileRow, headline, detailRow, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.setCustomSpacing(14, after: tileRow)
        stack.setCustomSpacing(10, after: doneIcon)
        stack.setCustomSpacing(14, after: detailRow)
        stack.edgeInsets = NSEdgeInsets(top: 30, left: 20, bottom: 18, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        panel.contentView = content
    }

    private func render() {
        var next = HelperScreen.make(kind: kind, granted: granted, drop: drop, stalled: stalled)
        // Without an app bundle to drag (a bare binary), the + button is the way in.
        if appURL == nil && next.showsTile {
            next.headline = L("Add Segue to the list")
            next.detail = L("Click + under the list and choose Segue.")
            next.showsTile = false
        }
        guard next != screen else { return }
        let headlineChanged = next.headline != screen?.headline
        screen = next

        doneIcon.isHidden = !next.granted
        tileRow.isHidden = !next.showsTile
        tile.pulses = next.showsTile && drop == nil
        headline.stringValue = next.headline
        detail.stringValue = next.detail
        detailRow.isHidden = next.detail.isEmpty && !next.waiting
        spinner.isHidden = !next.waiting
        if next.waiting { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }

        actions = next.actions
        buttonRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, action) in next.actions.enumerated() {
            let button = NSButton(title: action.title, target: self, action: #selector(actionPressed(_:)))
            button.bezelStyle = .push
            button.tag = i
            // The first is the one to press; the panel is never key, so it's tinted, not default.
            if i == 0 && next.actions.count > 1 { button.bezelColor = .controlAccentColor }
            buttonRow.addArrangedSubview(button)
        }
        buttonRow.isHidden = next.actions.isEmpty

        if let content = panel.contentView, panel.isVisible {
            let top = panel.frame.maxY
            panel.setContentSize(content.fittingSize)
            panel.setFrameTopLeftPoint(CGPoint(x: panel.frame.minX, y: top))
        }
        if headlineChanged && panel.isVisible { announce(next) }
    }

    private func announce(_ screen: HelperScreen) {
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: L("\(screen.headline). \(screen.detail)"),
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    @objc private func actionPressed(_ sender: NSButton) {
        guard actions.indices.contains(sender.tag) else { return }
        callbacks.perform(actions[sender.tag])
    }
}

/// Segue's icon, which drags the running Segue.app as a file URL, as Finder would. Offers only
/// a copy, so dropping it on the Desktop or a folder by mistake can't move the app.
@MainActor
private final class AppDragTile: NSView, NSDraggingSource {
    static let size: CGFloat = 92
    static let iconSize: CGFloat = 68

    /// Whether something took the drag, and where it ended (screen coordinates).
    var onDragEnded: (Bool, CGPoint) -> Void = { _, _ in }
    /// A slow breathing of the dashed border, so the tile reads as the thing to drag. Off under
    /// Reduce Motion.
    var pulses = false {
        didSet { if pulses != oldValue { updatePulse() } }
    }

    private let appURL: URL
    private let icon: NSImage
    private let border = CAShapeLayer()
    private var mouseDownEvent: NSEvent?

    init(appURL: URL) {
        self.appURL = appURL
        icon = NSWorkspace.shared.icon(forFile: appURL.path)
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Self.size).isActive = true
        heightAnchor.constraint(equalToConstant: Self.size).isActive = true
        wantsLayer = true
        layer?.cornerRadius = 16
        border.fillColor = nil
        border.lineWidth = 1.5
        border.lineDashPattern = [6, 4]
        layer?.addSublayer(border)
        let image = NSImageView(image: icon)
        image.imageScaling = .scaleProportionallyUpOrDown
        image.translatesAutoresizingMaskIntoConstraints = false
        addSubview(image)
        NSLayoutConstraint.activate([
            image.centerXAnchor.constraint(equalTo: centerXAnchor),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: Self.iconSize),
            image.heightAnchor.constraint(equalToConstant: Self.iconSize),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L("Segue app icon. Drag it into the list in System Settings."))
        toolTip = L("Drag into the list in System Settings")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
        border.strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.6).cgColor
    }

    override func layout() {
        super.layout()
        border.frame = bounds
        border.path = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerWidth: 15, cornerHeight: 15, transform: nil)
    }

    private func updatePulse() {
        border.removeAnimation(forKey: "pulse")
        guard pulses, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.3
        pulse.duration = 1.1
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        border.add(pulse, forKey: "pulse")
    }

    // The panel never becomes key, so the first click has to start the drag.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) { mouseDownEvent = event }

    override func mouseUp(with event: NSEvent) { mouseDownEvent = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard dx * dx + dy * dy >= 9 else { return }
        mouseDownEvent = nil
        let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
        let side = Self.iconSize
        item.setDraggingFrame(NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side),
                              contents: icon)
        let session = beginDraggingSession(with: [item], event: down, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragEnded(operation != [], screenPoint)
    }
}
