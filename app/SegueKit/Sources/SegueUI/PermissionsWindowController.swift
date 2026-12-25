import AppKit
import SegueCore

/// The setup window: one step at a time, Device Control and Data Access
/// (Accessibility on macOS 26) first, then optional Screen Recording, then a "ready" screen
/// with the keys to try. It checks the status once a second, but only while it's open.
///
/// The main action opens System Settings on the pane, with a helper beside it holding Segue's
/// icon to drag into the list (PermissionHelperPanel). The helper's "Add It for Me" (after a
/// missed drop or a stall) asks macOS to show its own request instead, which adds Segue to the
/// list. What each state says is SetupScreen's job.
public final class PermissionsWindowController: NSWindowController, NSWindowDelegate {
    /// A key to try on the ready screen, such as "⌘ Tab" and "Switch windows".
    public struct KeyHint: Sendable {
        public var keys: String
        public var what: String
        public init(keys: String, what: String) {
            self.keys = keys
            self.what = what
        }
    }

    public struct Actions {
        public var status: () -> PermissionStatus
        public var request: (PermissionKind) -> Void
        public var openSettings: (PermissionKind) -> Void
        public var relaunch: () -> Void
        public var skipScreenRecording: () -> Void
        public var screenRecordingSkipped: () -> Bool
        public var changed: (PermissionStatus) -> Void
        /// System Settings' frontmost window in AppKit coordinates, or nil if it has none on
        /// screen. Must not need a permission of its own.
        public var settingsWindowFrame: () -> CGRect?
        public var readyKeys: () -> [KeyHint]

        public init(status: @escaping () -> PermissionStatus, request: @escaping (PermissionKind) -> Void,
                    openSettings: @escaping (PermissionKind) -> Void, relaunch: @escaping () -> Void,
                    skipScreenRecording: @escaping () -> Void, screenRecordingSkipped: @escaping () -> Bool,
                    changed: @escaping (PermissionStatus) -> Void, settingsWindowFrame: @escaping () -> CGRect?,
                    readyKeys: @escaping () -> [KeyHint]) {
            self.status = status
            self.request = request
            self.openSettings = openSettings
            self.relaunch = relaunch
            self.skipScreenRecording = skipScreenRecording
            self.screenRecordingSkipped = screenRecordingSkipped
            self.changed = changed
            self.settingsWindowFrame = settingsWindowFrame
            self.readyKeys = readyKeys
        }
    }

    private static let width: CGFloat = 420
    private static let textWidth: CGFloat = width - 64

    private let actions: Actions
    private let macOSMajor: Int
    private var timer: Timer?
    private var lastStatus: PermissionStatus?
    private var screen: SetupScreen?
    /// Permissions the user has asked for, by either route.
    private var requested: Set<PermissionKind> = []
    /// Segue had control and lost it; cleared once it's back.
    private var revoked = false

    /// System Settings with the drag helper beside it, while a permission is being turned on.
    private lazy var guide = GuidedGrant(hooks: .init(
        openSettings: { [weak self] kind in self?.actions.openSettings(kind) },
        request: { [weak self] kind in self?.actions.request(kind) },
        relaunch: { [weak self] in self?.actions.relaunch() },
        settingsWindowFrame: { [weak self] in self?.actions.settingsWindowFrame() },
        perform: { [weak self] action in self?.performHelper(action) }
    ))

    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let keysStack = NSStackView()
    private let primaryButton = NSButton(title: "", target: nil, action: nil)
    private let secondaryRow = NSStackView()
    private let progressLabel = NSTextField(labelWithString: "")
    private let helpButton = NSButton(title: "", target: nil, action: nil)
    private var footer = NSStackView()
    private var secondaryActions: [SetupScreen.Action] = []

    public init(macOSMajor: Int, actions: Actions) {
        self.actions = actions
        self.macOSMajor = macOSMajor
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 320),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        window.title = L("Set up Segue")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildContent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows the window on the step that's next. `revoked` says Segue lost its permission.
    public func present(revoked: Bool = false) {
        if revoked { self.revoked = true }
        let wasVisible = window?.isVisible ?? false
        refresh()
        if !wasVisible { window?.center() }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    public func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        guide.stop()
    }

