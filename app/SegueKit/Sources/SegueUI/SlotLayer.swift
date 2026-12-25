import AppKit
import QuartzCore
import SegueCore

/// One window in a layout map, at its saved position: the window's latest image where it's
/// open and captured, else its app icon; a dashed outline when no window is open for it (its
/// app opens one when the workspace comes back). In detail (the large
/// preview), a dark pill names the app and window; without an image, its title is under the icon.
nonisolated final class SlotLayer: CALayer {
    nonisolated(unsafe) private static let pillFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    nonisolated(unsafe) private static let pillAttrs: [NSAttributedString.Key: Any] = [.font: pillFont]
    @MainActor private static var pillWidthCache: [String: CGFloat] = [:]
    private static let blackBg = CGColor(gray: 0, alpha: 1)
    private static let openBg = CGColor(gray: 0.2, alpha: 1)
    private static let closedBg = CGColor(gray: 0.12, alpha: 0.9)
    private static let imageBorder = CGColor(gray: 1, alpha: 0.22)
    private static let openBorder = CGColor(gray: 1, alpha: 0.35)
    private static let dashColor = CGColor(gray: 1, alpha: 0.45)
    private static let pillBg = CGColor(gray: 0, alpha: 0.75)
    private static let whiteColor = CGColor(gray: 1, alpha: 1)
    private static let nameColor = CGColor(gray: 1, alpha: 0.9)
    private static let noteColor = CGColor(gray: 1, alpha: 0.6)

    private let image = CALayer()
    private let dash = CAShapeLayer()
    private let icon = CALayer()
    private let cornerIcon = CALayer()
    private let pill = CALayer()
    private let pillIcon = CALayer()
    private let pillText = CATextLayer()
    /// The window's title under its icon, when it has no image and no pill.
    private let nameText = CATextLayer()
    private let note = CATextLayer()
    private var dashSize: CGSize = .zero
    private var current: (size: CGSize, isOpen: Bool, image: CGImage?, icon: NSImage?, label: String, region: CGRect,
                          detail: Bool, scale: CGFloat)?

    override init() {
        super.init()
        cornerRadius = 4
        image.masksToBounds = true
        image.cornerRadius = 4
        image.contentsGravity = .resizeAspectFill
        image.minificationFilter = .trilinear
        addSublayer(image)
        dash.fillColor = nil
        dash.lineWidth = 1
        dash.lineDashPattern = [4, 3]
        dash.strokeColor = Self.dashColor
        addSublayer(dash)
        for layer in [icon, cornerIcon, pillIcon] { layer.contentsGravity = .resizeAspect }
        addSublayer(icon)
        addSublayer(cornerIcon)
        pill.backgroundColor = Self.pillBg
        pill.cornerRadius = 11
        addSublayer(pill)
        pill.addSublayer(pillIcon)
        for (text, color) in [(pillText, Self.whiteColor), (nameText, Self.nameColor), (note, Self.noteColor)] {
            text.fontSize = 11
            text.font = Self.pillFont
            text.foregroundColor = color
            text.truncationMode = .end
            text.isWrapped = false
        }
        pill.addSublayer(pillText)
        nameText.alignmentMode = .center
        addSublayer(nameText)
        note.alignmentMode = .center
        note.string = L("Opens when you switch")
        addSublayer(note)
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Releases any retained preview bitmap when hidden or when the panel closes.
    func clearImage() {
        if image.contents != nil || current?.image != nil {
            image.contents = nil
            current = nil
        }
    }

    static func slotsEqual(_ a: [SwitcherModel.WorkspaceCard.Slot], _ b: [SwitcherModel.WorkspaceCard.Slot]) -> Bool {
        guard a.count == b.count else { return false }
        for i in a.indices {
            let x = a[i], y = b[i]
            if x.unitFrame != y.unitFrame || x.appName != y.appName || x.title != y.title
                || x.isOpen != y.isOpen || x.icon !== y.icon || x.image !== y.image {
                return false
            }
        }
        return true
    }

    @MainActor
    private static func measuredPillWidth(_ text: String) -> CGFloat {
        if let cached = pillWidthCache[text] { return cached }
        let w = (text as NSString).size(withAttributes: pillAttrs).width.rounded(.up)
        if pillWidthCache.count >= 256 { pillWidthCache.removeAll(keepingCapacity: true) }
        pillWidthCache[text] = w
        return w
    }

    /// Draws `slots` (front to back) into `container` of `size`, back to front so the
    /// frontmost is on top, reusing `layers`. What identifies a window goes where the windows in
    /// front of it don't cover it, and clear of `badge`, which is drawn over the map.
    @MainActor
    static func draw(_ slots: [SwitcherModel.WorkspaceCard.Slot], in container: CALayer, size: CGSize, gap: CGFloat,
                     badge: CGRect = .null, detail: Bool, titles: MapTitles, layers: inout [SlotLayer], scale: CGFloat) {
        let rects = LayoutMap.rects(slots.map(\.unitFrame), in: size, gap: gap)
        let placed = zip(slots, rects).compactMap { slot, rect in rect.map { (slot, $0) } }
        let drawn = Array(zip(placed, LayoutMap.visibleParts(placed.map(\.1))).reversed())
        while layers.count < drawn.count {
            let layer = SlotLayer()
            container.addSublayer(layer)
            layers.append(layer)
        }
        for (i, layer) in layers.enumerated() {
            guard i < drawn.count else {
                layer.clearImage()
                layer.isHidden = true
                continue
            }
            layer.isHidden = false
            let ((slot, rect), visible) = drawn[i]
            layer.update(slot: slot, rect: rect, region: visible.offsetBy(dx: -rect.minX, dy: -rect.minY),
                         badge: badge.offsetBy(dx: -rect.minX, dy: -rect.minY), detail: detail, titles: titles, scale: scale)
        }
    }

    /// `region` is the part of the layer that shows, and `badge` what's drawn over it, both in
    /// its own coordinates.
    @MainActor
    func update(slot: SwitcherModel.WorkspaceCard.Slot, rect: CGRect, region visible: CGRect, badge: CGRect = .null, detail: Bool,
                titles: MapTitles, scale: CGFloat) {
        if frame != rect { frame = rect }
        let hasImage = slot.isOpen && slot.image != nil

        // The icon in the middle when there's no image, with the title under it unless a pill
        // names the window; in a corner over an image.
        var region = visible
        var side = min(detail ? 64 : 36, rect.width * 0.5, rect.height * 0.5, region.width - 4, region.height - 4)
        let centered = CGRect(x: region.midX - side / 2, y: region.midY - side / 2, width: side, height: side)
        let hidden = centered.intersection(badge)
        if !hasImage, !hidden.isEmpty, hidden.width * hidden.height > 0.2 * side * side {
            region = LayoutMap.clear(region, of: badge)
            side = min(side, region.width - 4, region.height - 4)
        }
        let showsPill = detail && slot.isOpen && region.height >= 40 && region.width >= 60
        let showsName = !hasImage && !showsPill && region.width >= 88 && region.height >= side + 26
        let prefix = showsPill && !slot.title.isEmpty && slot.title != slot.appName ? "\(slot.appName) · " : ""
        let label = showsPill ? prefix + titles.label(slot, width: region.width - 12 - 33 - Self.measuredPillWidth(prefix))
            : showsName ? titles.label(slot, width: region.width - 12) : ""
        if let prev = current,
           prev.size == rect.size && prev.isOpen == slot.isOpen && prev.image === slot.image
            && prev.icon === slot.icon && prev.label == label && prev.region == region
            && prev.detail == detail && prev.scale == scale {
            return
        }
        current = (rect.size, slot.isOpen, slot.image, slot.icon, label, region, detail, scale)

        let bounds = CGRect(origin: .zero, size: rect.size)
        backgroundColor = hasImage ? Self.blackBg : slot.isOpen ? Self.openBg : Self.closedBg
        borderColor = hasImage ? Self.imageBorder : Self.openBorder
        borderWidth = slot.isOpen ? 1 : 0
        image.frame = bounds
        image.isHidden = !hasImage
        image.contents = hasImage ? slot.image : nil
        dash.isHidden = slot.isOpen
        if !slot.isOpen && dashSize != rect.size {
            dashSize = rect.size
            dash.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 4, cornerHeight: 4, transform: nil)
        }

        icon.isHidden = hasImage || side < 6
        icon.contents = slot.icon
        icon.opacity = slot.isOpen ? 1 : 0.6
        let nameHeight: CGFloat = showsName ? 21 : 0
        let showsNote = detail && !slot.isOpen && region.height > side + nameHeight + 40 && region.width >= 72
        let stack = side + nameHeight + (showsNote ? 20 : 0)
        icon.frame = CGRect(x: region.midX - side / 2, y: region.midY - stack / 2, width: side, height: side)
        nameText.isHidden = !showsName
        if showsName {
            nameText.contentsScale = scale
            nameText.string = label
            nameText.frame = CGRect(x: region.minX + 4, y: icon.frame.maxY + 6, width: region.width - 8, height: 15)
        }
        note.isHidden = !showsNote
        if showsNote {
            note.contentsScale = scale
            note.frame = CGRect(x: region.minX + 4, y: icon.frame.maxY + nameHeight + 5, width: region.width - 8, height: 15)
        }

        let corner: CGFloat = 14
        let showCorner = !detail && hasImage && min(rect.width, rect.height) >= 3 * corner && min(region.width, region.height) >= corner + 8
        cornerIcon.isHidden = !showCorner
        if showCorner {
            cornerIcon.contents = slot.icon
            cornerIcon.frame = CGRect(x: region.minX + 4, y: region.maxY - corner - 4, width: corner, height: corner)
        }

        // The pill: icon and "App · Title", at the bottom left, as wide as its text.
        pill.isHidden = !showsPill
        guard showsPill else { return }
        let pillWidth = min(region.width - 12, 8 + 14 + 5 + Self.measuredPillWidth(label) + 10)
        pill.frame = CGRect(x: region.minX + 6, y: region.maxY - 22 - 6, width: pillWidth, height: 22)
        pillIcon.contents = slot.icon
        pillIcon.frame = CGRect(x: 6, y: 4, width: 14, height: 14)
        pillText.contentsScale = scale
        pillText.string = label
        pillText.frame = CGRect(x: 25, y: 4, width: max(0, pillWidth - 25 - 8), height: 15)
    }
}

