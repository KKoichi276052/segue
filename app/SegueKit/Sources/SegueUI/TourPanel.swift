import AppKit
import SegueCore

/// The tour's coach: a small panel in the middle of the main display that
/// shows which keys to try, with a little animation of what they do, and whether they worked. It
/// never becomes the key window and never activates Segue, so every key goes to the app in
/// front, the switchers and the launcher as usual; its buttons take a click without taking the
/// keyboard. Settings › General has the same controls for the keyboard. What it says is
/// `TourScreen`'s job.
///
/// Not coach marks over the switchers: those show only while keys are held, so there's nothing to
/// point at. Not a temporary key to skip: it could conflict with another app's.
@MainActor
public final class TourPanel: NSObject, NSWindowDelegate {
    public static let width: CGFloat = TourIllustration.width + 40

    /// A button was clicked.
    public var onButton: ((TourScreen.Button) -> Void)?
    /// The close button: pauses the tour, as Later does. Only the button: the panel closing
    /// for any other reason (Segue quitting, End, Done) never calls this.
    public var onClose: (() -> Void)?

    private let panel: CoachPanel
    private var screen: TourScreen?

    private let dots = NSStackView()
    private let illustration = TourIllustration()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    /// The setup card's rows, one for each permission.
    private let checklist = NSStackView()
    private let statusIcon = NSImageView()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let statusRow: NSStackView
    private let buttonRow = NSStackView()
    /// Out of the way while the permission helper stands beside System Settings.
    private var concealed = false

