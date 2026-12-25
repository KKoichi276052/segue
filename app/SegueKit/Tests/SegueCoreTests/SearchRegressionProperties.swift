import Foundation
import JavaScriptCore
import Testing
@testable import SegueCore

/// Bugs fixed in search, the launcher's list and browser tabs, each as a property of any input.
@Suite struct SearchRegressionProperties {
    /// Half-width kana with voicing marks (ｶﾞｲﾄﾞ) didn't find full-width titles (ガイド) (2026-12-20).
    @Test(arguments: Gen.seeds) func kanaFindsATitleInEitherWidth(seed: UInt64) throws {
        var g = Gen(seed)
        let kana = Array("アイウエオカキクケコサシスタチツナニヌハヒフマミムラリルンッャュョガギグゲゴザジズダヂヅデドバビブベボパピプペポヴ")
        let wide = String((0..<g.int(1...8)).map { _ in g.pick(kana) })
        let half = try #require(wide.applyingTransform(.fullwidthToHalfwidth, reverse: false))
        let hiragana = try #require(wide.applyingTransform(.hiraganaToKatakana, reverse: true))
        for (title, query) in [(wide, half), (half, wide), (wide, hiragana), (half, hiragana)] {
            let index = SearchIndex(windows: [g.window(1, title: "Notes"), g.window(2, title: "開発\(title)資料")])
            #expect(index.search(query) == [2], "\(query) in \(title)")
        }
    }

    /// Once an app was open, only the name its process reports found it: not "System Settings"
    /// for システム設定, or "Amazon Kindle" for Kindle (2026-12-06).
    @Test(arguments: Gen.seeds) func anOpenAppIsFoundByAnyOfItsNames(seed: UInt64) {
        var g = Gen(seed)
        let names = (0..<4).map { _ in g.word() }
        let windows = (1...5).map { g.window(WindowID($0), app: $0 == 3 ? names[0] : g.word(), bundleID: "app\($0)", title: g.word()) }
        let index = SearchIndex(windows: windows, appNames: ["app3": Array(names.dropFirst())])
        for name in names {
            #expect(index.search(g.bool() ? name.uppercased() : name).contains(3), "\(name)")
        }
    }

    /// Rows past the bottom of the list were left out while ▼ could still select them (2026-12-06).
    @Test(arguments: Gen.seeds) func theSelectedRowIsAlwaysInView(seed: UInt64) {
        var g = Gen(seed)
        let row: CGFloat = 44, rows = g.int(1...40)
        let viewport = g.points(44...500), content = row * CGFloat(rows)
        var offset: CGFloat = 0
        for _ in 0..<30 {
            let top = row * g.points(0...rows - 1)
            let wasInView = top >= offset && top + row <= offset + viewport
            let next = ListScroll.offset(offset, revealing: top...(top + row), viewport: viewport, content: content)
            #expect(next <= top && top + row <= next + viewport)
            #expect(next >= 0 && next <= max(0, content - viewport), "never past either end")
            #expect(!wasInView || next == offset, "a row already in view doesn't scroll the list")
            offset = next
        }
    }

    /// An app installed while Segue ran wasn't found for up to five minutes (2026-11-20). Files
    /// an app changes inside its own bundle must still not cause a scan.
    @Test(arguments: Gen.seeds) func installingAnAppIsNoticedAndItsInnerFilesArent(seed: UInt64) {
        var g = Gen(seed)
        let roots = ["/Applications", "/Users/\(g.word())/Applications"]
        let folder = g.pick(roots) + (g.bool() ? "/\(g.word()).localized" : "")
        let app = "\(folder)/\(g.word()).app"
        for changed in [folder, app, app + "/Contents"] {
            #expect(AppFolders.affectsCatalog(changed, roots: roots), "\(changed)")
        }
        let inner = app + "/Contents" + (0..<g.int(1...4)).map { _ in "/" + g.word() }.joined()
        #expect(!AppFolders.affectsCatalog(inner, roots: roots), "\(inner)")
    }

    // MARK: Browser tabs

    /// Chrome gives window IDs as text, so no tab of any Chrome-based browser was read (2026-11-03).
    @Test(arguments: Gen.seeds) func tabsAreReadWhetherWindowIDsAreTextOrNumbers(seed: UInt64) throws {
        var g = Gen(seed)
        let browser = g.pick(BrowserTabs.browsers)
        let ids = (0..<g.int(1...5)).map { _ in g.int(1...2_000_000_000) }
        let titles = ids.map { _ in (0..<g.int(1...6)).map { _ in g.word() } }
        let active = titles.map { g.int(1...$0.count) }
        func json(_ ids: [Any]) throws -> String {
            let urls = titles.map { $0.map { "https://\($0).test/" } }
            let data = try JSONSerialization.data(withJSONObject: ["ids": ids, "active": active, "titles": titles, "urls": urls])
            return try #require(String(data: data, encoding: .utf8))
        }
        let numbers = BrowserTabs.parse(try json(ids), browser: browser)
        #expect(numbers.count == titles.reduce(0) { $0 + $1.count } - ids.count, "every tab but each window's active one")
        #expect(BrowserTabs.parse(try json(ids.map(String.init)), browser: browser) == numbers)
    }

    /// A window that failed partway through being read left the lists out of step, so its ID
    /// went with the next window's tabs (2026-12-05). Runs the script itself, against a browser
    /// where any read of any window can fail.
    @Test(arguments: Gen.seeds) func aWindowThatCantBeReadNeverMixesUpTheOthers(seed: UInt64) throws {
        var g = Gen(seed)
        let browser = g.pick(BrowserTabs.browsers)
        let windows = (1...g.int(1...6)).map { i in
            (id: i * 100, tabs: g.int(1...5), fails: g.bool() ? g.pick(["id", "active", "title", "url"]) : "")
        }
        let context = try #require(JSContext())
        context.setObject(windows.map { ["id": $0.id, "tabs": $0.tabs, "fails": $0.fails] as [String: Any] },
                          forKeyedSubscript: "specs" as NSString)
        context.evaluateScript("""
        function read(spec, what, value) { if (spec.fails === what) throw new Error(what); return value; }
        function texts(spec, prefix) { return Array.from({ length: spec.tabs }, (_, i) => prefix + spec.id + "-" + (i + 1)); }
        const made = specs.map(spec => {
          const title = () => read(spec, "title", texts(spec, "t")), url = () => read(spec, "url", texts(spec, "u"));
          const active = () => read(spec, "active", 1);
          return { id: () => read(spec, "id", spec.id), activeTabIndex: active, currentTab: { index: active },
                   tabs: { title: title, name: title, url: url } };
        });
        // Asked for every window at once, one failure fails it all.
        const windows = () => made;
        windows.id = () => made.map(w => w.id());
        windows.activeTabIndex = () => made.map(w => w.activeTabIndex());
        windows.tabs = { title: () => made.map(w => w.tabs.title()), url: () => made.map(w => w.tabs.url()) };
        const Application = () => ({ running: () => true, windows: windows });
        """)
        let output = try #require(context.evaluateScript(BrowserTabs.listScript(browser))?.toString())
        #expect(context.exception == nil)

        let expected = windows.filter { $0.fails.isEmpty }.flatMap { w in
            (1...w.tabs).dropFirst().map { "\(w.id) \($0) t\(w.id)-\($0) u\(w.id)-\($0)" }
        }
        #expect(BrowserTabs.parse(output, browser: browser).map { "\($0.windowID) \($0.index) \($0.title) \($0.url)" } == expected)
    }
}