/// The windows' titles on the maps drawn together, shortened so an app's windows can be told
/// apart, as on ⌘ Tab's cards.
@MainActor
final class MapTitles {
    /// The size the labels are measured at, the maps' own; a smaller font has more room.
    static let fontSize: CGFloat = 11
    private static let advance = CharacterWidths(.systemFont(ofSize: fontSize, weight: .medium))
    private struct Window: Hashable { var title: String, app: String }

    /// One app's titles, and its labels by width, kept while the titles stay the same.
    private struct App {
        var titles: Set<String>
        /// Goes up when any title changed, since that can change the others' labels.
        var version: Int
        var labels: [Int: [String: String]] = [:]
    }

    private var workspaces: [[Window]] = []
    private var apps: [String: App] = [:]
    /// Titles without their app's name.
    private var cleaned: [Window: String] = [:]
    private var telling: [Int?] = []

    /// Takes the windows of every map drawn: the workspaces', then `others`.
    func update(_ slots: [[SwitcherModel.WorkspaceCard.Slot]], others: [SwitcherModel.WorkspaceCard.Slot] = []) {
        let all = (slots + [others]).map { $0.map { Window(title: $0.title, app: $0.appName) } }
        guard all != workspaces else { return }
        workspaces = all
        let windows = Set(all.joined())
        let known = cleaned
        cleaned = Dictionary(uniqueKeysWithValues: windows.map {
            ($0, known[$0] ?? WindowTitle.withoutAppName($0.title, appName: $0.app))
        })
        for (app, peers) in Dictionary(grouping: windows, by: \.app) {
            let titles = Set(peers.compactMap { cleaned[$0] })
            if apps[app]?.titles != titles { apps[app] = App(titles: titles, version: (apps[app]?.version ?? 0) + 1) }
        }
        telling = LayoutMap.tellingWindows(slots.map { $0.map { ($0.title, $0.appName) } })
    }

