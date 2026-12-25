import AppKit
import QuartzCore
import SegueCore

/// One workspace card: its layout map (app icons at the saved positions, frontmost on top),
/// its number, and its apps, or the window that tells it from a workspace with the same apps.
nonisolated final class WorkspaceCardLayer: CALayer {
    private static let redColor = NSColor.systemRed.cgColor
    private static let whiteColor = CGColor(gray: 1, alpha: 1)

    private let selection = CALayer()
    private let picture = CALayer()
    private var slotLayers: [SlotLayer] = []
    /// A red wash over the map while the card asks "Delete N?".
    private let deleteWash = CALayer()
    private let badge = CATextLayer()
    private let smallIcon = CALayer()
    private let title = CATextLayer()
    private let subtitle = CATextLayer()
    private var current: (number: Int, slots: [SwitcherModel.WorkspaceCard.Slot], asksDelete: Bool, titles: Int, telling: Int?,
                          selected: Bool, size: CGSize, scale: CGFloat)?

    override init() {
        super.init()
        selection.borderWidth = 2
        selection.cornerRadius = 12
        selection.isHidden = true
        addSublayer(selection)
        picture.backgroundColor = CGColor(gray: 0.1, alpha: 1)
        picture.cornerRadius = 8
        picture.masksToBounds = true
        addSublayer(picture)
        deleteWash.backgroundColor = NSColor.systemRed.withAlphaComponent(0.28).cgColor
        deleteWash.cornerRadius = 8
        deleteWash.isHidden = true
        addSublayer(deleteWash)
        badge.fontSize = 13
        badge.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        badge.foregroundColor = Self.whiteColor
        badge.backgroundColor = CGColor(gray: 0, alpha: 0.72)
        badge.borderColor = CGColor(gray: 1, alpha: 0.25)
        badge.borderWidth = 1
        badge.cornerRadius = 6
        badge.alignmentMode = .center
        addSublayer(badge)
        smallIcon.contentsGravity = .resizeAspect
        addSublayer(smallIcon)
        for (text, size, alpha) in [(title, CGFloat(12), CGFloat(1)), (subtitle, CGFloat(10.5), CGFloat(0.55))] {
            text.fontSize = size
            text.font = NSFont.systemFont(ofSize: size, weight: text === title ? .medium : .regular)
            text.foregroundColor = CGColor(gray: 1, alpha: alpha)
            text.truncationMode = .end
            text.isWrapped = false
            addSublayer(text)
        }
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func clearImages() {
        for slot in slotLayers { slot.clearImage() }
        current = nil
    }

    @MainActor
    func update(card: SwitcherModel.WorkspaceCard, telling: Int?, titles: MapTitles, frame: CGRect, selected: Bool, scale: CGFloat) {
        if self.frame != frame { self.frame = frame }
        let titlesVersion = titles.version(of: card.slots)
        if let prev = current,
           prev.number == card.number && prev.asksDelete == card.asksDelete && prev.titles == titlesVersion && prev.telling == telling
            && prev.size == frame.size && prev.scale == scale
            && SlotLayer.slotsEqual(prev.slots, card.slots) {
            guard prev.selected != selected else { return }
            current?.selected = selected
            if selected { selection.paintSelection(asks: card.asksDelete) }
            selection.isHidden = !selected
            return
        }
        current = (card.number, card.slots, card.asksDelete, titlesVersion, telling, selected, frame.size, scale)

        let labelHeight: CGFloat = 38
        let pictureFrame = CGRect(x: 0, y: 0, width: frame.width, height: frame.height - labelHeight)
        selection.frame = bounds.insetBy(dx: -SwitcherContentView.selectionOutset, dy: -SwitcherContentView.selectionOutset)
        if selected { selection.paintSelection(asks: card.asksDelete) }
        selection.isHidden = !selected
        picture.frame = pictureFrame
        deleteWash.frame = pictureFrame
        deleteWash.isHidden = !card.asksDelete

        badge.frame = CGRect(x: 8, y: 8, width: 22, height: 20)
        SlotLayer.draw(card.slots, in: picture, size: pictureFrame.size, gap: 3, badge: badge.frame, detail: false, titles: titles,
                       layers: &slotLayers, scale: scale)

        badge.contentsScale = scale
        badge.string = "\(card.number)"
        smallIcon.frame = CGRect(x: 0, y: pictureFrame.maxY + 7, width: 16, height: 16)
        let named = telling.map { card.slots[$0] }
        smallIcon.contents = (named ?? card.slots.first)?.icon
        title.contentsScale = scale
        subtitle.contentsScale = scale
        title.string = card.asksDelete ? L("Delete \(card.number)?") : L("Workspace \(card.number)")
        title.foregroundColor = card.asksDelete ? Self.redColor : Self.whiteColor
        title.frame = CGRect(x: 21, y: pictureFrame.maxY + 6, width: frame.width - 21, height: 16)
        let subtitleWidth = frame.width - 21
        subtitle.string = named.map { titles.label($0, width: subtitleWidth * MapTitles.fontSize / subtitle.fontSize) } ?? card.countedAppNames.joined(separator: " · ")
        subtitle.frame = CGRect(x: 21, y: pictureFrame.maxY + 22, width: subtitleWidth, height: 14)
    }
}

/// The dashed card after the workspaces: saves the windows you can see. Selected, it draws
/// the layout it will save, as a workspace card's map, and names the covered windows it
/// leaves out under it.
nonisolated final class SaveCardLayer: CALayer {
    private static let selectedStroke = CGColor(gray: 1, alpha: 0.8)
    private static let normalStroke = CGColor(gray: 1, alpha: 0.3)

    private let selection = CALayer()
    private let map = CALayer()
    private var slotLayers: [SlotLayer] = []
    private let dash = CAShapeLayer()
    private let plus = CATextLayer()
    private let apps = CATextLayer()
    private let title = CATextLayer()
    private let subtitle = CATextLayer()
    private var dashSize: CGSize = .zero
    private var current: (number: Int?, covered: [String], titles: Int, slots: [SwitcherModel.WorkspaceCard.Slot],
                          selected: Bool, size: CGSize, scale: CGFloat)?

    override init() {
        super.init()
        selection.borderWidth = 2
        selection.cornerRadius = 12
        selection.isHidden = true
        addSublayer(selection)
        map.cornerRadius = 7
        map.masksToBounds = true
        map.isHidden = true
        addSublayer(map)
        dash.fillColor = nil
        dash.lineWidth = 1.5
        dash.lineDashPattern = [6, 4]
        addSublayer(dash)
        let styles: [(CATextLayer, CGFloat, NSFont.Weight, CGFloat)] = [
            (plus, 28, .light, 0.6), (apps, 13, .medium, 1),
            (title, 12, .medium, 1), (subtitle, 10.5, .regular, 0.55),
        ]
        for (layer, size, weight, alpha) in styles {
            layer.fontSize = size
            layer.font = NSFont.systemFont(ofSize: size, weight: weight)
            layer.foregroundColor = CGColor(gray: 1, alpha: alpha)
            layer.truncationMode = .end
            addSublayer(layer)
        }
        for layer in [plus, apps] {
            layer.alignmentMode = .center
            layer.isWrapped = true
        }
        plus.string = "+"
        title.string = L("Save this screen")
        apps.string = L("No windows to save")
        subtitle.isWrapped = false
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func clearImages() {
        for slot in slotLayers { slot.clearImage() }
        current = nil
    }

    @MainActor
    func update(card: SwitcherModel.SaveCard, titles: MapTitles, frame: CGRect, selected: Bool, scale: CGFloat) {
        if self.frame != frame { self.frame = frame }
        let titlesVersion = titles.version(of: card.slots)
        if let prev = current,
           prev.number == card.number && prev.covered == card.covered && prev.titles == titlesVersion && prev.selected == selected
            && prev.size == frame.size && prev.scale == scale
            && SlotLayer.slotsEqual(prev.slots, card.slots) {
            return
        }
        current = (card.number, card.covered, titlesVersion, card.slots, selected, frame.size, scale)

        let picture = CGRect(x: 0, y: 0, width: frame.width, height: frame.height - 38).insetBy(dx: 1, dy: 1)
        selection.frame = bounds.insetBy(dx: -SwitcherContentView.selectionOutset, dy: -SwitcherContentView.selectionOutset)
        if selected { selection.paintSelection() }
        selection.isHidden = !selected
        if dashSize != picture.size {
            dashSize = picture.size
            dash.path = CGPath(roundedRect: picture, cornerWidth: 8, cornerHeight: 8, transform: nil)
        }
        dash.strokeColor = selected ? Self.selectedStroke : Self.normalStroke
        plus.contentsScale = scale
        apps.contentsScale = scale
        title.contentsScale = scale
        subtitle.contentsScale = scale

        // Selected: the layout it will take, or "No windows to save". Otherwise a plain "+".
        let lists = selected && card.number != nil
        let draws = lists && !card.slots.isEmpty
        plus.isHidden = lists
        map.isHidden = !draws
        map.frame = picture.insetBy(dx: 3, dy: 3)
        if draws {
            SlotLayer.draw(card.slots, in: map, size: map.bounds.size, gap: 2, detail: false, titles: titles, layers: &slotLayers, scale: scale)
        } else {
            for slot in slotLayers { slot.clearImage() }
        }
        apps.isHidden = !lists || draws
        plus.frame = CGRect(x: 0, y: picture.midY - 20, width: frame.width, height: 36)
        let inset: CGFloat = 12
        apps.frame = CGRect(x: inset, y: picture.midY - 9, width: frame.width - 2 * inset, height: 18)

        title.frame = CGRect(x: 4, y: picture.maxY + 7, width: frame.width - 4, height: 16)
        // One line, cut short when long: the covered apps it leaves out follow the number.
        let leftOut = lists && !card.covered.isEmpty
            ? " · " + L("leaves out \(card.covered.joined(separator: localizedNameSeparator))") : ""
        subtitle.string = card.number.map { L("Saves as workspace \($0)") + leftOut } ?? L("All 9 used: select one and press S")
        subtitle.frame = CGRect(x: 4, y: picture.maxY + 23, width: frame.width - 4, height: 14)
    }
}

/// The large preview (to try): the selected workspace's map at the
/// display's shape, with window images and names, or what the save card would save.
nonisolated final class WorkspacePreviewLayer: CALayer {
    nonisolated(unsafe) private static let headerFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    nonisolated(unsafe) private static let footFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    nonisolated(unsafe) private static let headerAttrs: [NSAttributedString.Key: Any] = [.font: headerFont]
    nonisolated(unsafe) private static let footAttrs: [NSAttributedString.Key: Any] = [.font: footFont]
    @MainActor private static var headerWidthCache: [String: CGFloat] = [:]
    @MainActor private static var footWidthCache: [String: CGFloat] = [:]
    private static let whiteColor = CGColor(gray: 1, alpha: 1)
    private static let redColor = NSColor.systemRed.cgColor

    @MainActor
    private static func measuredHeaderWidth(_ text: String) -> CGFloat {
        if let cached = headerWidthCache[text] { return cached }
        let w = (text as NSString).size(withAttributes: headerAttrs).width.rounded(.up)
        if headerWidthCache.count >= 64 { headerWidthCache.removeAll(keepingCapacity: true) }
        headerWidthCache[text] = w
        return w
    }

    @MainActor
    private static func measuredFootWidth(_ text: String) -> CGFloat {
        if let cached = footWidthCache[text] { return cached }
        let w = (text as NSString).size(withAttributes: footAttrs).width.rounded(.up)
        if footWidthCache.count >= 64 { footWidthCache.removeAll(keepingCapacity: true) }
        footWidthCache[text] = w
        return w
    }

    private let screen = CALayer()
    private var slotLayers: [SlotLayer] = []
    private let deleteWash = CALayer()
    private let header = CATextLayer()
    private let headerBackground = CALayer()
    private let dash = CAShapeLayer()
    private let saveText = CATextLayer()
    /// Under the save preview's map: the covered windows it leaves out.
    private let footBackground = CALayer()
    private let foot = CATextLayer()
    private var dashSize: CGSize = .zero
    private var current: (cardNumber: Int?, asksDelete: Bool, saveNumber: Int?, covered: [String], titles: Int,
                          slots: [SwitcherModel.WorkspaceCard.Slot], size: CGSize, scale: CGFloat)?

    override init() {
        super.init()
        screen.backgroundColor = CGColor(gray: 0.1, alpha: 1)
        screen.cornerRadius = 10
        screen.masksToBounds = true
        screen.borderColor = CGColor(gray: 1, alpha: 0.18)
        screen.borderWidth = 1
        addSublayer(screen)
        deleteWash.backgroundColor = NSColor.systemRed.withAlphaComponent(0.28).cgColor
        deleteWash.cornerRadius = 10
        addSublayer(deleteWash)
        headerBackground.backgroundColor = CGColor(gray: 0, alpha: 0.75)
        headerBackground.cornerRadius = 8
        addSublayer(headerBackground)
        header.fontSize = 13
        header.font = Self.headerFont
        header.foregroundColor = Self.whiteColor
        header.truncationMode = .end
        headerBackground.addSublayer(header)
        dash.fillColor = nil
        dash.lineWidth = 1.5
        dash.lineDashPattern = [6, 4]
        dash.strokeColor = CGColor(gray: 1, alpha: 0.5)
        addSublayer(dash)
        saveText.fontSize = 15
        saveText.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        saveText.foregroundColor = CGColor(gray: 1, alpha: 0.85)
        saveText.alignmentMode = .center
        saveText.isWrapped = true
        addSublayer(saveText)
        footBackground.backgroundColor = CGColor(gray: 0, alpha: 0.75)
        footBackground.cornerRadius = 8
        footBackground.isHidden = true
        addSublayer(footBackground)
        foot.fontSize = 12
        foot.font = Self.footFont
        foot.foregroundColor = CGColor(gray: 1, alpha: 0.8)
        foot.truncationMode = .end
        footBackground.addSublayer(foot)
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func clearImages() {
        for slot in slotLayers { slot.clearImage() }
        current = nil
    }

    @MainActor
    func update(card: SwitcherModel.WorkspaceCard?, save: SwitcherModel.SaveCard?, titles: MapTitles, frame: CGRect, scale: CGFloat) {
        if self.frame != frame { self.frame = frame }
        let slots = card?.slots ?? save?.slots ?? []
        let covered = save?.covered ?? []
        let asksDelete = card?.asksDelete ?? false
        let titlesVersion = titles.version(of: slots)
        if let prev = current,
           prev.cardNumber == card?.number && prev.asksDelete == asksDelete && prev.saveNumber == save?.number
            && prev.covered == covered && prev.titles == titlesVersion && prev.size == frame.size && prev.scale == scale
            && SlotLayer.slotsEqual(prev.slots, slots) {
            return
        }
        current = (card?.number, asksDelete, save?.number, covered, titlesVersion, slots, frame.size, scale)

        let bounds = CGRect(origin: .zero, size: frame.size)
        screen.frame = bounds
        header.contentsScale = scale
        saveText.contentsScale = scale

        let savesMap = card == nil && save?.number != nil && save?.slots.isEmpty == false
        let drawsMap = card != nil || savesMap
        screen.isHidden = !drawsMap
        foot.contentsScale = scale
        footBackground.isHidden = true
        dash.isHidden = drawsMap
        saveText.isHidden = drawsMap
        deleteWash.isHidden = card?.asksDelete != true
        deleteWash.frame = bounds
        if let card {
            header.string = card.asksDelete ? L("Delete \(card.number)?") : L("Workspace \(card.number)")
            header.foregroundColor = card.asksDelete ? Self.redColor : Self.whiteColor
        } else if let save, savesMap, let number = save.number {
            // The layout it will save, as the workspaces' maps show theirs.
            header.string = "＋  " + L("Save this screen as workspace \(number)")
            header.foregroundColor = Self.whiteColor
            if !save.covered.isEmpty {
                let text = L("Covered, left out: \(save.covered.joined(separator: localizedNameSeparator))")
                let width = min(bounds.width - 20, Self.measuredFootWidth(text) + 20)
                footBackground.isHidden = false
                footBackground.frame = CGRect(x: ((bounds.width - width) / 2).rounded(), y: bounds.height - 36, width: width, height: 26)
                foot.string = text
                foot.frame = CGRect(x: 10, y: 5, width: width - 20, height: 16)
            }
        } else if let save {
            for layer in slotLayers {
                layer.clearImage()
                layer.isHidden = true
            }
            if dashSize != bounds.size {
                dashSize = bounds.size
                dash.path = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerWidth: 10, cornerHeight: 10, transform: nil)
            }
            header.string = "＋  " + L("Save this screen")
            header.foregroundColor = Self.whiteColor
            var lines: [String] = []
            if let number = save.number {
                lines.append(L("No windows to save"))
                if !save.covered.isEmpty { lines.append(L("Covered, left out: \(save.covered.joined(separator: localizedNameSeparator))")) }
                lines.append(L("Saves as workspace \(number)"))
            } else {
                lines.append(L("All 9 used: select one and press S"))
            }
            saveText.string = lines.joined(separator: "\n")
            saveText.frame = CGRect(x: 24, y: bounds.midY - 34, width: bounds.width - 48, height: 70)
        }
        let headerText = header.string as? String ?? ""
        let headerWidth = Self.measuredHeaderWidth(headerText)
        headerBackground.frame = CGRect(x: 10, y: 10, width: min(bounds.width - 20, headerWidth + 20), height: 26)
        header.frame = CGRect(x: 10, y: 5, width: headerBackground.frame.width - 20, height: 17)
        if drawsMap {
            SlotLayer.draw(slots, in: screen, size: bounds.size, gap: 4, badge: headerBackground.frame, detail: true, titles: titles,
                           layers: &slotLayers, scale: scale)
        }
    }
}
