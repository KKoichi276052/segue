import AppKit
import SegueCore
import SegueUI

/// Made-up windows and workspaces for `--render-preview`: apps every Mac has, several windows of
/// one app, long titles that differ only at the end, and workspaces with the same apps in the
/// same places.
struct SampleContent {
    /// The pictures windows have, as with Screen Recording; `off` is without it.
    enum Previews: String {
        case off, light, dark
    }

    var previews = Previews.dark

    typealias Window = (app: String, title: String)

    static let windows: [Window] = [
        ("Safari", "Pull request review for the storefront checkout redesign and payments"),
        ("Terminal", "segue — zsh — 120×40"),
        ("Safari", "Pull request review for the storefront checkout redesign and analytics"),
        ("Notes", "Release notes"),
        ("Xcode", "Segue — SwitcherContentView.swift"),
        ("Mail", "Inbox — 12 messages, 3 unread"),
        ("Safari", "Pull request review for the storefront checkout redesign and search"),
        ("Terminal", "storefront — npm run dev — 120×40"),
        ("Finder", "Downloads"),
        ("Xcode", "Segue — WorkspaceCards.swift"),
        ("Calendar", "Calendar"),
        ("Safari", "Quarterly planning — Google Docs"),
        ("TextEdit", "設計メモ — ワークスペースの地図を読みやすくする"),
        ("Terminal", "storefront — ssh deploy@staging.example.com — 120×40"),
        ("Preview", "Invoice 2026-11.pdf — Page 1 of 3"),
        ("Finder", "Screenshots"),
        ("Safari", "QuartzCore | Apple Developer Documentation"),
        ("Notes", "Trip to Kyoto"),
        ("Terminal", "segue — swift test — 120×40"),
        ("Preview", "Invoice 2026-12.pdf — Page 1 of 3"),
        ("Safari", ""),
        ("Finder", "storefront"),
        ("Xcode", "Storefront — CheckoutView.swift"),
        ("Mail", "Re: Checkout redesign: final copy for the payment step"),
        ("Calendar", "Calendar"),
        ("Safari", "Kyoto travel guide: temples, gardens and day trips"),
        ("TextEdit", "Untitled"),
        ("Terminal", "~ — zsh — 80×24"),
        ("Finder", "Documents"),
        ("Notes", "Meeting with design"),
    ]

    static let bundleIDs = ["Safari": "com.apple.Safari", "Terminal": "com.apple.Terminal", "Notes": "com.apple.Notes",
                            "Xcode": "com.apple.dt.Xcode", "Mail": "com.apple.mail", "Finder": "com.apple.finder",
                            "Calendar": "com.apple.iCal", "TextEdit": "com.apple.TextEdit", "Preview": "com.apple.Preview"]

    /// One image per app, as `IconAndPreviewCache` gives.
    @MainActor private static var icons: [String: NSImage] = [:]

