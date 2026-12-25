import AppKit
import QuartzCore

/// One launcher, composer, or snap-assist row: icon, title, grey detail after it, and grey
/// text at the right end.
nonisolated final class RowLayer: CALayer {
    private let selection = CALayer()
    private let icon = CALayer()
    private let title = CATextLayer()
    private let detail = CATextLayer()
    private let accessory = CATextLayer()
    nonisolated(unsafe) private static let titleFont = NSFont.systemFont(ofSize: 14)
    nonisolated(unsafe) private static let detailFont = NSFont.systemFont(ofSize: 13)
    nonisolated(unsafe) private static let titleAttrs: [NSAttributedString.Key: Any] = [.font: titleFont]
    nonisolated(unsafe) private static let detailAttrs: [NSAttributedString.Key: Any] = [.font: detailFont]
    /// How wide a character of the title is.
    @MainActor static let titleAdvance = CharacterWidths(titleFont)
    @MainActor private static var titleWidthCache: [String: CGFloat] = [:]
    @MainActor private static var detailWidthCache: [String: CGFloat] = [:]
    private static let selectionBg = CGColor(gray: 1, alpha: 0.13)
    private static let redWash = NSColor.systemRed.withAlphaComponent(0.28).cgColor
    private static let redColor = NSColor.systemRed.cgColor
    private static let titleFg = CGColor(gray: 1, alpha: 1)
    private static let detailFg = CGColor(gray: 1, alpha: 0.45)

    private var current: (title: String, detail: String, accessory: String, icon: NSImage?, selected: Bool, asks: Bool,
                          size: CGSize, scale: CGFloat)?

    override init() {
        super.init()
        selection.backgroundColor = Self.selectionBg
        selection.cornerRadius = 8
        selection.borderColor = Self.redColor
        selection.isHidden = true
        addSublayer(selection)
        icon.contentsGravity = .resizeAspect
        addSublayer(icon)
        for (text, font, color) in [(title, Self.titleFont, Self.titleFg), (detail, Self.detailFont, Self.detailFg),
                                    (accessory, Self.detailFont, Self.detailFg)] {
            text.font = font
            text.fontSize = font.pointSize
            text.foregroundColor = color
            text.truncationMode = .end
            text.isWrapped = false
            addSublayer(text)
        }
        accessory.alignmentMode = .right
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func clearContents() {
        icon.contents = nil
        current = nil
    }

    @MainActor
    private static func measuredTitleWidth(_ text: String) -> CGFloat {
        if let cached = titleWidthCache[text] { return cached }
        let w = ceil((text as NSString).size(withAttributes: titleAttrs).width) + 4
        if titleWidthCache.count >= 512 { titleWidthCache.removeAll(keepingCapacity: true) }
        titleWidthCache[text] = w
        return w
    }

    @MainActor
    private static func measuredDetailWidth(_ text: String) -> CGFloat {
        if let cached = detailWidthCache[text] { return cached }
        let w = ceil((text as NSString).size(withAttributes: detailAttrs).width) + 4
        if detailWidthCache.count >= 256 { detailWidthCache.removeAll(keepingCapacity: true) }
        detailWidthCache[text] = w
        return w
    }

    private static let left: CGFloat = 44

    /// The right edge of the title and detail, before the grey text at the end.
    @MainActor
    private static func textEnd(rowWidth: CGFloat, accessory: String) -> CGFloat {
        rowWidth - 12 - (accessory.isEmpty ? 0 : measuredDetailWidth(accessory) + 16)
    }

    /// The most a row's title can take, keeping some room for the detail after it.
    private static func titleLimit(textEnd: CGFloat, hasDetail: Bool) -> CGFloat {
        max(0, (textEnd - left) * (hasDetail ? 0.7 : 1))
    }

    /// The room `card`'s title has in a row `width` wide when it isn't asking anything.
    @MainActor
    static func titleRoom(_ card: SwitcherModel.Card, rowWidth width: CGFloat) -> CGFloat {
        titleLimit(textEnd: textEnd(rowWidth: width, accessory: card.accessory ?? ""), hasDetail: card.detail?.isEmpty == false) - 4
    }

    @MainActor
    func update(card: SwitcherModel.Card, frame: CGRect, selected: Bool, scale: CGFloat) {
        if self.frame != frame { self.frame = frame }
        let asks = card.asks != nil
        let titleText = card.title.isEmpty ? L("Untitled") : card.title
        let detailText = card.detail ?? ""
        let accessoryText = card.asks ?? card.accessory ?? ""
        if let prev = current {
            let contentSame = prev.title == titleText && prev.detail == detailText && prev.accessory == accessoryText
                && prev.icon === card.icon && prev.asks == asks && prev.size == frame.size && prev.scale == scale
            if contentSame {
                guard prev.selected != selected else { return }
                current?.selected = selected
                selection.isHidden = !selected && !asks
                return
            }
        }
        current = (titleText, detailText, accessoryText, card.icon, selected, asks, frame.size, scale)

        selection.frame = bounds
        // A row that asks "Close?", "Quit Zed?" is washed red, as an asking card is.
        selection.isHidden = !selected && !asks
        selection.backgroundColor = asks ? Self.redWash : Self.selectionBg
        selection.borderWidth = asks ? 1.5 : 0
        accessory.foregroundColor = asks ? Self.redColor : Self.detailFg
        let side: CGFloat = 24
        icon.frame = CGRect(x: 10, y: (frame.height - side) / 2, width: side, height: side)
        icon.contents = card.icon
        title.contentsScale = scale
        detail.contentsScale = scale
        accessory.contentsScale = scale
        let textY = (frame.height - 18) / 2
        let accessoryWidth = accessoryText.isEmpty ? 0 : Self.measuredDetailWidth(accessoryText)
        accessory.string = accessoryText
        accessory.frame = CGRect(x: frame.width - 12 - accessoryWidth, y: textY + 1, width: accessoryWidth, height: 18)
        let left = Self.left
        let right = Self.textEnd(rowWidth: frame.width, accessory: accessoryText)
        let titleWidth = min(Self.measuredTitleWidth(titleText), Self.titleLimit(textEnd: right, hasDetail: !detailText.isEmpty))
        title.string = titleText
        title.frame = CGRect(x: left, y: textY, width: titleWidth, height: 18)
        detail.string = detailText
        detail.frame = CGRect(x: left + titleWidth + 8, y: textY + 1, width: max(0, right - left - titleWidth - 8), height: 18)
    }
}