    /// Changes when any label of `slots` may have.
    func version(of slots: [SwitcherModel.WorkspaceCard.Slot]) -> Int {
        slots.reduce(0) { $0 + (apps[$1.appName]?.version ?? 0) }
    }

    /// The slot that tells the workspace at `index` from another with the same apps.
    func tellingSlot(_ index: Int) -> Int? { telling.indices.contains(index) ? telling[index] : nil }

    /// `slot`'s title for `width` points of text, or its app's name without one. One that's
    /// still too long is cut at its end.
    func label(_ slot: SwitcherModel.WorkspaceCard.Slot, width: CGFloat) -> String {
        guard !slot.title.isEmpty else { return slot.appName }
        let title = cleaned[Window(title: slot.title, app: slot.appName)] ?? slot.title
        guard let app = apps[slot.appName], app.titles.count > 1 else { return title }
        // Steps of 4 points, so windows of nearly the same size share their labels.
        let step = Int(width / 4)
        if let labels = app.labels[step] { return labels[title] ?? title }
        let titles = app.titles.sorted()
        let distinct = WindowTitle.distinctLabels(titles.map { ($0, slot.appName) }, width: CGFloat(step * 4), cut: .end,
                                                  advance: Self.advance.callAsFunction)
        let labels = Dictionary(uniqueKeysWithValues: distinct.map { (titles[$0], $1) })
        if app.labels.count >= 64 { apps[slot.appName]?.labels.removeAll(keepingCapacity: true) }
        apps[slot.appName]?.labels[step] = labels
        return labels[title] ?? title
    }
}
