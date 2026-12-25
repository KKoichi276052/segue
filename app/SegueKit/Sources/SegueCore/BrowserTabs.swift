import Foundation

/// Browser tabs for search: the browsers that can list and switch tabs
/// with Apple Events, the scripts that do it, and reading what they return.
public enum BrowserTabs {
    public enum Family: Sendable {
        /// Chrome and the browsers built on it, which share its scripting.
        case chromium
        case safari
    }

    public struct Browser: Sendable, Equatable {
        public var bundleID: String
        public var name: String
        public var family: Family
    }

    /// The browsers with tab scripting, the most widely used first. Firefox-based browsers
    /// (Zen) have none, and Arc's differs; they come later.
    public static let browsers: [Browser] = [
        .init(bundleID: "com.google.Chrome", name: "Chrome", family: .chromium),
        .init(bundleID: "com.apple.Safari", name: "Safari", family: .safari),
        .init(bundleID: "com.microsoft.edgemac", name: "Edge", family: .chromium),
        .init(bundleID: "com.brave.Browser", name: "Brave", family: .chromium),
        .init(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi", family: .chromium),
        .init(bundleID: "org.chromium.Chromium", name: "Chromium", family: .chromium),
        .init(bundleID: "net.imput.helium", name: "Helium", family: .chromium),
    ]

    public static func browser(bundleID: String?) -> Browser? {
        browsers.first { $0.bundleID == bundleID }
    }

    public struct Tab: Sendable, Equatable {
        public var browser: Browser
        /// The browser's own ID for the window, for switching: digits. Chrome-based browsers
        /// give it as text, Safari as a number.
        public var windowID: String
        /// 1-based, as the browsers count.
        public var index: Int
        public var title: String
        public var url: String

        /// The site, for the card: "github.com".
        public var host: String {
            if let fast = Self.fastHost(url) { return fast }
            return URL(string: url)?.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? url
        }

        private static func fastHost(_ url: String) -> String? {
            let prefixLen: Int
            if url.hasPrefix("https://") {
                prefixLen = 8
            } else if url.hasPrefix("http://") {
                prefixLen = 7
            } else {
                return nil
            }
            let utf8 = url.utf8
            let start = utf8.index(utf8.startIndex, offsetBy: prefixLen)
            var end = start
            while end < utf8.endIndex {
                let b = utf8[end]
                if b == 0x2F || b == 0x3F || b == 0x23 { break } // '/', '?', '#'
                // Only take the fast path for plain RFC host characters; fall back to Foundation.URL otherwise.
                let plain = (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A)
                    || (b >= 0x30 && b <= 0x39) || b == 0x2E || b == 0x2D
                if !plain { return nil }
                utf8.formIndex(after: &end)
            }
            guard end > start else { return nil }
            let slice = url[start..<end]
            return slice.hasPrefix("www.") ? String(slice.dropFirst(4)) : String(slice)
        }
    }

    /// JavaScript for Automation that prints every window's ID, active tab and tabs as JSON.
    /// It checks the browser is running first, since naming an app launches it.
    public static func listScript(_ browser: Browser) -> String {
        let id = browser.bundleID
        switch browser.family {
        case .chromium:
            return """
            const app = Application("\(id)");
            if (!app.running()) { "{}" } else {
              try {
                const ws = app.windows;
                JSON.stringify({ ids: ws.id(), active: ws.activeTabIndex(), titles: ws.tabs.title(), urls: ws.tabs.url() });
              } catch (e) {
                const out = { ids: [], active: [], titles: [], urls: [] };
                for (const w of app.windows()) {
                  try {
                    // Read everything first: a window that fails partway adds nothing, so
                    // the lists stay aligned.
                    const tabs = w.tabs;
                    const id = w.id(), active = w.activeTabIndex(), titles = tabs.title(), urls = tabs.url();
                    out.ids.push(id); out.active.push(active); out.titles.push(titles); out.urls.push(urls);
                  } catch (e2) {}
                }
                JSON.stringify(out);
              }
            }
            """
        case .safari:
            // Safari has windows without tabs (Settings); they're skipped.
            return """
            const app = Application("\(id)");
            if (!app.running()) { "{}" } else {
              const out = { ids: [], active: [], titles: [], urls: [] };
              for (const w of app.windows()) {
                try {
                  const tabs = w.tabs;
                  const titles = tabs.name(), urls = tabs.url(), active = w.currentTab.index(), id = w.id();
                  out.ids.push(id); out.active.push(active); out.titles.push(titles); out.urls.push(urls);
                } catch (e) {}
              }
              JSON.stringify(out);
            }
            """
        }
    }

    /// JavaScript for Automation that shows tab `index` of window `windowID` and brings the
    /// window and browser to the front.
    public static func switchScript(_ tab: Tab) -> String {
        let id = tab.browser.bundleID
        // Only digits reach the script.
        let digits = String(tab.windowID.filter(\.isASCII).filter(\.isNumber))
        let (window, select) = switch tab.browser.family {
        case .chromium: ("\"\(digits)\"", "w.activeTabIndex = \(tab.index);")
        case .safari: (digits, "w.currentTab = w.tabs[\(tab.index - 1)];")
        }
        return """
        const app = Application("\(id)");
        if (app.running()) {
          const w = app.windows.byId(\(window));
          \(select)
          w.index = 1;
          app.activate();
        }
        "ok"
        """
    }

    /// A window ID as either browser gives it: text or a number.
    private struct WindowIDText: Decodable {
        var text: String

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let number = try? value.decode(Int.self) {
                text = String(number)
            } else {
                text = try value.decode(String.self)
            }
        }
    }