    @MainActor
    static func icon(_ app: String) -> NSImage {
        if let icon = icons[app] { return icon }
        let url = bundleIDs[app].flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application)
        icons[app] = icon
        return icon
    }

    /// `count` windows, some of them not on screen.
    @MainActor
    func cards(_ count: Int) -> [SwitcherModel.Card] {
        (0..<count).map { i in
            let window = Self.windows[i % Self.windows.count]
            let kind: WindowInfo.Kind = switch i % 10 {
            case 5: .minimized
            case 7: .otherSpace
            case 8: .appHidden
            default: .onScreen
            }
            // As an image that hasn't been captured yet: one window has none.
            return .init(id: WindowID(i + 1), title: window.title, appName: window.app, icon: Self.icon(window.app),
                         image: i % 12 == 10 ? nil : image(window), kind: kind)
        }
    }

    private static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let left = CGRect(x: 0, y: 0, width: 0.5, height: 1), right = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
    private static let topRight = CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5), bottomRight = CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
    private static let topLeft = CGRect(x: 0, y: 0, width: 0.5, height: 0.5), bottomLeft = CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)

    /// Most recently used first. 2, 1 and 5 have the same apps in the same places.
    private static let layouts: [(number: Int, slots: [(window: Int, frame: CGRect)])] = [
        (2, [(0, left), (7, right)]),
        (1, [(2, left), (1, right)]),
        (4, [(4, CGRect(x: 0, y: 0, width: 0.65, height: 1)), (18, CGRect(x: 0.65, y: 0, width: 0.35, height: 0.5)),
             (16, CGRect(x: 0.65, y: 0.5, width: 0.35, height: 0.5))]),
        (5, [(6, left), (13, right)]),
        (3, [(12, CGRect(x: 0.2, y: 0.12, width: 0.6, height: 0.7)), (5, CGRect(x: 0, y: 0, width: 0.6, height: 0.8)),
             (10, CGRect(x: 0.45, y: 0.3, width: 0.55, height: 0.7))]),
        (6, [(1, topLeft), (7, topRight), (13, bottomLeft), (18, bottomRight)]),
        (7, [(11, full)]),
        (8, [(25, CGRect(x: 0, y: 0, width: 0.6, height: 1)), (17, CGRect(x: 0.6, y: 0, width: 0.4, height: 0.5)),
             (8, CGRect(x: 0.6, y: 0.5, width: 0.4, height: 0.5))]),
        (9, [(14, left), (19, right)]),
    ]

    static func workspaces(_ count: Int) -> [Workspace] {
        layouts.prefix(count).map { number, slots in
            Workspace(number: number, slots: slots.map { i, frame in
                let window = windows[i]
                return .init(bundleID: bundleIDs[window.app] ?? "", appPath: "", appName: window.app, title: window.title,
                             unitFrame: frame, display: "")
            }, savedAt: Date())
        }
    }

    @MainActor
    func slot(_ index: Int, _ frame: CGRect, isOpen: Bool = true) -> SwitcherModel.WorkspaceCard.Slot {
        let window = Self.windows[index]
        return .init(unitFrame: frame, appName: window.app, title: window.title, icon: Self.icon(window.app),
                     image: isOpen ? image(window, unit: frame) : nil, isOpen: isOpen)
    }

    /// The window's picture, at the shape it has at `unit` on a display; nil without Screen
    /// Recording. The same window always looks the same.
    func image(_ window: Window, unit: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> CGImage? {
        guard previews != .off else { return nil }
        let width = 960 * unit.width, height = 600 * unit.height
        guard let ctx = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: 1, y: -1)
        // Terminals and Xcode stay dark, as many people keep them.
        let codes = window.app == "Terminal" || window.app == "Xcode"
        let dark = previews == .dark || window.app == "Terminal"
        let seed = window.title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        func fill(_ gray: CGFloat, _ rect: CGRect) {
            ctx.setFillColor(CGColor(gray: dark ? 1 - gray : gray, alpha: 1))
            ctx.fill(rect)
        }
        fill(dark ? 0.89 : 1, CGRect(x: 0, y: 0, width: width, height: height))
        fill(dark ? 0.82 : 0.93, CGRect(x: 0, y: 0, width: width, height: 34))
        for (i, hue) in [0.01, 0.12, 0.35].enumerated() {
            ctx.setFillColor(NSColor(hue: hue, saturation: 0.7, brightness: 0.9, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: 12 + 18 * CGFloat(i), y: 11, width: 12, height: 12))
        }
        let sidebar: CGFloat = ["Finder", "Notes", "Mail", "Xcode"].contains(window.app) ? min(180, width * 0.28) : 0
        if sidebar > 0 {
            fill(dark ? 0.85 : 0.96, CGRect(x: 0, y: 34, width: sidebar, height: height))
            for i in 0..<9 { fill(0.62, CGRect(x: 16, y: 56 + 30 * CGFloat(i), width: sidebar * (0.4 + CGFloat((seed >> i) & 3) * 0.12), height: 8)) }
        }
        if window.app == "Safari" {
            ctx.setFillColor(NSColor(hue: CGFloat(seed % 97) / 97, saturation: 0.45, brightness: dark ? 0.5 : 0.85, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 24, y: 54, width: width - 48, height: 90))
        }
        var y: CGFloat = window.app == "Safari" ? 170 : 58
        var line = 0
        while y < height - 16 {
            let length = (width - sidebar - 48) * (0.25 + CGFloat((seed &* 13 &+ line &* 47) % 70) / 100)
            let indent = codes ? CGFloat((seed &+ line) % 4) * 18 : 0
            fill(line == 0 ? 0.25 : 0.6, CGRect(x: sidebar + 24 + indent, y: y, width: max(20, length - indent), height: line == 0 ? 14 : 9))
            y += codes ? 19 : 24
            line += 1
        }
        return ctx.makeImage()
    }
}