    public override init() {
        panel = CoachPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                           styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel, .fullSizeContentView],
                           backing: .buffered, defer: true)
        statusRow = NSStackView(views: [statusIcon, statusLabel])
        super.init()
        panel.title = L("Segue Tour")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        // Only the close button: it pauses the tour, as Later does.
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        buildContent()
    }

    public var isVisible: Bool { panel.isVisible }

    /// Shows the panel centred on `screen`, a little above the middle where macOS puts its own
    /// alerts, each time the tour starts; while it runs it stays there, or where it was dragged.
    public func show(on screen: NSScreen?) {
        concealed = false
        guard !panel.isVisible else { return }
        fit()
        if let visible = (screen ?? NSScreen.main)?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(CGPoint(x: (visible.midX - size.width / 2).rounded(),
                                         y: (visible.minY + visible.height * 0.6 - size.height / 2).rounded()))
        }
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .created)
        if let screen = self.screen { announce(screen) }
    }

    /// Steps aside while the permission helper shows, where it was; `reveal()` brings it back.
    public func conceal() {
        guard panel.isVisible else { return }
        concealed = true
        panel.orderOut(nil)
    }

    public func reveal() {
        guard concealed else { return }
        concealed = false
        panel.orderFrontRegardless()
        if let screen { announce(screen) }
    }

    public func hide() {
        concealed = false
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    /// The close button. The panel never closes itself: the owner decides, and hides it. Not
    /// `windowWillClose`, which also comes while Segue quits, and once ended the tour then.
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        onClose?()
        return false
    }

    /// Shows `next`; says it to VoiceOver when the step or its state changed.
    public func update(_ next: TourScreen) {
        guard next != screen else { return }
        let changed = next.title != screen?.title || next.tone != screen?.tone
        screen = next
        render(next)
        if changed && panel.isVisible { announce(next) }
    }

    /// The panel's content showing `screen`, drawn offscreen for `--render-tour` (no title
    /// bar, and the animation on its first frame).
    /// `phase` (0...1) draws that point of the card's animation; nil, where the clock is.
    public func renderImage(_ screen: TourScreen, appearance: NSAppearance? = nil, phase: CGFloat? = nil) -> CGImage? {
        panel.appearance = appearance
        illustration.pinnedPhase = phase
        update(screen)
        guard let content = panel.contentView else { return nil }
        content.layoutSubtreeIfNeeded()
        content.setFrameSize(content.fittingSize)
        content.layoutSubtreeIfNeeded()
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return nil }
        content.cacheDisplay(in: content.bounds, to: rep)
        guard let drawn = rep.cgImage,
              let context = CGContext(data: nil, width: drawn.width, height: drawn.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return nil }
        var background = NSColor.windowBackgroundColor.cgColor
        content.effectiveAppearance.performAsCurrentDrawingAppearance { background = NSColor.windowBackgroundColor.cgColor }
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: drawn.width, height: drawn.height))
        context.draw(drawn, in: CGRect(x: 0, y: 0, width: drawn.width, height: drawn.height))
        return context.makeImage()
    }

    // MARK: Content

    private func buildContent() {
        let textWidth = Self.width - 40
        // The dots sit in the title bar's row, right of the close button.
        dots.spacing = 3
        dots.setAccessibilityElement(false)
        let top = NSStackView(views: [NSView(), dots])
        top.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.preferredMaxLayoutWidth = textWidth
        bodyLabel.preferredMaxLayoutWidth = textWidth
        bodyLabel.textColor = .secondaryLabelColor
        statusIcon.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        statusIcon.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.preferredMaxLayoutWidth = textWidth - 22
        statusLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        statusRow.spacing = 6
        statusRow.alignment = .firstBaseline
        buttonRow.spacing = 8
        checklist.orientation = .vertical
        checklist.alignment = .leading
        checklist.spacing = 10

        let stack = NSStackView(views: [top, illustration, titleLabel, bodyLabel, checklist, statusRow, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(6, after: top)
        stack.setCustomSpacing(12, after: illustration)
        stack.setCustomSpacing(12, after: bodyLabel)
        stack.setCustomSpacing(12, after: checklist)
        stack.setCustomSpacing(14, after: statusRow)
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: Self.width),
            top.widthAnchor.constraint(equalToConstant: textWidth),
            // Full width, so a centred title centres on the card.
            titleLabel.widthAnchor.constraint(equalToConstant: textWidth),
            // Level with the close button, so the title starts below it.
            top.heightAnchor.constraint(equalToConstant: 16),
            checklist.widthAnchor.constraint(equalToConstant: textWidth),
        ])
        panel.contentView = content
    }

    private func render(_ screen: TourScreen) {
        dots.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let index = screen.stepIndex {
            for i in 0..<screen.stepCount { dots.addArrangedSubview(Self.dot(on: i <= index)) }
        }
        // The setup card's title is a headline, centred, well above its 13 pt row titles; the
        // step cards keep a title over their body.
        let isSetup = screen.stepIndex == nil && !screen.checklist.isEmpty
        titleLabel.font = .systemFont(ofSize: isSetup ? 20 : 15, weight: isSetup ? .bold : .semibold)
        titleLabel.alignment = isSetup ? .center : .natural
        titleLabel.stringValue = screen.title
        illustration.show(screen.scene, keys: screen.keys)
        bodyLabel.stringValue = screen.body
        bodyLabel.isHidden = screen.body.isEmpty
        if let stack = titleLabel.superview as? NSStackView {
            stack.setCustomSpacing(isSetup ? 20 : 12, after: illustration)
            stack.setCustomSpacing(screen.body.isEmpty ? 16 : NSStackView.useDefaultSpacing, after: titleLabel)
        }
        checklist.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, row) in screen.checklist.enumerated() {
            let view = setupRow(row, index: index)
            checklist.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: checklist.widthAnchor).isActive = true
        }
        checklist.isHidden = screen.checklist.isEmpty
        let (symbol, color) = Self.statusStyle(screen.tone)
        statusIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        statusIcon.contentTintColor = color
        statusLabel.stringValue = screen.status
        // A note reads as a note; the rest is what the step is waiting for, so it stands out.
        statusLabel.textColor = screen.tone == .info ? .secondaryLabelColor : .labelColor
        statusLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: screen.tone == .info ? .regular : .medium)
        statusRow.isHidden = screen.status.isEmpty

        // Push buttons, as a macOS dialog has them: End Tour, which leaves the tour, alone on
        // the left; the rest on the right, the ways out (Skip, Later) before the actions, and
        // the last action filled: the one to press.
        buttonRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let leaving = screen.buttons.indices.filter { screen.buttons[$0] == .end }
        let right = screen.buttons.indices.filter { screen.buttons[$0] != .end && screen.buttons[$0].isQuiet }
            + screen.buttons.indices.filter { !screen.buttons[$0].isQuiet }
        let prominent = screen.buttons.indices.last { !screen.buttons[$0].isQuiet }
        for i in leaving { buttonRow.addArrangedSubview(button(screen.buttons[i], tag: i, prominent: false)) }
        buttonRow.addArrangedSubview(NSView())
        for i in right { buttonRow.addArrangedSubview(button(screen.buttons[i], tag: i, prominent: i == prominent)) }
        fit()
    }

    /// Grows or shrinks to fit, keeping the top edge where it is, so the title stays put.
    private func fit() {
        guard let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        guard size != content.frame.size else { return }
        let top = panel.frame.maxY
        panel.setContentSize(size)
        if panel.isVisible { panel.setFrameTopLeftPoint(CGPoint(x: panel.frame.minX, y: top)) }
    }

    @objc private func pressed(_ sender: NSButton) {
        guard let screen else { return }
        if sender.tag >= Self.rowTagBase {
            let row = (sender.tag - Self.rowTagBase) / 10, button = (sender.tag - Self.rowTagBase) % 10
            guard screen.checklist.indices.contains(row), screen.checklist[row].buttons.indices.contains(button) else { return }
            onButton?(screen.checklist[row].buttons[button])
            return
        }
        guard screen.buttons.indices.contains(sender.tag) else { return }
        onButton?(screen.buttons[sender.tag])
    }

    /// Row buttons' tags: this, plus 10 × the row, plus the button.
    private static let rowTagBase = 1000

    /// A push button; `prominent` fills it with the accent color, the one to press.
    private func button(_ kind: TourScreen.Button, tag: Int, prominent: Bool) -> NSButton {
        let control = prominent
            ? ProminentButton(title: kind.title, target: self, action: #selector(pressed(_:)))
            : FirstClickButton(title: kind.title, target: self, action: #selector(pressed(_:)))
        control.bezelStyle = .push
        control.controlSize = .regular
        control.tag = tag
        return control
    }

    /// A setup row: whether it's on, what it is, and its buttons on the right; the row to do
    /// now has the tinted button.
    private func setupRow(_ row: TourSetupRow, index: Int) -> NSView {
        let icon = NSImageView()
        let (symbol, color): (String, NSColor) = switch row.state {
        case .on: ("checkmark.circle.fill", .systemGreen)
        case .waiting: ("circle.dotted", .controlAccentColor)
        case .declined: ("minus.circle", .tertiaryLabelColor)
        case .off: ("circle", row.isNext ? .controlAccentColor : .tertiaryLabelColor)
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 16, weight: .medium)
        icon.contentTintColor = color
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true

        let title = NSTextField(labelWithString: row.title)
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        let buttons = NSStackView()
        buttons.spacing = 6
        buttons.setContentHuggingPriority(.required, for: .horizontal)
        buttons.setContentCompressionResistancePriority(.required, for: .horizontal)
        for (i, kind) in row.buttons.enumerated() {
            let prominent = row.isNext && i == row.buttons.count - 1 && !kind.isQuiet
            buttons.addArrangedSubview(button(kind, tag: Self.rowTagBase + index * 10 + i, prominent: prominent))
        }

        // The text takes what the icon, the buttons and the padding leave, so every row's
        // buttons end at the same right edge.
        let inset: CGFloat = 14, gap: CGFloat = 12
        let textWidth = Self.width - 40 - (2 * inset + 18 + 2 * gap) - (row.buttons.isEmpty ? 0 : buttons.fittingSize.width)
        let detail = NSTextField(wrappingLabelWithString: row.detail)
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor
        detail.preferredMaxLayoutWidth = textWidth
        // Once it's on, the tick says so: just the title.
        let text = NSStackView(views: row.detail.isEmpty ? [title] : [title, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 3
        text.translatesAutoresizingMaskIntoConstraints = false
        text.widthAnchor.constraint(equalToConstant: textWidth).isActive = true

        let line = SetupRowView(views: [icon, text, buttons])
        line.spacing = gap
        line.alignment = .centerY
        line.edgeInsets = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        line.wantsLayer = true
        line.layer?.cornerRadius = 12
        line.setAccessibilityElement(true)
        line.setAccessibilityRole(.group)
        line.setAccessibilityLabel(row.spoken)
        return line
    }

    private func announce(_ screen: TourScreen) {
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: screen.announcement,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private static func statusStyle(_ tone: TourScreen.Tone) -> (String, NSColor) {
        switch tone {
        case .waiting: ("circle.dotted", .secondaryLabelColor)
        case .progress: ("circle.lefthalf.filled", .controlAccentColor)
        case .done: ("checkmark.circle.fill", .systemGreen)
        case .blocked: ("exclamationmark.triangle.fill", .systemOrange)
        case .hint: ("lightbulb", .systemYellow)
        case .info: ("info.circle", .secondaryLabelColor)
        }
    }

    private static func dot(on: Bool) -> NSView {
        let dot = ProgressDotView(on: on)
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 14),
            dot.heightAnchor.constraint(equalToConstant: 4),
        ])
        return dot
    }
}

/// Never key or main: the keyboard stays with the app in front.
private final class CoachPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// A button that acts on the first click, in a panel that's never key.
private final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The one button to press, filled with the accent color. A push button's `bezelColor` shows
/// only in the key window, and this panel is never key, so it draws its own fill.
private final class ProminentButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override var isHighlighted: Bool { didSet { needsDisplay = true } }
    override var title: String { didSet { styleTitle() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    convenience init(title: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
    }

    /// A regular push button's height, with room on either side of the title.
    override var intrinsicContentSize: NSSize {
        let text = attributedTitle.size()
        return NSSize(width: (text.width + 28).rounded(.up), height: 24)
    }

    override func updateLayer() {
        layer?.cornerRadius = 6
        let fill = isHighlighted ? NSColor.controlAccentColor.blended(withFraction: 0.25, of: .black) : NSColor.controlAccentColor
        layer?.backgroundColor = fill?.cgColor
    }

    private func styleTitle() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium),
            .foregroundColor: NSColor.white,
            .paragraphStyle: style,
        ])
        invalidateIntrinsicContentSize()
    }
}

/// A setup row's background, following light and dark mode.
private final class SetupRowView: NSStackView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
    }
}

/// A progress dot whose color follows light/dark mode and the accent color.
private final class ProgressDotView: NSView {
    private let on: Bool

    init(on: Bool) {
        self.on = on
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 2
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = (on ? NSColor.controlAccentColor : NSColor.quaternaryLabelColor).cgColor
    }
}
