import AppKit
import QuartzCore
import SegueCore

/// The switcher's content: a dark rounded panel, centered on the display,
/// holding a grid of cards, most recently used first. In window mode each card shows the
/// window's picture, or its app icon when there's no picture yet or no Screen Recording, with
/// the title and app name underneath. In workspace mode each card shows the workspace's layout
/// map, with the windows' latest images where they're open, and its number; a dashed card at
/// the end saves the windows you can see. With the large preview, a big map of the selected
/// workspace sits above smaller cards.
public final class SwitcherContentView: NSView {
    var onChoose: ((Int) -> Void)?

    /// Space for the search bar, at the top. The field itself is added in `searchField`.
    static let searchBarHeight: CGFloat = 40
    private let padding: CGFloat = 20
    private let topGap: CGFloat = 14
    private let footerHeight: CGFloat = 30
    /// How far a selected card's highlight reaches past the card on every side.
    nonisolated static let selectionOutset: CGFloat = 6
    /// Under the grid: a selected card's highlight, a gap, the hints and a margin, so the
    /// highlight never touches the hints (it did with the launcher's 30).
    static let gridFooterHeight: CGFloat = selectionOutset + 8 + 20 + 8
    /// Above the grid when it's the first thing in the panel: a selected card's highlight sits
    /// as far from the top edge as from the sides (`padding` less the outset).
    static let gridTopGap: CGFloat = 20

    /// The space above the grid, and the chrome around it, for the grid's own layout.
    static func gridChrome(showsSearchBar: Bool, large: Bool) -> (top: CGFloat, total: CGFloat) {
        let top = showsSearchBar || large ? 14 : gridTopGap
        return (top, top + (showsSearchBar ? searchBarHeight + 10 : 0) + gridFooterHeight)
    }

    /// Whether the panel sits on Liquid Glass (the window controller puts it there), so the
    /// panel's own fill is a dark wash that keeps white text readable on any background,
    /// instead of solid black. Off while Reduce Transparency or Increase Contrast is on.
    var usesGlass = false
    /// The panel's corner radius, for the glass behind it.
    private(set) var cornerRadius: CGFloat = 24

