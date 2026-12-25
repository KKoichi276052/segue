import AppKit
import QuartzCore
import SegueCore

/// One window card in the ⌘ Tab window switcher.
nonisolated final class CardLayer: CALayer {
    private let selection = CALayer()
    private let picture = CALayer()
    private let bigIcon = CALayer()
    private let smallIcon = CALayer()
    private let title = CATextLayer()
    private let subtitle = CATextLayer()
    private let askWash = CALayer()
    /// Top left of the picture for a window that isn't on screen: "Minimized", "Hidden",
    /// "Other desktop".
    private let stateTag = CATextLayer()
    nonisolated(unsafe) private static let tagFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)
    nonisolated(unsafe) private static let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
    nonisolated(unsafe) private static let subtitleFont = NSFont.systemFont(ofSize: 11, weight: .regular)
    nonisolated(unsafe) private static let tagAttrs: [NSAttributedString.Key: Any] = [.font: tagFont]
    @MainActor private static var tagWidthCache: [String: CGFloat] = [:]
    /// How wide a character of the title is.
    @MainActor static let titleAdvance = CharacterWidths(titleFont)
    fileprivate static let emptyCardBg = CGColor(srgbRed: 0.15, green: 0.16, blue: 0.18, alpha: 1)
    private static let imageCardBg = CGColor(gray: 0, alpha: 1)
    private static let whiteColor = CGColor(gray: 1, alpha: 1)
    private static let subtitleColor = CGColor(gray: 1, alpha: 0.76)
    private static let tagFgColor = CGColor(gray: 1, alpha: 0.9)
    private static let tagBgColor = CGColor(gray: 0, alpha: 0.72)
    private static let redColor = NSColor.systemRed.cgColor
    private static let redWashColor = NSColor.systemRed.withAlphaComponent(0.28).cgColor
    private var current: (title: String, subtitle: String, image: CGImage?, icon: NSImage?, selected: Bool, size: CGSize, scale: CGFloat,
                          asks: String?, kind: WindowInfo.Kind)?

    override init() {
        super.init()
        backgroundColor = Self.emptyCardBg
        cornerRadius = 12
        selection.borderWidth = 2
        selection.cornerRadius = 12
        selection.isHidden = true
        addSublayer(selection)
        picture.cornerRadius = 8
        picture.masksToBounds = true
        picture.contentsGravity = .resizeAspect
        addSublayer(picture)
        bigIcon.contentsGravity = .resizeAspect
        picture.addSublayer(bigIcon)
        askWash.backgroundColor = Self.redWashColor
        askWash.cornerRadius = 8
        askWash.isHidden = true
        addSublayer(askWash)
        stateTag.font = Self.tagFont
        stateTag.fontSize = Self.tagFont.pointSize
        stateTag.foregroundColor = Self.tagFgColor
        stateTag.backgroundColor = Self.tagBgColor
        stateTag.cornerRadius = 5
        stateTag.alignmentMode = .center
        stateTag.isHidden = true
        addSublayer(stateTag)
        smallIcon.contentsGravity = .resizeAspect
        addSublayer(smallIcon)
        title.fontSize = Self.titleFont.pointSize
        title.font = Self.titleFont
        title.foregroundColor = Self.whiteColor
        title.truncationMode = .middle
        title.isWrapped = false
        addSublayer(title)
        subtitle.fontSize = Self.subtitleFont.pointSize
        subtitle.font = Self.subtitleFont
        subtitle.foregroundColor = Self.subtitleColor
        subtitle.truncationMode = .middle
        subtitle.isWrapped = false
        addSublayer(subtitle)
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Releases the retained window preview bitmap when pooled or removed.
    func clearImage() {
        picture.contents = nil
        bigIcon.contents = nil
        smallIcon.contents = nil
        current = nil
    }

    @MainActor
    private static func tagWidth(for state: String) -> CGFloat {
        if let cached = tagWidthCache[state] { return cached }
        let w = ceil((state as NSString).size(withAttributes: tagAttrs).width) + 12
        tagWidthCache[state] = w
        return w
    }

    /// The room for the title in a card `width` wide: beside the small icon under a picture,
    /// or centered under the big icon.
    static func titleWidth(cardWidth width: CGFloat, hasImage: Bool) -> CGFloat {
        width - titleInset(hasImage: hasImage) - 10
    }

    private static func titleInset(hasImage: Bool) -> CGFloat { hasImage ? 30 : 10 }

    /// The tag for a window that isn't on screen, as the launcher says it.
    static func stateText(_ kind: WindowInfo.Kind) -> String? {
        switch kind {
        case .onScreen: nil
        case .minimized: L("Minimized")
        case .appHidden: L("Hidden")
        case .otherSpace: L("Other desktop")
        }
    }

    @MainActor
    func update(card: SwitcherModel.Card, frame: CGRect, selected: Bool, scale: CGFloat) {
        if self.frame != frame { self.frame = frame }
        let titleText = card.asks ?? (card.title.isEmpty ? L("Untitled") : card.title)
        // The app's name under the title, unless the title already is it ("T3 Code").
        let namesApp = card.title == card.appName
        let subtitleText = card.asks != nil ? (card.title.isEmpty ? card.appName : card.title)
            : card.detail ?? (namesApp ? "" : card.appName)
        if let prev = current {
            let contentSame = prev.title == titleText && prev.subtitle == subtitleText
                && prev.image === card.image && prev.icon === card.icon
                && prev.size == frame.size && prev.scale == scale
                && prev.asks == card.asks && prev.kind == card.kind
            if contentSame {
                guard prev.selected != selected else { return }
                current?.selected = selected
                selection.paintSelection(asks: card.asks != nil)
                selection.isHidden = !selected && card.asks == nil
                let dimmed = card.asks == nil && card.kind != .onScreen
                picture.opacity = !dimmed || selected ? 1 : 0.6
                return
            }
        }
        current = (titleText, subtitleText, card.image, card.icon, selected, frame.size, scale, card.asks, card.kind)

        let hasImage = card.image != nil
        let pictureFrame = CGRect(x: 0, y: 0, width: frame.width, height: frame.height - GridLayout.Metrics().labelHeight)
        selection.frame = bounds
        selection.paintSelection(asks: card.asks != nil)
        selection.isHidden = !selected && card.asks == nil
        picture.frame = hasImage ? pictureFrame.insetBy(dx: 5, dy: 5) : pictureFrame
        askWash.frame = hasImage ? picture.frame : bounds.insetBy(dx: 3, dy: 3)
        askWash.isHidden = card.asks == nil
        picture.contents = card.image
        picture.backgroundColor = hasImage ? Self.imageCardBg : nil
        let iconSide = min(60, pictureFrame.height * 0.46)
        // Keep the icon below the state tag even at the grid's minimum width.
        let iconY = max(25, ((frame.height - iconSide - 48) / 2).rounded())
        bigIcon.frame = CGRect(x: ((pictureFrame.width - iconSide) / 2).rounded(), y: iconY, width: iconSide, height: iconSide)
        bigIcon.isHidden = hasImage
        bigIcon.contents = hasImage ? nil : card.icon
        // A window that isn't on screen: its picture dimmed, and a tag saying where it is.
        let state = card.asks == nil ? Self.stateText(card.kind) : nil
        picture.opacity = state == nil || selected ? 1 : 0.6
        stateTag.isHidden = state == nil
        if let state {
            stateTag.contentsScale = scale
            stateTag.string = state
            let width = min(Self.tagWidth(for: state), pictureFrame.width - 12)
            stateTag.frame = CGRect(x: 6, y: 6, width: width, height: 17)
        }
        let labelY = hasImage ? pictureFrame.maxY - 2 : bigIcon.frame.maxY + 10
        smallIcon.isHidden = !hasImage
        smallIcon.frame = CGRect(x: 9, y: labelY + 1, width: 16, height: 16)
        smallIcon.contents = hasImage ? card.icon : nil
        let inset = Self.titleInset(hasImage: hasImage)
        let labelWidth = Self.titleWidth(cardWidth: frame.width, hasImage: hasImage)
        title.alignmentMode = hasImage ? .left : .center
        subtitle.alignmentMode = title.alignmentMode
        title.contentsScale = scale
        subtitle.contentsScale = scale
        title.string = titleText
        title.frame = CGRect(x: inset, y: labelY, width: labelWidth, height: 18)
        subtitle.string = subtitleText
        subtitle.frame = CGRect(x: inset, y: labelY + 18, width: labelWidth, height: 16)
    }
}

extension CALayer {
    /// A selected card's highlight: the accent color chosen in System Settings, resolved for the
    /// switcher's dark panel each time it's painted, so a changed accent shows on the next
    /// selection. Red around a card that asks "Close?" or "Delete 1?".
    @MainActor
    func paintSelection(asks: Bool = false) {
        guard !asks else {
            borderColor = NSColor.systemRed.cgColor
            backgroundColor = CardLayer.emptyCardBg
            return
        }
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            borderColor = NSColor.controlAccentColor.cgColor
            backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.3).cgColor
        }
    }
}

/// How wide characters are in a font, measured once each.
@MainActor
final class CharacterWidths {
    private let font: NSFont
    private var widths: [Character: CGFloat] = [:]

    init(_ font: NSFont) { self.font = font }

    func callAsFunction(_ character: Character) -> CGFloat {
        if let cached = widths[character] { return cached }
        let width = (String(character) as NSString).size(withAttributes: [.font: font]).width
        if widths.count >= 1024 { widths.removeAll(keepingCapacity: true) }
        widths[character] = width
        return width
    }
}