    // MARK: Content

    private func buildContent() {
        let appIcon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
        appIcon.translatesAutoresizingMaskIntoConstraints = false
        appIcon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        appIcon.heightAnchor.constraint(equalToConstant: 64).isActive = true
        appIcon.setAccessibilityElement(false)

        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.preferredMaxLayoutWidth = Self.textWidth
        bodyLabel.alignment = .center
        bodyLabel.textColor = .secondaryLabelColor
        bodyLabel.preferredMaxLayoutWidth = Self.textWidth - 24
        spinner.style = .spinning
        spinner.controlSize = .small
        let bodyRow = NSStackView(views: [spinner, bodyLabel])
        bodyRow.spacing = 8
        bodyRow.alignment = .centerY

        keysStack.orientation = .vertical
        keysStack.alignment = .leading
        keysStack.spacing = 8

        primaryButton.bezelStyle = .push
        primaryButton.controlSize = .large
        primaryButton.keyEquivalent = "\r"
        primaryButton.target = self
        primaryButton.action = #selector(primaryPressed)
        primaryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true

        secondaryRow.spacing = 18

        progressLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        progressLabel.textColor = .tertiaryLabelColor
        helpButton.bezelStyle = .helpButton
        helpButton.target = self
        helpButton.action = #selector(showWhy)
        helpButton.toolTip = L("Why Segue asks for this")
        helpButton.setAccessibilityLabel(L("Why Segue asks for this"))
        footer = NSStackView(views: [progressLabel, NSView(), helpButton])
        footer.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [appIcon, titleLabel, bodyRow, keysStack, primaryButton, secondaryRow, footer])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(16, after: appIcon)
        stack.setCustomSpacing(20, after: bodyRow)
        stack.setCustomSpacing(20, after: keysStack)
        stack.setCustomSpacing(12, after: primaryButton)
        stack.setCustomSpacing(22, after: secondaryRow)
        stack.edgeInsets = NSEdgeInsets(top: 40, left: 32, bottom: 18, right: 32)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: Self.width),
            footer.widthAnchor.constraint(equalToConstant: Self.textWidth),
        ])
        window?.contentView = content
    }

    private func render(_ screen: SetupScreen, stageChanged: Bool) {
        titleLabel.stringValue = screen.title
        bodyLabel.stringValue = screen.body
        spinner.isHidden = !screen.waiting
        if screen.waiting { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }

        keysStack.isHidden = screen.stage != .ready
        if screen.stage == .ready && stageChanged {
            keysStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for hint in actions.readyKeys() { keysStack.addArrangedSubview(Self.keyRow(hint)) }
        }

        primaryButton.title = screen.primary.title
        secondaryActions = screen.secondary
        secondaryRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, action) in screen.secondary.enumerated() {
            let button = NSButton(title: action.title, target: self, action: #selector(secondaryPressed(_:)))
            button.isBordered = false
            button.contentTintColor = .controlAccentColor
            button.tag = i
            secondaryRow.addArrangedSubview(button)
        }
        secondaryRow.isHidden = screen.secondary.isEmpty
        progressLabel.stringValue = screen.progress ?? ""
        // Ready has no step to count and nothing to explain.
        footer.isHidden = screen.stage == .ready

        if let window, let content = window.contentView, content.fittingSize != content.frame.size {
            let top = window.frame.maxY
            window.setContentSize(content.fittingSize)
            if window.isVisible { window.setFrameTopLeftPoint(CGPoint(x: window.frame.minX, y: top)) }
        }
        if stageChanged, let window, window.isVisible {
            NSAccessibility.post(element: window, notification: .announcementRequested,
                                 userInfo: [.announcement: L("\(screen.title). \(screen.body)"),
                                            .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    /// One key to try: its keys as keycaps, then what it does.
    private static func keyRow(_ hint: KeyHint) -> NSView {
        let caps = hint.keys.split(separator: " ").map { part -> NSView in
            let label = NSTextField(labelWithString: String(part))
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.alignment = .center
            let cap = SetupKeycapView()
            cap.wantsLayer = true
            cap.layer?.cornerRadius = 5
            cap.layer?.borderWidth = 1
            label.translatesAutoresizingMaskIntoConstraints = false
            cap.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: 7),
                label.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -7),
                label.centerYAnchor.constraint(equalTo: cap.centerYAnchor),
                cap.heightAnchor.constraint(equalToConstant: 22),
                cap.widthAnchor.constraint(greaterThanOrEqualToConstant: 24),
            ])
            return cap
        }
        let keys = NSStackView(views: caps)
        keys.spacing = 3
        keys.translatesAutoresizingMaskIntoConstraints = false
        keys.widthAnchor.constraint(greaterThanOrEqualToConstant: 86).isActive = true
        let what = NSTextField(labelWithString: hint.what)
        let row = NSStackView(views: [keys, what])
        row.spacing = 12
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.staticText)
        row.setAccessibilityLabel("\(hint.keys): \(hint.what)")
        return row
    }

    @objc private func showWhy() {
        guard let kind = currentKind else { return }
        let label = NSTextField(wrappingLabelWithString: kind.purpose)
        label.preferredMaxLayoutWidth = 280
        let container = NSView()
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            label.widthAnchor.constraint(equalToConstant: 280),
        ])
        let controller = NSViewController()
        controller.view = container
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.show(relativeTo: helpButton.bounds, of: helpButton, preferredEdge: .maxY)
    }

    // MARK: Actions

    @objc private func primaryPressed() {
        if let action = screen?.primary { perform(action) }
    }

    @objc private func secondaryPressed(_ sender: NSButton) {
        guard secondaryActions.indices.contains(sender.tag) else { return }
        perform(secondaryActions[sender.tag])
    }

    private var currentKind: PermissionKind? {
        switch screen?.stage {
        case .control?: .control
        case .screenRecording?: .screenRecording
        default: nil
        }
    }

    private func perform(_ action: SetupScreen.Action) {
        switch action {
        case .openSettings:
            if let kind = currentKind { openGuided(kind) }
        case .relaunch: actions.relaunch()
        case .skip: skipScreenRecording()
        case .notNow, .done: window?.close()
        }
    }

    /// The guided route: System Settings on the pane, and the helper beside it.
    private func openGuided(_ kind: PermissionKind) {
        requested.insert(kind)
        guide.open(kind, granted: isGranted(kind))
        refresh()
    }

    private func skipScreenRecording() {
        actions.skipScreenRecording()
        guide.stop()
        refresh()
    }

    private func refresh() {
        let status = actions.status()
        if status != lastStatus {
            lastStatus = status
            actions.changed(status)
        }
        if status.accessibility { revoked = false }
        let next = SetupScreen.make(status: status, requested: requested,
                                    screenRecordingSkipped: actions.screenRecordingSkipped(),
                                    revoked: revoked, macOSMajor: macOSMajor)
        if next != screen {
            let stageChanged = next.stage != screen?.stage
            screen = next
            render(next, stageChanged: stageChanged)
        }
        // A permission granted under the helper shows there at the next check.
        if let kind = guide.kind { guide.update(granted: Self.granted(kind, in: status)) }
    }

    private static func granted(_ kind: PermissionKind, in status: PermissionStatus) -> Bool {
        kind == .control ? status.accessibility : status.screenRecording
    }

    // MARK: The drag helper

    private func isGranted(_ kind: PermissionKind) -> Bool {
        lastStatus.map { Self.granted(kind, in: $0) } ?? false
    }

    private func performHelper(_ action: HelperScreen.Action) {
        switch action {
        case .addPreviews: openGuided(.screenRecording)
        case .skip:
            skipScreenRecording()
            backToSegue()
        case .done: backToSegue()
        case .addForMe, .relaunch: break  // GuidedGrant handles these.
        }
    }

    /// Leaves System Settings for the setup window, on its next step or the ready screen.
    private func backToSegue() {
        guide.stop()
        refresh()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// A keycap whose border and fill adapt dynamically to light and dark mode.
private final class SetupKeycapView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
    }
}
