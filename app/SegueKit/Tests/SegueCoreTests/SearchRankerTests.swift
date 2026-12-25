import CoreGraphics
import Testing
@testable import SegueCore

@Suite struct SearchRankerTests {
    func window(_ id: WindowID, _ app: String, _ title: String) -> WindowInfo {
        WindowInfo(id: id, pid: 1, appName: app, bundleID: nil, title: title, frame: .zero, isMinimized: false,
                   isAppHidden: false, isOnScreen: true, hasAccessibilityElement: true)
    }

    var windows: [WindowInfo] {
        [
            window(1, "Safari", "Apple Developer Documentation"),
            window(2, "Zed", "main.rs — segue"),
            window(3, "Ghostty", "kk@mac: ~/segue"),
            window(4, "Zen", "設計メモ — 日本語のタイトル"),
            window(5, "Notes", "カタカナのメモ"),
            window(6, "Zed", "SPEC.md — segue"),
        ]
    }

    @Test func emptyQueryKeepsRecencyOrder() {
        #expect(SearchIndex(windows: windows).search("  ") == [1, 2, 3, 4, 5, 6])
    }

    @Test func appNamePrefix() {
        #expect(SearchIndex(windows: windows).search("saf") == [1])
    }

    @Test func caseAndFullWidthAreIgnored() {
        let index = SearchIndex(windows: windows)
        #expect(index.search("SAFARI") == [1])
        #expect(index.search("ＳＡＦ") == [1])
        #expect(index.search("ｓｐｅｃ") == [6])
    }

    @Test func japaneseSubstring() {
        let index = SearchIndex(windows: windows)
        #expect(index.search("日本語") == [4])
        #expect(index.search("メモ").sorted() == [4, 5])
    }

    @Test func katakanaAndHiraganaMatchEachOther() {
        let index = SearchIndex(windows: windows)
        #expect(index.search("かたかな") == [5])
        #expect(index.search("ｶﾀｶﾅ") == [5], "half-width katakana")
    }

    @Test func halfWidthKanaWithVoicingMarksMatchesFullWidth() {
        let index = SearchIndex(windows: [window(1, "Preview", "ガイド.pdf"), window(2, "Safari", "パスワード")])
        #expect(index.search("ｶﾞｲﾄﾞ") == [1])
        #expect(index.search("ﾊﾟｽﾜｰﾄﾞ") == [2])
    }

    @Test func everyWordMustMatch() {
        let index = SearchIndex(windows: windows)
        #expect(index.search("zed main") == [2])
        #expect(index.search("zed nothing").isEmpty)
    }

    @Test func wordPrefixBeatsSubstringAndTiesGoToRecency() {
        let index = SearchIndex(windows: windows)
        // "segue" is a word in 2, 3 and 6; 2 is the most recent of those.
        #expect(index.search("segue") == [2, 3, 6])
        // "doc" starts a word in 1; it's only inside another word elsewhere (none here).
        #expect(index.search("doc") == [1])
    }

    @Test func titleMatchBeatsAppMatchOfTheSameKind() {
        let ws = [window(1, "Notes", "Shopping"), window(2, "Shopping List", "Groceries")]
        #expect(SearchIndex(windows: ws).search("shop") == [1, 2])
    }

    @Test func scatteredLetters() {
        let index = SearchIndex(windows: windows)
        #expect(index.search("gsty") == [3])
        #expect(index.search("q").isEmpty, "one letter only matches as a substring")
    }

    @Test func scores() {
        func s(_ t: String, _ f: String) -> Int? { SearchIndex.score(Array(t), in: Array(f)) }
        #expect(s("ab", "ab") == 100)
        #expect(s("ab", "abc") == 90)
        #expect(s("cd", "ab cd") == 80)
        #expect(s("cd", "abcd") == 59)
        #expect(s("ac", "abc") == nil, "two letters don't match scattered")
        #expect(s("ace", "abcde") == 28)
        #expect(s("ss", "system settings") == 70, "initials")
        #expect(s("s", "chess") == nil, "one letter only where a word starts")
        #expect(s("s", "screen sharing") == 90)
        #expect(s("め", "かたかなのめも") == 58, "one kana matches anywhere")
        #expect(s("abcd", "abc") == nil)
    }

