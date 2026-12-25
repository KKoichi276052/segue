import Testing
@testable import SegueCore

@Suite struct BrowserTabsTests {
    let chrome = BrowserTabs.browser(bundleID: "com.google.Chrome")!
    let safari = BrowserTabs.browser(bundleID: "com.apple.Safari")!

    @Test func parsesEveryTabButEachWindowsActiveOne() {
        let json = """
        {"ids":["11","22"],"active":[2,1],
         "titles":[["Inbox","GitHub - segue","Docs"],["Calendar"]],
         "urls":[["https://mail.google.com/","https://github.com/KKoichi276052/segue","https://www.apple.com/docs"],["https://calendar.google.com/"]]}
        """
        let parsed = BrowserTabs.parseWithCounts(json, browser: chrome)
        #expect(parsed.tabs.map(\.title) == ["Inbox", "Docs"])
        #expect(parsed.windows == 2 && parsed.totalTabs == 4)
        let tabs = BrowserTabs.parse(json, browser: chrome)
        #expect(tabs.map(\.title) == ["Inbox", "Docs"])
        #expect(tabs.map(\.index) == [1, 3])
        #expect(tabs.allSatisfy { $0.windowID == "11" }, "Chrome gives window IDs as text")
        #expect(tabs.map(\.host) == ["mail.google.com", "apple.com"])
    }

    @Test func toleratesNullsMissingFieldsAndNoWindows() {
        let json = #"{"ids":[5],"active":[1],"titles":[[null,"Untitled"]],"urls":[["about:blank",null]]}"#
        let tabs = BrowserTabs.parse(json, browser: safari)
        #expect(tabs.count == 1)
        #expect(tabs[0].title == "Untitled" && tabs[0].url == "" && tabs[0].index == 2)
        #expect(tabs[0].windowID == "5", "Safari gives them as numbers")
        #expect(BrowserTabs.parse(#"{"ids":["x\");"],"active":[0],"titles":[["A"]],"urls":[["u"]]}"#, browser: chrome).isEmpty,
                "an ID that isn't digits is skipped")
        #expect(BrowserTabs.parse("{}", browser: chrome).isEmpty)
        #expect(BrowserTabs.parse("not json", browser: chrome).isEmpty)
        #expect(BrowserTabs.parse(#"{"ids":[],"active":[],"titles":[],"urls":[]}"#, browser: chrome).isEmpty)
    }

    @Test func scriptsNeverLaunchABrowserAndUseTheRightTabCalls() {
        for browser in BrowserTabs.browsers {
            #expect(BrowserTabs.listScript(browser).contains("app.running()"))
        }
        let tab = BrowserTabs.Tab(browser: chrome, windowID: "11", index: 3, title: "Docs", url: "")
        #expect(BrowserTabs.switchScript(tab).contains("activeTabIndex = 3"))
        #expect(BrowserTabs.switchScript(tab).contains(#"byId("11")"#))
        var safariTab = tab
        safariTab.browser = safari
        #expect(BrowserTabs.switchScript(safariTab).contains("w.tabs[2]"))
        #expect(BrowserTabs.switchScript(safariTab).contains("byId(11)"))
        #expect(BrowserTabs.switchScript(tab).contains("app.running()"))
    }

    @Test func knowsWhichBrowsersItSupports() {
        #expect(BrowserTabs.browser(bundleID: "app.zen-browser.zen") == nil)
        #expect(BrowserTabs.browser(bundleID: "com.microsoft.edgemac")?.family == .chromium)
        #expect(BrowserTabs.browser(bundleID: "net.imput.helium")?.family == .chromium)
    }

    @Test func extractsTabHostsAcrossPlainAndEdgeCaseURLs() {
        func host(_ url: String) -> String {
            BrowserTabs.Tab(browser: chrome, windowID: "1", index: 1, title: "T", url: url).host
        }
        #expect(host("https://github.com/org/repo") == "github.com")
        #expect(host("http://www.example.com/path?a=1") == "example.com")
        #expect(host("https://WWW.Apple.COM") == "WWW.Apple.COM")
        #expect(host("https://docs.swift.org?q=1#top") == "docs.swift.org")
        #expect(host("http://localhost:3000/app") == "localhost")
        #expect(host("https://user:pass@www.example.org/x") == "example.org")
        #expect(host("http://[::1]:8080/test") == "::1")
        #expect(host("about:blank") == "about:blank")
        #expect(host("") == "")
    }
}
