import AppKit
import QuartzCore

/// The key hints along the switcher's bottom edge: each key drawn as a small keycap, followed
/// by what it does in grey, the row centered. Hints are in order of importance; those that
/// don't fit are left out whole, so the line never ends in a word cut in half.
nonisolated final class HintBarLayer: CALayer {
    nonisolated(unsafe) private static let keyFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    nonisolated(unsafe) private static let labelFont = NSFont.systemFont(ofSize: 11)
    nonisolated(unsafe) private static let keyAttrs: [NSAttributedString.Key: Any] = [.font: keyFont]
    nonisolated(unsafe) private static let labelAttrs: [NSAttributedString.Key: Any] = [.font: labelFont]
    @MainActor private static var measureCache: [SwitcherModel.Hint: (cap: CGFloat, label: CGFloat)] = [:]
    /// Space inside a keycap, either side of its text.
    private static let capPadding: CGFloat = 5
    private static let capHeight: CGFloat = 17
    /// Between a keycap and its label, and between one hint and the next.
    private static let keyGap: CGFloat = 5
    private static let hintGap: CGFloat = 16

    private final class Item {
        let cap = CALayer()
        let key = CATextLayer()
        let label = CATextLayer()

        init() {
            cap.backgroundColor = CGColor(gray: 1, alpha: 0.12)
            cap.cornerRadius = 4
            cap.borderWidth = 0.5
            cap.borderColor = CGColor(gray: 1, alpha: 0.1)
            for (text, font, alpha) in [(key, HintBarLayer.keyFont, CGFloat(0.85)), (label, HintBarLayer.labelFont, CGFloat(0.5))] {
                text.font = font
                text.fontSize = font.pointSize
                text.foregroundColor = CGColor(gray: 1, alpha: alpha)
                text.truncationMode = .end
                text.isWrapped = false
            }
            key.alignmentMode = .center
            cap.addSublayer(key)
        }

        var layers: [CALayer] { [cap, label] }
    }

    private var items: [Item] = []
    private var drawn: (hints: [SwitcherModel.Hint], width: CGFloat, scale: CGFloat)?

    override init() { super.init() }
    override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The hints' widths: each keycap's (zero without a key) and each label's.
    @MainActor
    private static func measure(_ hint: SwitcherModel.Hint) -> (cap: CGFloat, label: CGFloat) {
        if let cached = measureCache[hint] { return cached }
        let cap = hint.key.map { ceil(($0 as NSString).size(withAttributes: keyAttrs).width) + 2 * capPadding } ?? 0
        let label = ceil((hint.label as NSString).size(withAttributes: labelAttrs).width) + 2
        if measureCache.count >= 256 { measureCache.removeAll(keepingCapacity: true) }
        let measured = (cap, label)
        measureCache[hint] = measured
        return measured
    }

    private static func width(_ m: (cap: CGFloat, label: CGFloat)) -> CGFloat {
        m.cap + (m.cap > 0 && m.label > 2 ? keyGap : 0) + m.label
    }

    /// The hints that fit in `width`, from the first.
    @MainActor
    private static func fittingWithMeasures(_ hints: [SwitcherModel.Hint], in width: CGFloat) -> [(SwitcherModel.Hint, (cap: CGFloat, label: CGFloat))] {
        var used: CGFloat = 0
        var fitted: [(SwitcherModel.Hint, (cap: CGFloat, label: CGFloat))] = []
        fitted.reserveCapacity(hints.count)
        for hint in hints {
            let m = measure(hint)
            let needed = Self.width(m) + (fitted.isEmpty ? 0 : hintGap)
            if used + needed > width {
                // The first hint always shows, cut short if it must be.
                if fitted.isEmpty { fitted.append((hint, m)) }
                break
            }
            used += needed
            fitted.append((hint, m))
        }
        return fitted
    }

    @MainActor
    func update(hints: [SwitcherModel.Hint], frame: CGRect, scale: CGFloat) {
        if self.frame != frame { self.frame = frame }
        guard drawn.map({ $0.hints != hints || $0.width != frame.width || $0.scale != scale }) ?? true else { return }
        drawn = (hints, frame.width, scale)
        let shown = Self.fittingWithMeasures(hints, in: frame.width)
        while items.count < shown.count {
            let item = Item()
            item.layers.forEach(addSublayer)
            items.append(item)
        }
        let total = shown.reduce(CGFloat(0)) { $0 + Self.width($1.1) } + CGFloat(max(0, shown.count - 1)) * Self.hintGap
        var x = max(0, ((frame.width - total) / 2).rounded())
        let capY = ((frame.height - Self.capHeight) / 2).rounded()
        // CATextLayer draws from the top of its frame; this puts 11 pt text in the middle.
        let textHeight: CGFloat = 15
        let textY = ((frame.height - textHeight) / 2).rounded()
        for (i, item) in items.enumerated() {
            let visible = i < shown.count
            item.layers.forEach { $0.isHidden = !visible }
            guard visible else { continue }
            let (hint, m) = shown[i]
            item.key.contentsScale = scale
            item.label.contentsScale = scale
            item.cap.isHidden = hint.key == nil
            item.key.string = hint.key ?? ""
            item.cap.frame = CGRect(x: x, y: capY, width: m.cap, height: Self.capHeight)
            item.key.frame = CGRect(x: 0, y: (Self.capHeight - textHeight) / 2, width: m.cap, height: textHeight)
            if m.cap > 0 { x += m.cap + Self.keyGap }
            // Only the first hint can be too wide; it's cut short at the edge.
            let labelWidth = min(m.label, frame.width - x)
            item.label.string = hint.label
            item.label.frame = CGRect(x: x, y: textY, width: max(0, labelWidth), height: textHeight)
            x += m.label + Self.hintGap
        }
    }
}