    @Test func oneLetterFindsWordStartsOnly() {
        let ws = [window(1, "Chess", "Game"), window(2, "Safari", "Start Page"), window(3, "Console", "Messages log"),
                  window(4, "Music", "My Songs")]
        #expect(SearchIndex(windows: ws).search("s") == [2, 4])
    }

    @Test func oneKanaStillMatchesInsideAWord() {
        #expect(SearchIndex(windows: windows).search("メ").sorted() == [4, 5])
    }

    @Test func initialsBeatLettersInsideAWord() {
        let ws = [window(1, "Messages", "Chat"), window(2, "System Settings", "Wi-Fi")]
        #expect(SearchIndex(windows: ws).search("ss") == [2, 1])
    }

    @Test func weakMatchesDropWhenAStrongOneExists() {
        let ws = [window(1, "Preview", "sea of fame"), window(2, "Safari", "Start Page")]
        let index = SearchIndex(windows: ws)
        // "saf" starts Safari (90); it's only scattered through "sea of fame" (≤ 30).
        #expect(index.search("saf") == [2])
        // With no strong match, scattered letters still find it.
        #expect(index.search("sfm") == [1])
    }

    @Test func resultsAreCapped() {
        let many = (0..<40).map { i in window(WindowID(i + 1), "App", "Report \(i)") }
        let index = SearchIndex(windows: many)
        #expect(index.search("report").count == SearchIndex.resultLimit)
        #expect(index.search("report", limit: 3) == [1, 2, 3])
        #expect(index.search("").count == 40, "the empty query lists every window")
    }

    @Test func fastEnoughForEveryKeystroke() {
        let many = (0..<100).map { i in window(WindowID(i), "App \(i % 9)", "Document \(i) — 設計メモ project notes and more words") }
        let index = SearchIndex(windows: many)
        let (_, ms) = measure { for query in ["d", "do", "doc", "docu", "設計", "pnm"] { _ = index.search(query) } }
        #expect(ms / 6 < 16, "per keystroke: \(ms / 6) ms")
    }

    @Test func normalization() {
        #expect(SearchText.normalize("ＡＢＣ１２３") == "abc123")
        #expect(SearchText.normalize("カタカナ") == "かたかな")
        #expect(SearchText.normalize("が") == "が", "voicing marks stay")
        #expect(SearchText.normalize("already lowercase 123") == "already lowercase 123")
        #expect(SearchText.normalize("Mixed CASE — Segue · ‘Quotes’") == "mixed case — segue · ‘quotes’")
        #expect(SearchText.normalize("設計　メモ") == "設計 めも", "ideographic space becomes ASCII space and katakana folds to hiragana")
        #expect(SearchText.normalize("Café naïve ﬁle ｶﾀｶﾅ") == "café naïve file かたかな", "diacritics stay, ligatures and half-width kana fold")
        #expect(SearchText.normalize("e\u{0301}") == "\u{00E9}", "a combining mark composes")
    }

    @Test func mixedScriptTitles() {
        let ws = [
            window(1, "Safari", "GitHub PR #1 — Segue"),
            window(2, "Notes", "Café résumé"),
            window(3, "Zen", "設計メモ — カタカナ"),
            window(4, "Mail", "Line1\r\nLine2"),
            window(5, "Slack", "Pure ASCII Title"),
        ]
        let index = SearchIndex(windows: ws)
        #expect(index.search("segue") == [1])
        #expect(index.search("gp") == [1], "initials across words")
        #expect(index.search("git pr") == [1])
        #expect(index.search("café") == [2])
        #expect(index.search("cafe\u{0301}") == [2])
        #expect(index.search("設計 かたかな") == [3])
        #expect(index.search("line2") == [4])
        #expect(index.search("pure") == [5])
        // A non-ASCII query doesn't match titles without it.
        #expect(index.search("é") == [2])
        // One Latin letter matches only where a word starts.
        #expect(index.search("g") == [1])
        #expect(index.search("u").isEmpty)
        // One Japanese character matches anywhere.
        #expect(index.search("メ") == [3])
    }