    private struct Payload: Decodable {
        var ids: [WindowIDText]?
        var active: [Int]?
        var titles: [[String?]]?
        var urls: [[String?]]?
    }

    /// Parses `listScript`'s JSON once, returning both the non-active tabs and the total window
    /// and tab counts for logging.
    public static func parseWithCounts(_ json: String, browser: Browser) -> (tabs: [Tab], windows: Int, totalTabs: Int) {
        guard let data = json.data(using: .utf8), let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return ([], 0, 0)
        }
        let windowCount = payload.ids?.count ?? 0
        let totalTabs = payload.titles?.reduce(0) { $0 + $1.count } ?? 0
        guard let ids = payload.ids, let titles = payload.titles, let urls = payload.urls else {
            return ([], windowCount, totalTabs)
        }
        var tabs: [Tab] = []
        for (w, id) in ids.enumerated() where titles.indices.contains(w) && urls.indices.contains(w) {
            let windowID = id.text
            guard !windowID.isEmpty, windowID.allSatisfy({ $0.isASCII && $0.isNumber }) else { continue }
            let active = payload.active.flatMap { $0.indices.contains(w) ? $0[w] : nil }
            for (t, title) in titles[w].enumerated() where t + 1 != active {
                let url = urls[w].indices.contains(t) ? urls[w][t] ?? "" : ""
                tabs.append(Tab(browser: browser, windowID: windowID, index: t + 1, title: title ?? "", url: url))
            }
        }
        return (tabs, windowCount, totalTabs)
    }

    /// How many windows and tabs `listScript` printed, before each window's shown tab is left
    /// out, for the log.
    public static func counts(_ json: String) -> (windows: Int, tabs: Int) {
        guard let data = json.data(using: .utf8), let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return (0, 0) }
        return (payload.ids?.count ?? 0, payload.titles?.reduce(0) { $0 + $1.count } ?? 0)
    }

    /// The tabs in what `listScript` printed, leaving out each window's active tab: its window
    /// is already in the list with that title.
    public static func parse(_ json: String, browser: Browser) -> [Tab] {
        parseWithCounts(json, browser: browser).tabs
    }
}