    private let shape = CAShapeLayer()
    private let gridLayer = CALayer()
    private let footer = HintBarLayer()
    private let selectedTitle = CATextLayer()
    private var windowLabels: [Int: (title: String, detail: String)] = [:]
    /// Long titles that would look the same shortened in the middle, by card, and the title
    /// width their labels are for.
    private var distinctTitles: (labels: [Int: String], width: CGFloat)?
    private var cards: [WindowID: CardLayer] = [:]
    private var cardPool: [CardLayer] = []
    private static let cardPoolLimit = 60
    private var workspaceCards: [Int: WorkspaceCardLayer] = [:]
    private let saveCard = SaveCardLayer()
    private let preview = WorkspacePreviewLayer()
    private let mapTitles = MapTitles()
    private var visibleFrames: [(index: Int, frame: CGRect)] = []
    private var model = SwitcherModel()
    /// The mode and column count of the grid last laid out, so ▲ ▼ move by the row on screen.
    public private(set) var drawnColumns: (mode: SwitcherModel.Mode, columns: Int)?
    private var announcedID: WindowID?
    private(set) var searchBarFrame: CGRect = .zero
    let searchField = SearchField()
    private let searchBackground = CALayer()
    /// The magnifying glass: a grey fill showing through the symbol's shape.
    private let searchIcon = CALayer()
    private let searchIconShape = CALayer()
    /// The launcher's list: rows by ID, and the group headers.
    private let listLayer = CALayer()
    private var rows: [WindowID: RowLayer] = [:]
    private var rowPool: [RowLayer] = []
    private static let rowPoolLimit = 24
    private var headers: [CATextLayer] = []
    private var headerStates: [(title: String, frame: CGRect, scale: CGFloat)] = []
    /// How far the list is scrolled from its top, when it's taller than its viewport.
    private var listOffset: CGFloat = 0
    /// The list last drawn, so the scroll wheel can redraw it at another offset.
    private var drawnList: (list: PlacedRows, frame: CGRect, selectedIndex: Int?, scale: CGFloat)?
    /// A thin bar beside a list that scrolls, showing where in it you are.
    private let scrollIndicator = CALayer()
    /// Fades the list's top or bottom edge where more rows continue past it.
    private let listFade = CAGradientLayer()
    private var lastFadeState: (size: CGSize, topFade: Bool, bottomFade: Bool)?
    /// What VoiceOver last heard in a list mode (launcher, composer, or snap assist).
    private var announcedList: String?
    /// The line over the composer's or snap assist's search.
    private let composerTitle = CATextLayer()
    private var lastShape: (width: CGFloat, height: CGFloat, radius: CGFloat)?
    private var lastUsesGlass: Bool?
    private var lastMode: SwitcherModel.Mode?
    private var lastSearchBar: (bar: CGRect?, scale: CGFloat)?
    private var lastComposerTitle: (text: String?, frame: CGRect, scale: CGFloat)?
    private static let glassFillColor = CGColor(gray: 0, alpha: 0.5)
    private static let solidFillColor = CGColor(gray: 0, alpha: 1)
    private static let glassSearchBg = CGColor(gray: 1, alpha: 0.1)
    private static let solidSearchBg = CGColor(gray: 0.16, alpha: 1)
    private static let fadeOpaque = CGColor(gray: 0, alpha: 1)
    private static let fadeClear = CGColor(gray: 0, alpha: 0)

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        shape.fillColor = CGColor(gray: 0, alpha: 1)
        layer?.addSublayer(shape)
        layer?.addSublayer(gridLayer)
        listLayer.isHidden = true
        listLayer.masksToBounds = true
        layer?.addSublayer(listLayer)
        scrollIndicator.backgroundColor = CGColor(gray: 1, alpha: 0.25)
        scrollIndicator.cornerRadius = 1.5
        scrollIndicator.isHidden = true
        layer?.addSublayer(scrollIndicator)
        saveCard.isHidden = true
        gridLayer.addSublayer(saveCard)
        preview.isHidden = true
        layer?.addSublayer(preview)
        layer?.addSublayer(footer)
        selectedTitle.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        selectedTitle.fontSize = 14
        selectedTitle.alignmentMode = .center
        selectedTitle.truncationMode = .middle
        selectedTitle.foregroundColor = CGColor(gray: 1, alpha: 0.95)
        layer?.addSublayer(selectedTitle)
        composerTitle.fontSize = 13
        composerTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        composerTitle.foregroundColor = CGColor(gray: 1, alpha: 0.9)
        composerTitle.truncationMode = .end
        composerTitle.isHidden = true
        layer?.addSublayer(composerTitle)
        searchBackground.backgroundColor = CGColor(gray: 0.16, alpha: 1)
        searchBackground.cornerRadius = 12
        searchBackground.isHidden = true
        layer?.addSublayer(searchBackground)
        searchIcon.backgroundColor = CGColor(gray: 1, alpha: 0.5)
        searchIconShape.contents = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        searchIconShape.contentsGravity = .resizeAspect
        searchIcon.mask = searchIconShape
        searchBackground.addSublayer(searchIcon)
        // The field stays in the view, transparent, while the bar is hidden,
        // so it can already have the keyboard when typing starts.
        addSubview(searchField)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(L("Segue window switcher"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }

    /// Releases retained preview bitmaps and resets VoiceOver deduplication when hidden.
    func didHide() {
        announcedID = nil
        announcedList = nil
        listOffset = 0
        // Cards keep their images while hidden: the preview cache holds them anyway, and an
        // unchanged card isn't redrawn on the next show (the show latency budget).
    }

    /// A text layer drawing `query` in `searchField`'s place for offscreen PNG renders,
    /// where `CALayer.render(in:)` does not render AppKit's text field view.
    func makeRenderedQueryLayer(query: String, showsSearchBar: Bool, scale: CGFloat) -> CATextLayer? {
        guard !query.isEmpty, showsSearchBar else { return nil }
        let text = CATextLayer()
        text.string = query
        text.font = searchField.font
        text.fontSize = searchField.font?.pointSize ?? 15
        text.foregroundColor = CGColor(gray: 1, alpha: 1)
        text.contentsScale = scale
        text.frame = searchField.frame.offsetBy(dx: 2, dy: 1)
        return text
    }

    private func updateShape(width: CGFloat, height: CGFloat, radius: CGFloat) {
        if let last = lastShape, last.width == width, last.height == height, last.radius == radius { return }
        lastShape = (width, height, radius)
        shape.path = CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height),
                            cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// Lays out for `model` and returns the panel frame in global coordinates.
    public func layout(model: SwitcherModel, visible: CGRect, scale: CGFloat) -> CGRect {
        // Moving the selection or refreshing thumbnails leaves the title groups intact.
        if model.mode == .windows && (self.model.mode != .windows || !model.cards.elementsEqual(self.model.cards, by: {
            $0.title == $1.title && $0.appName == $1.appName
        })) {
            windowLabels = WindowTitle.switcherLabels(model.cards.map { ($0.title, $0.appName) })
            distinctTitles = nil
        }
        self.model = model
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let launcher = model.mode == .launcher
        let palette = model.mode == .composer || model.mode == .assist || model.mode == .choose
        selectedTitle.isHidden = model.mode != .windows || model.selected == nil
        if lastUsesGlass != usesGlass || lastMode != model.mode {
            lastUsesGlass = usesGlass
            shape.fillColor = model.mode == .windows
                ? CGColor(srgbRed: 0.075, green: 0.08, blue: 0.09, alpha: usesGlass ? 0.84 : 1)
                : (usesGlass ? Self.glassFillColor : Self.solidFillColor)
            searchBackground.backgroundColor = usesGlass ? Self.glassSearchBg : Self.solidSearchBg
        }
        cornerRadius = launcher || palette ? 18 : 24
        if lastMode != model.mode {
            lastMode = model.mode
            let name = switch model.mode {
            case .launcher: L("Segue launcher")
            case .workspaces: L("Segue workspace switcher")
            case .windows: L("Segue window switcher")
            case .composer: L("Segue workspace composer")
            case .assist: L("Segue snap assist")
            case .choose: L("Segue window chooser")
            }
            setAccessibilityLabel(name)
            searchField.setPlaceholder(model.mode == .choose ? L("Search these windows")
                : palette ? L("Search windows and apps") : L("Search windows, apps and tabs"))
        }
        listLayer.isHidden = !launcher && !palette
        if !launcher && !palette { scrollIndicator.isHidden = true; drawnList = nil }
        gridLayer.isHidden = launcher || palette
        if !launcher && !palette { announcedList = nil }
        composerTitle.isHidden = !palette
        if palette { return layoutPalette(model: model, visible: visible, scale: scale) }
        if launcher { return layoutLauncher(model: model, visible: visible, scale: scale) }

        let searchHeight = model.showsSearchBar ? Self.searchBarHeight + 10 : 0
        let showsWorkspaces = model.mode == .workspaces
        let large = model.largePreview != nil
        let previewSize = model.largePreview.map { Self.largePreviewSize(visible: visible, size: $0) } ?? .zero
        let previewBlock = large ? previewSize.height + Self.previewGap : 0
        let gridChrome = Self.gridChrome(showsSearchBar: model.showsSearchBar, large: large)
        let chrome = gridChrome.total + previewBlock
        let grid = Self.grid(count: Self.cardCount(model), visible: visible, showsSearchBar: model.showsSearchBar,
                             largePreview: model.largePreview)
        drawnColumns = (model.mode, grid.columns)
        let firstRow = grid.firstVisibleRow(selected: model.selectedIndex)
        let isEmpty = !showsWorkspaces && model.cards.isEmpty

        let width = max(max(grid.size.width, previewSize.width) + 2 * padding, 420)
        let gridHeight = isEmpty ? 60 : grid.size.height
        // Use part of the grid's 80 pt screen margin so the keyboard grid stays identical.
        let height = chrome + gridHeight + (showsWorkspaces || isEmpty ? 0 : 24)
        if !selectedTitle.isHidden, let selected = model.selected {
            let text = selected.title.isEmpty ? selected.appName : selected.title
            if selectedTitle.string as? String != text { selectedTitle.string = text }
            selectedTitle.contentsScale = scale
            selectedTitle.frame = CGRect(x: padding, y: height - Self.gridFooterHeight - 14, width: width - 2 * padding, height: 20)
        }
        let newFrame = CGRect(x: 0, y: 0, width: width, height: height)
        if frame != newFrame { frame = newFrame }

        updateShape(width: width, height: height, radius: 24)

        placeSearchBar(model.showsSearchBar
            ? CGRect(x: padding, y: topGap - 4, width: width - 2 * padding, height: Self.searchBarHeight)
            : nil, scale: scale)
        let gridOrigin = CGPoint(x: ((width - grid.size.width) / 2).rounded(), y: gridChrome.top + searchHeight + previewBlock)
        let gridFrame = CGRect(origin: gridOrigin, size: grid.size)
        if gridLayer.frame != gridFrame { gridLayer.frame = gridFrame }

        if showsWorkspaces { mapTitles.update(model.workspaces.map(\.slots), others: model.saveCard.slots) }

        // The large preview: the selected workspace, or what the save card would save.
        preview.isHidden = !large
        var previewHit: (index: Int, frame: CGRect)?
        if large {
            let previewFrame = CGRect(x: ((width - previewSize.width) / 2).rounded(), y: topGap + searchHeight,
                                      width: previewSize.width, height: previewSize.height)
            let index = model.selectedIndex ?? 0
            let card = model.workspaces.indices.contains(index) ? model.workspaces[index] : nil
            preview.update(card: card, save: card == nil ? model.saveCard : nil, titles: mapTitles, frame: previewFrame, scale: scale)
            previewHit = (index, previewFrame)
        } else {
            preview.clearImages()
        }

        // Cards: reuse layers by window or workspace, pool unused ones instead of reallocating.
        var used = Set<WindowID>()
        var usedWorkspaces = Set<Int>()
        visibleFrames = []
        saveCard.isHidden = true
        if showsWorkspaces {
            for (index, card) in model.workspaces.enumerated() {
                guard let cardFrame = grid.frame(of: index, firstRow: firstRow) else { continue }
                let layer = workspaceCards[card.number] ?? {
                    let layer = WorkspaceCardLayer()
                    workspaceCards[card.number] = layer
                    gridLayer.addSublayer(layer)
                    return layer
                }()
                layer.isHidden = false
                layer.update(card: card, telling: mapTitles.tellingSlot(index), titles: mapTitles, frame: cardFrame,
                             selected: index == model.selectedIndex, scale: scale)
                usedWorkspaces.insert(card.number)
                visibleFrames.append((index, cardFrame.offsetBy(dx: gridOrigin.x, dy: gridOrigin.y)))
            }
            if let saveFrame = grid.frame(of: model.workspaces.count, firstRow: firstRow) {
                saveCard.isHidden = false
                let selected = model.selectedIndex == model.workspaces.count
                saveCard.update(card: model.saveCard, titles: mapTitles, frame: saveFrame, selected: selected, scale: scale)
                visibleFrames.append((model.workspaces.count, saveFrame.offsetBy(dx: gridOrigin.x, dy: gridOrigin.y)))
            } else {
                saveCard.clearImages()
            }
            // Clicking the large preview chooses the selected card.
            if let previewHit { visibleFrames.append(previewHit) }
        } else {
            saveCard.clearImages()
        }
        for (number, layer) in workspaceCards where !usedWorkspaces.contains(number) {
            layer.clearImages()
            layer.isHidden = true
        }
        if !showsWorkspaces {
            // One width for every card, so the same title is shortened the same way everywhere.
            let titleWidth = CardLayer.titleWidth(cardWidth: grid.cardSize.width, hasImage: model.cards.contains { $0.image != nil })
            if distinctTitles?.width != titleWidth {
                let titles = model.cards.enumerated().map { (windowLabels[$0]?.title ?? $1.title, $1.appName) }
                distinctTitles = (WindowTitle.distinctLabels(titles, width: titleWidth, advance: CardLayer.titleAdvance.callAsFunction), titleWidth)
            }
        }
        for (index, card) in (showsWorkspaces ? [] : model.cards).enumerated() {
            guard let cardFrame = grid.frame(of: index, firstRow: firstRow) else { continue }
            let layer = cards[card.id] ?? {
                let layer: CardLayer
                if let reused = cardPool.popLast() {
                    layer = reused
                } else {
                    layer = CardLayer()
                    gridLayer.addSublayer(layer)
                }
                cards[card.id] = layer
                return layer
            }()
            layer.isHidden = false
            var display = card
            if let label = windowLabels[index], card.asks == nil {
                display.title = label.title
                display.detail = label.detail
            }
            if let label = distinctTitles?.labels[index], card.asks == nil { display.title = label }
            layer.update(card: display, frame: cardFrame, selected: index == model.selectedIndex, scale: scale)
            used.insert(card.id)
            visibleFrames.append((index, cardFrame.offsetBy(dx: gridOrigin.x, dy: gridOrigin.y)))
        }
        if cards.count > used.count {
            for (id, layer) in cards where !used.contains(id) {
                layer.clearImage()
                cards[id] = nil
                if cardPool.count < Self.cardPoolLimit {
                    layer.isHidden = true
                    cardPool.append(layer)
                } else {
                    layer.removeFromSuperlayer()
                }
            }
        }

        var hints = model.hints
        if isEmpty { hints = [.note(model.isSearching ? L("No matching windows") : L("No windows"))] }
        if grid.isPaged {
            let total = Self.cardCount(model)
            let shown = min(total, grid.visibleRows * grid.columns)
            hints.append(.note(L("\(shown) of \(total) shown")))
        }
        footer.update(hints: hints, frame: isEmpty
            ? CGRect(x: padding, y: gridOrigin.y + 20, width: width - 2 * padding, height: 20)
            : CGRect(x: padding, y: height - Self.gridFooterHeight + Self.selectionOutset + 8, width: width - 2 * padding, height: 20),
            scale: scale)

        announceSelection()
        // Centered in the visible area; the panel keeps its top edge while open (OverlayPanel).
        return CGRect(x: (visible.midX - width / 2).rounded(), y: (visible.midY + height / 2).rounded() - height,
                      width: width, height: height)
    }

    static let launcherRowHeight: CGFloat = 38
    static let launcherHeaderHeight: CGFloat = 26
    /// The tallest a list grows before it scrolls: about ten rows under two headers.
    static let maxListHeight: CGFloat = 10 * launcherRowHeight + 2 * launcherHeaderHeight

    /// The launcher: the search bar over a list, each group under its header, a third
    /// of the way down the display. Empty until you type.
    private func layoutLauncher(model: SwitcherModel, visible: CGRect, scale: CGFloat) -> CGRect {
        preview.isHidden = true
        preview.clearImages()
        saveCard.isHidden = true
        saveCard.clearImages()
        let inset: CGFloat = 12
        let width = min(720, visible.width - 80).rounded()
        let listTop = topGap + Self.searchBarHeight + 8
        // Every row, in a viewport about ten rows tall that scrolls, with room left on the display.
        let room = visible.height * 0.75 - listTop - footerHeight
        let list = Self.placeRows(model.cards, width: width - 2 * inset)
        let isEmpty = model.cards.isEmpty
        let viewport = Self.viewportHeight(list, room: room)
        let listHeight = isEmpty ? 0 : viewport + 6
        let height = listTop + listHeight + footerHeight
        let newFrame = CGRect(x: 0, y: 0, width: width, height: height)
        if frame != newFrame { frame = newFrame }
        updateShape(width: width, height: height, radius: 18)

        placeSearchBar(CGRect(x: inset, y: topGap - 4, width: width - 2 * inset, height: Self.searchBarHeight), scale: scale)
        drawRows(list, in: CGRect(x: inset, y: listTop, width: width - 2 * inset, height: isEmpty ? 0 : viewport),
                 selectedIndex: model.selectedIndex, scale: scale)

        var hints = model.hints
        if isEmpty && model.isSearching { hints = [.note(L("No matches")), .init("esc", L("clear"))] }
        footer.update(hints: hints, frame: CGRect(x: inset, y: height - footerHeight + 4, width: width - 2 * inset, height: 20),
                      scale: scale)

        announceListSelection()
        // A third of the way down; the panel keeps its top edge while open (OverlayPanel).
        let top = (visible.maxY - visible.height / 4).rounded()
        return CGRect(x: (visible.midX - width / 2).rounded(), y: top - height, width: width, height: height)
    }

    /// Where a list's rows and group headers go, from the top of the list, all of them.
    struct PlacedRows {
        var rows: [(index: Int, card: SwitcherModel.Card, frame: CGRect)] = []
        var headers: [(title: String, y: CGFloat)] = []

        /// What has to show for the row at `index` to be seen: the row, and its group's
        /// header when it's the first row under one.
        func revealRange(of index: Int) -> ClosedRange<CGFloat>? {
            guard let row = rows.first(where: { $0.index == index }) else { return nil }
            let headed = headers.contains { $0.y + SwitcherContentView.launcherHeaderHeight == row.frame.minY }
            return (row.frame.minY - (headed ? SwitcherContentView.launcherHeaderHeight : 0))...row.frame.maxY
        }
        var height: CGFloat = 0
    }

    static func placeRows(_ cards: [SwitcherModel.Card], width: CGFloat) -> PlacedRows {
        var placed = PlacedRows()
        var y: CGFloat = 0
        var lastSection: String?
        for (index, card) in cards.enumerated() {
            let header = card.section != nil && card.section != lastSection
            if header, let section = card.section {
                placed.headers.append((section, y))
                y += launcherHeaderHeight
            }
            lastSection = card.section
            placed.rows.append((index, card, CGRect(x: 0, y: y, width: width, height: launcherRowHeight)))
            y += launcherRowHeight
        }
        placed.height = y
        return placed
    }

    /// How tall a list's viewport is: the whole list, up to `maxListHeight` and `room`, and
    /// at least a header and a row.
    static func viewportHeight(_ list: PlacedRows, room: CGFloat) -> CGFloat {
        min(list.height, max(min(maxListHeight, room), launcherHeaderHeight + launcherRowHeight))
    }

    /// Draws placed rows and their headers in the list's viewport at `frame`, scrolled to show
    /// the selected row unless `revealSelection` is false (the scroll wheel moved it), reusing
    /// row layers by ID and making the rows that show clickable.
    private func drawRows(_ list: PlacedRows, in frame: CGRect, selectedIndex: Int?, scale: CGFloat,
                          revealSelection: Bool = true) {
        if listLayer.frame != frame { listLayer.frame = frame }
        visibleFrames = []
        drawnList = (list, frame, selectedIndex, scale)
        listOffset = ListScroll.offset(listOffset, revealing: revealSelection ? selectedIndex.flatMap(list.revealRange) : nil,
                                       viewport: frame.height, content: list.height)
        let shown = listOffset...(listOffset + frame.height)
        let scrolls = list.height > frame.height + 0.5
        if scrollIndicator.isHidden != !scrolls { scrollIndicator.isHidden = !scrolls }
        let wantMask: CALayer? = scrolls ? listFade : nil
        if listLayer.mask !== wantMask { listLayer.mask = wantMask }
        if scrolls {
            let barHeight = max(24, frame.height * frame.height / list.height)
            let barY = frame.minY + (frame.height - barHeight) * listOffset / (list.height - frame.height)
            let barFrame = CGRect(x: frame.maxX + 4, y: barY, width: 3, height: barHeight)
            if scrollIndicator.frame != barFrame { scrollIndicator.frame = barFrame }
            let topFade = listOffset > 0.5
            let bottomFade = listOffset < list.height - frame.height - 0.5
            let fadeUnchanged = lastFadeState.map {
                $0.size == frame.size && $0.topFade == topFade && $0.bottomFade == bottomFade
            } ?? false
            if !fadeUnchanged {
                lastFadeState = (frame.size, topFade, bottomFade)
                let fade = min(20 / frame.height, 0.5)
                listFade.frame = CGRect(origin: .zero, size: frame.size)
                listFade.colors = [topFade ? Self.fadeClear : Self.fadeOpaque, Self.fadeOpaque, Self.fadeOpaque,
                                   bottomFade ? Self.fadeClear : Self.fadeOpaque]
                listFade.locations = [0, NSNumber(value: Double(fade)), NSNumber(value: Double(1 - fade)), 1]
            }
        }
        while headers.count < list.headers.count {
            let header = CATextLayer()
            header.fontSize = 11
            header.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            header.foregroundColor = CGColor(gray: 1, alpha: 0.45)
            listLayer.addSublayer(header)
            headers.append(header)
            headerStates.append(("", .zero, 0))
        }
        for (i, header) in headers.enumerated() {
            let y = i < list.headers.count ? list.headers[i].y : 0
            let hidden = i >= list.headers.count || !shown.overlaps(y...(y + Self.launcherHeaderHeight))
            if header.isHidden != hidden { header.isHidden = hidden }
            guard !hidden else { continue }
            let title = list.headers[i].title
            let headerFrame = CGRect(x: 10, y: y + 9 - listOffset, width: frame.width - 20, height: 15)
            let prev = headerStates[i]
            if prev.scale != scale { header.contentsScale = scale }
            if prev.title != title { header.string = title }
            if prev.frame != headerFrame { header.frame = headerFrame }
            headerStates[i] = (title, headerFrame, scale)
        }
        // One width for every row, so the same title is shortened the same way everywhere.
        let titleRoom = list.rows.map { RowLayer.titleRoom($0.card, rowWidth: $0.frame.width) }.min() ?? 0
        let distinct = WindowTitle.distinctLabels(list.rows.map { ($0.card.title, $0.card.appName) }, width: titleRoom, cut: .end,
                                                  advance: RowLayer.titleAdvance.callAsFunction)
        var used = Set<WindowID>()
        used.reserveCapacity(14)
        // Layers only for the rows that show, so a long list costs no more than a short one.
        for (i, place) in list.rows.enumerated() where shown.overlaps(place.frame.minY...place.frame.maxY) {
            var card = place.card
            if let label = distinct[i] { card.title = label }
            let frameInView = place.frame.offsetBy(dx: 0, dy: -listOffset)
            let row = rows[place.card.id] ?? {
                let row: RowLayer
                if let reused = rowPool.popLast() {
                    row = reused
                } else {
                    row = RowLayer()
                    listLayer.addSublayer(row)
                }
                rows[place.card.id] = row
                return row
            }()
            if row.isHidden { row.isHidden = false }
            row.update(card: card, frame: frameInView, selected: place.index == selectedIndex, scale: scale)
            used.insert(place.card.id)
            let hit = frameInView.offsetBy(dx: frame.minX, dy: frame.minY).intersection(frame)
            if !hit.isEmpty { visibleFrames.append((place.index, hit)) }
        }
        if rows.count > used.count {
            for (id, row) in rows where !used.contains(id) {
                row.clearContents()
                rows[id] = nil
                if rowPool.count < Self.rowPoolLimit {
                    row.isHidden = true
                    rowPool.append(row)
                } else {
                    row.removeFromSuperlayer()
                }
            }
        }
    }

    /// Shows the search bar at `bar`; nil keeps the field in the view, transparent, so it
    /// still has the keyboard.
    private func placeSearchBar(_ bar: CGRect?, scale: CGFloat) {
        if let last = lastSearchBar, last.bar == bar, last.scale == scale { return }
        lastSearchBar = (bar, scale)
        searchBackground.isHidden = bar == nil
        guard let bar else {
            searchBarFrame = .zero
            searchField.alphaValue = 0
            searchField.frame = CGRect(x: padding, y: 0, width: 200, height: 22)
            return
        }
        searchBarFrame = bar
        searchBackground.frame = bar.insetBy(dx: 0, dy: 3)
        searchIcon.contentsScale = scale
        searchIcon.frame = CGRect(x: 13, y: ((searchBackground.frame.height - 16) / 2).rounded(), width: 16, height: 16)
        searchIconShape.frame = searchIcon.bounds
        searchIconShape.contentsScale = scale
        searchField.alphaValue = 1
        searchField.frame = CGRect(x: bar.minX + 38, y: bar.midY - 11, width: bar.width - 50, height: 22)
    }

    /// The workspace composer's or snap assist's search: a title naming what it
    /// adds to, the search field and its rows.
    private func layoutPalette(model: SwitcherModel, visible: CGRect, scale: CGFloat) -> CGRect {
        preview.isHidden = true
        preview.clearImages()
        saveCard.isHidden = true
        saveCard.clearImages()
        let inset: CGFloat = 14
        let width = min(640, visible.width - 80).rounded()
        let titleHeight: CGFloat = 26
        let titleFrame = CGRect(x: inset + 4, y: topGap - 2, width: width - 2 * inset - 8, height: 18)
        let titleUnchanged = lastComposerTitle.map {
            $0.text == model.composerTitle && $0.frame == titleFrame && $0.scale == scale
        } ?? false
        if !titleUnchanged {
            lastComposerTitle = (model.composerTitle, titleFrame, scale)
            composerTitle.contentsScale = scale
            composerTitle.string = model.composerTitle
            composerTitle.frame = titleFrame
        }
        let barTop = topGap + titleHeight
        placeSearchBar(CGRect(x: inset, y: barTop - 4, width: width - 2 * inset, height: Self.searchBarHeight), scale: scale)
        let listTop = barTop + Self.searchBarHeight + 4
        let room = max(visible.height * 0.55 - listTop - footerHeight, 4 * Self.launcherRowHeight + Self.launcherHeaderHeight)
        let list = Self.placeRows(model.cards, width: width - 2 * inset)
        let viewport = Self.viewportHeight(list, room: room)
        let listHeight = list.rows.isEmpty ? 0 : viewport + 6
        drawRows(list, in: CGRect(x: inset, y: listTop, width: width - 2 * inset, height: list.rows.isEmpty ? 0 : viewport),
                 selectedIndex: model.selectedIndex, scale: scale)
        let height = listTop + listHeight + footerHeight
        let newFrame = CGRect(x: 0, y: 0, width: width, height: height)
        if frame != newFrame { frame = newFrame }
        updateShape(width: width, height: height, radius: 18)

        var hints = model.hints
        if model.cards.isEmpty && model.isSearching { hints.insert(.note(L("No matches")), at: 0) }
        footer.update(hints: hints, frame: CGRect(x: inset, y: height - footerHeight + 4, width: width - 2 * inset, height: 20),
                      scale: scale)
        announceListSelection()
        let top = (visible.maxY - visible.height / 5).rounded()
        return CGRect(x: (visible.midX - width / 2).rounded(), y: top - height, width: width, height: height)
    }

    /// Tells VoiceOver the row selected in a list mode (launcher, composer, or snap assist).
    private func announceListSelection() {
        guard let card = model.selected else { return }
        let title = card.title.isEmpty ? (card.appName.isEmpty ? L("Untitled") : card.appName) : card.title
        var parts = [title]
        if let detail = card.detail, !detail.isEmpty, detail != title { parts.append(detail) }
        if let accessory = card.accessory, !accessory.isEmpty, accessory != title, accessory != card.detail {
            parts.append(accessory)
        } else if !card.appName.isEmpty, card.appName != title, card.detail == nil {
            parts.append(card.appName)
        }
        let name = parts.joined(separator: localizedNameSeparator)
        let text = card.asks.map { L("\($0) \(name). Press the same key again.") } ?? name
        guard text != announcedList else { return }
        announcedList = text
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Cards in the grid: the windows, or the workspaces and the save card.
    static func cardCount(_ model: SwitcherModel) -> Int {
        model.mode == .workspaces ? model.workspaces.count + 1 : model.cards.count
    }

    /// The grid for `count` cards, within the display's visible area less a margin. With the
    /// large preview, smaller cards go under it, no wider than it.
    static func grid(count: Int, visible: CGRect, showsSearchBar: Bool, largePreview: SwitcherModel.PreviewSize? = nil) -> GridLayout {
        let padding: CGFloat = 20
        let chrome = gridChrome(showsSearchBar: showsSearchBar, large: largePreview != nil).total
        let margin = screenMargin(largePreview)
        var available = CGSize(width: visible.width - 2 * padding - margin, height: visible.height - chrome - margin)
        var metrics = GridLayout.Metrics()
        if let largePreview {
            let preview = largePreviewSize(visible: visible, size: largePreview)
            available = CGSize(width: preview.width, height: available.height - preview.height - previewGap)
            metrics.minCardWidth = smallCardWidth
            metrics.maxCardWidth = 180
        }
        return GridLayout.compute(count: count, available: CGSize(width: max(available.width, 200), height: max(available.height, 120)),
                                  metrics: metrics)
    }

    static let previewGap: CGFloat = 14
    static let smallCardWidth: CGFloat = 120

    /// Space kept between the panel and the display's edges, both sides together. The large
    /// size keeps less, so its preview can come close to the display's size.
    static func screenMargin(_ largePreview: SwitcherModel.PreviewSize?) -> CGFloat {
        largePreview == .large ? 40 : 80
    }

    /// The large preview: the display's shape, so saved positions map exactly, scaled to the
    /// display by `size`, leaving room for a row of small cards underneath.
    static func largePreviewSize(visible: CGRect, size: SwitcherModel.PreviewSize) -> CGSize {
        guard visible.width > 0, visible.height > 0 else { return .zero }
        let aspect = visible.height / visible.width
        let margin = screenMargin(size)
        let chrome: CGFloat = 14 + 30 + margin
        let rowHeight = GridLayout.Metrics().labelHeight + (smallCardWidth / GridLayout.Metrics().imageAspect).rounded()
        let room = visible.width - 2 * 20 - margin
        var width = switch size {
        case .small: min(800, room * 0.5)
        case .medium: min(1100, room * 0.66)
        case .large: room
        }
        var height = width * aspect
        let maxHeight = visible.height - chrome - previewGap - rowHeight
        if height > maxHeight {
            height = max(120, maxHeight)
            width = height / aspect
        }
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    private func announceSelection() {
        let text: String
        if model.mode == .workspaces {
            guard let index = model.selectedIndex else { return }
            // Workspace numbers can't collide with window IDs in practice; offset them anyway.
            if index == model.workspaces.count {
                let id = WindowID.max
                guard id != announcedID else { return }
                announcedID = id
                let save = model.saveCard
                text = save.number == nil ? L("Save this screen: all 9 workspaces used")
                    : save.apps.isEmpty ? L("Save this screen: no windows to save")
                    : L("Save this screen: \(save.apps.joined(separator: localizedNameSeparator))")
            } else {
                guard model.workspaces.indices.contains(index) else { return }
                let card = model.workspaces[index]
                // Asking is announced too: its ID differs from the card's.
                let id = WindowID.max - WindowID(card.number) - (card.asksDelete ? 16 : 0)
                guard id != announcedID else { return }
                announcedID = id
                let closed = card.slots.filter { !$0.isOpen }.map(\.appName)
                if card.asksDelete {
                    text = L("Delete workspace \(card.number)? Press delete again to delete it.")
                } else {
                    // Whole sentences, each complete in every language, read one after another.
                    var sentences = [L("Workspace \(card.number), \(card.appNames.joined(separator: localizedNameSeparator)).")]
                    // As on the card: the window that tells it from a workspace with the same apps.
                    if let named = mapTitles.tellingSlot(index) { sentences.append("\(card.slots[named].title).") }
                    if !closed.isEmpty {
                        sentences.append(L("Opens when you switch: \(closed.joined(separator: localizedNameSeparator))."))
                    }
                    text = sentences.joined(separator: " ")
                }
            }
            NSAccessibility.post(element: self, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
            return
        }
        guard let card = model.selected else { return }
        // Asking is announced too: its ID differs from the card's.
        let id = card.id ^ (card.asks == nil ? 0 : 0x8000_0000)
        guard id != announcedID else { return }
        announcedID = id
        let title = card.title.isEmpty ? L("Untitled") : card.title
        let name = title == card.appName ? title : title + localizedNameSeparator + card.appName
        text = card.asks.map { L("\($0) \(name). Press the same key again.") } ?? name
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Segue is never the active app, so without this the first click on a card would only
    /// make the panel key instead of reaching `mouseDown`.
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let hit = visibleFrames.first(where: { $0.frame.contains(point) }) {
            Log.ui.info("click on card \(hit.index)")
            onChoose?(hit.index)
        } else {
            Log.ui.info("click at \(Int(point.x)),\(Int(point.y)) missed every card")
        }
    }

    /// Scrolls a list that's taller than its viewport; the selection stays where it is, and
    /// the next key that moves it scrolls back to it.
    public override func scrollWheel(with event: NSEvent) {
        guard !listLayer.isHidden, let drawn = drawnList, drawn.list.height > drawn.frame.height else {
            return super.scrollWheel(with: event)
        }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * Self.launcherRowHeight
        guard delta != 0 else { return }
        listOffset -= delta
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        drawRows(drawn.list, in: drawn.frame, selectedIndex: drawn.selectedIndex, scale: drawn.scale, revealSelection: false)
        CATransaction.commit()
    }
}