    @Test func arrangePreservesGroupOrderAndLimits() {
        var ranked: [WindowID] = [SearchItemID.tab(0)]
        ranked += (1...7).map { WindowID($0) }
        ranked += (0..<7).map { SearchItemID.app($0) }
        ranked += (1..<8).map { SearchItemID.tab($0) }
        let arranged = SearchGroup.arrange(ranked)
        // Tabs came first in ranked, then windows, then apps; capped at 6, 5, 5. The other two
        // windows are behind a row.
        #expect(arranged.count == 6 + 5 + 1 + 5)
        #expect(Array(arranged.prefix(6)) == (0..<6).map { SearchItemID.tab($0) })
        #expect(Array(arranged[6..<11]) == [1, 2, 3, 4, 5])
        #expect(arranged[11] == SearchItemID.moreWindows(2))
        #expect(Array(arranged[12..<17]) == (0..<5).map { SearchItemID.app($0) })
    }
}

@Suite struct SearchExtrasTests {
    func window(_ id: WindowID, _ title: String, _ app: String) -> WindowInfo {
        WindowInfo(id: id, pid: 1, appName: app, bundleID: nil, title: title, frame: .zero,
                   isMinimized: false, isAppHidden: false, isOnScreen: true, hasAccessibilityElement: true)
    }

    @Test func idsRoundTripAndNeverLookLikeWindows() {
        #expect(SearchItemID.kind(of: SearchItemID.app(0)) == .app(0))
        #expect(SearchItemID.kind(of: SearchItemID.app(412)) == .app(412))
        #expect(SearchItemID.kind(of: SearchItemID.tab(7)) == .tab(7))
        #expect(SearchItemID.kind(of: SearchItemID.moreWindows(12)) == .moreWindows(12))
        #expect(SearchItemID.kind(of: 1) == .window)
        #expect(SearchItemID.kind(of: 3_000_000) == .window)
        #expect(SearchItemID.kind(of: SearchItemID.newWorkspace) == .newWorkspace)
        #expect(SearchItemID.kind(of: SearchItemID.settings) == .settings)
        #expect(SearchGroup(of: SearchItemID.newWorkspace) == .apps, "listed with the apps, as Segue Settings is")
    }

    @Test func extrasAreFoundOnlyByAQuery() {
        let index = SearchIndex(windows: [window(1, "Inbox", "Mail")],
                                extras: [.init(id: SearchItemID.app(0), title: "Slack", subtitle: "Application", penalty: 8)])
        #expect(index.search("") == [1])
        #expect(index.search("slack") == [SearchItemID.app(0)])
    }

    @Test func aWindowWinsATieButAnExactAppNameBeatsAWeakWindowMatch() {
        let index = SearchIndex(windows: [window(1, "Notes", "Notes"), window(2, "seminar sketch", "Preview")],
                                extras: [.init(id: SearchItemID.app(0), title: "Notes", subtitle: "Application", penalty: 8),
                                         .init(id: SearchItemID.app(1), title: "Safari", subtitle: "Application", penalty: 8)])
        #expect(index.search("notes").first == 1)
        // "sa" matches Safari's start (90 − 8) and "seminar sketch" only as scattered letters.
        #expect(index.search("sa").first == SearchItemID.app(1))
    }
    @Test func aWindowIsFoundByEveryNameItsAppHas() {
        // An open app's row is replaced by its windows, so they carry its other names: the
        // file name, and the name in the other language.
        let settings = WindowInfo(id: 7, pid: 1, appName: "システム設定", bundleID: "com.apple.systempreferences", title: "一般",
                                  frame: .zero, isMinimized: false, isAppHidden: false, isOnScreen: true, hasAccessibilityElement: true)
        let names = ["com.apple.systempreferences": ["システム設定", "System Settings"]]
        let index = SearchIndex(windows: [settings], appNames: names)
        #expect(index.search("system settings") == [7])
        #expect(index.search("システム") == [7])
        #expect(SearchIndex(windows: [settings]).search("system settings").isEmpty)
    }

    @Test func anExtraIsFoundByItsAppsOtherNames() {
        let edge = SearchIndex.Extra(id: SearchItemID.app(0), title: "Notes on a stash", subtitle: "Kindle", penalty: 0,
                                     appNames: ["Kindle", "Amazon Kindle"])
        #expect(SearchIndex(windows: [], extras: [edge]).search("amazon") == [SearchItemID.app(0)])
    }
}
