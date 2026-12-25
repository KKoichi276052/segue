import AppKit

/// A small black pill that says what just happened, or what's taking a while, such as bringing
/// a workspace back while its apps launch. It shows where you're looking: under the
/// switcher or launcher while one is open, else at the top of the display you're working on.
/// It never takes the keyboard or the mouse.
@MainActor
public final class StatusHUD {
    /// Where the pill goes.
    public enum Placement {
        /// Just under a panel that's open (its frame in screen coordinates), on its display.
        case near(CGRect, NSScreen)
        /// Centered at the top of a display, under the menu bar.
        case top(NSScreen)
    }

    /// Asked each time the pill appears. By default, the top of the display with the pointer.
    public var placement: () -> Placement? = { Screens.withPointer().map(Placement.top) }

    /// What kind of news it is: an outcome gets a symbol before it, so a failure reads as one
    /// at a glance.
    public enum Tone: Sendable {
        /// Something to know, or something under way.
        case info
        /// It worked: "Saved as 3", "Restarted Zen".
        case success
        /// It didn't, or it can't: "Couldn't open Zen", "Zen isn't running".
        case failure
    }

    private let panel: NSPanel
    private let background = NSView()
    private let glass = NSGlassEffectView()
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private var hideWork: DispatchWorkItem?
    private var lastAnnounced: String?

    public init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        // Above OverlayPanel (+ 2), so notices and errors are never hidden behind the switcher or launcher.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none

        // Dark Liquid Glass, as the switcher panel, with a wash that keeps the text readable
        // over light windows; solid black under Reduce Transparency or Increase Contrast.
        let container = NSView()
        glass.style = .regular
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.cornerRadius = Self.height / 2
        glass.autoresizingMask = [.width, .height]
        container.addSubview(glass)
        background.wantsLayer = true
        background.layer?.cornerRadius = Self.height / 2
        background.layer?.borderWidth = 0.5
        background.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        background.autoresizingMask = [.width, .height]
        container.addSubview(background)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        icon.isHidden = true
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        // The end can say which keys to press.
        label.lineBreakMode = .byTruncatingMiddle
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.appearance = NSAppearance(named: .darkAqua)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [spinner, icon, label])
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        // Centered, so text shorter than the pill's least width doesn't sit at its left.
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: background.leadingAnchor, constant: Self.sidePadding),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: background.trailingAnchor, constant: -Self.sidePadding),
        ])
        panel.contentView = container
    }

    private static let height: CGFloat = 30
    private static let sidePadding: CGFloat = 14
    private static let fade: TimeInterval = 0.12

    /// Shows `text`, with a spinner while `busy`, or the tone's symbol. When `hideAfter` is set,
    /// hides itself then.
    public func show(_ text: String, busy: Bool, hideAfter: TimeInterval? = nil, tone: Tone = .info) {
        hideWork?.cancel()
        label.stringValue = text
        spinner.isHidden = !busy
        busy ? spinner.startAnimation(nil) : spinner.stopAnimation(nil)
        let symbol: (name: String, color: NSColor)? = switch tone {
        case .info: nil
        case .success: ("checkmark.circle.fill", .systemGreen)
        case .failure: ("exclamationmark.triangle.fill", .systemOrange)
        }
        icon.isHidden = symbol == nil || busy
        icon.image = symbol.flatMap { NSImage(systemSymbolName: $0.name, accessibilityDescription: tone == .failure ? L("Failed") : L("Done")) }
        icon.contentTintColor = symbol?.color
        let glassy = !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        glass.isHidden = !glassy
        background.layer?.backgroundColor = NSColor.black.withAlphaComponent(glassy ? 0.5 : 0.9).cgColor
        let leading = busy ? spinner.fittingSize.width + 7 : symbol != nil ? ceil(icon.fittingSize.width) + 7 : CGFloat(0)
        let textWidth = ceil(label.intrinsicContentSize.width) + leading
        let wasShowing = panel.isVisible && panel.alphaValue > 0
        if let placement = placement() {
            let (screen, near): (NSScreen, CGRect?) = switch placement {
            case .near(let frame, let screen): (screen, frame)
            case .top(let screen): (screen, nil)
            }
            let visible = screen.visibleFrame
            let width = min(max(textWidth + 2 * Self.sidePadding, 160), min(720, visible.width - 80)).rounded()
            // A pill already up stays at its height, so a message that follows one ("Restarting
            // Zen", then "Restarted Zen") doesn't jump, even if the panel has closed meanwhile.
            let y = wasShowing ? panel.frame.minY : Self.y(near: near, in: visible)
            let midX = wasShowing ? panel.frame.midX : (near?.midX ?? visible.midX)
            let x = min(max(midX - width / 2, visible.minX + 8), visible.maxX - width - 8).rounded()
            panel.setFrame(CGRect(x: x, y: y, width: width, height: Self.height), display: true)
        }
        if !wasShowing { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fade
            panel.animator().alphaValue = 1
        }
        if text != lastAnnounced {
            lastAnnounced = text
            let priority: NSAccessibilityPriorityLevel = tone == .failure ? .high : .medium
            NSAccessibility.post(element: panel, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: priority.rawValue])
        }
        if let hideAfter {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + hideAfter, execute: work)
        }
    }

    /// The pill's bottom edge: under the panel when there's room, else over it, else inside
    /// its bottom edge, above its hints; with no panel, under the menu bar.
    private static func y(near panel: CGRect?, in visible: CGRect) -> CGFloat {
        let gap: CGFloat = 12
        guard let panel else { return visible.maxY - gap - height }
        if panel.minY - gap - height >= visible.minY + gap { return (panel.minY - gap - height).rounded() }
        if panel.maxY + gap + height <= visible.maxY - gap { return (panel.maxY + gap).rounded() }
        return (panel.minY + 44).rounded()
    }

    public func hide() {
        hideWork?.cancel()
        lastAnnounced = nil
        guard panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.fade
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // A show() during the fade keeps the pill up.
            MainActor.assumeIsolated {
                guard let self, self.panel.alphaValue == 0 else { return }
                self.spinner.stopAnimation(nil)
                self.panel.orderOut(nil)
            }
        })
    }
}
