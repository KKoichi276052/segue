import CoreGraphics
import Testing
@testable import SegueCore

/// How launcher rows show window titles and scroll.
@Suite struct LauncherRowsTests {
    @Test func switcherPromotesOnlyDistinctEndingsWithinAnApp() {
        let labels = WindowTitle.switcherLabels([
            ("Window Management — Review — Research - Safari", "Safari"),
            ("Window Management — Review — Prototype", "Safari"),
            ("Window Management — Review — Metrics", "Notes"),
            ("設計 – 下書き", "Notes"), ("設計 – 完成", "Notes"),
            ("Project - README", "Zed"), ("Project - README", "Zed"),
            ("Project - ", "Zed"), ("Inbox", "Mail"),
        ])
        #expect(labels.count == 4)
        #expect(labels[0]?.title == "Research")
        #expect(labels[1]?.title == "Prototype")
        #expect(labels[1]?.detail == "Safari · Window Management — Review")
        #expect(labels[3]?.title == "下書き")
        #expect(labels[4]?.title == "完成")
    }

    /// Labels for titles of one app, on a card `width` characters wide.
    func labels(_ titles: [String], width: CGFloat, cut: WindowTitle.Cut = .middle) -> [String?] {
        let labels = WindowTitle.distinctLabels(titles.map { ($0, "Safari") }, width: width, cut: cut, advance: { _ in 1 })
        return titles.indices.map { labels[$0] }
    }

    @Test func titlesThatWouldLookTheSameKeepTheWordThatDiffers() {
        // All three read "Safari wind…long title" when shortened in the middle.
        #expect(labels([0, 8, 16].map { "Safari window \($0) with a fairly long title" }, width: 24)
            == ["Safari window 0 with a …", "Safari window 8 with a …", "Safari window 16 with a…"])
        // The difference is too far along to keep everything before it.
        #expect(labels(["Quarterly planning notes for the design team offsite", "Quarterly planning notes for the search team offsite"],
                       width: 22) == ["Quarterly …design tea…", "Quarterly …search tea…"])
        // No spaces to start a word at.
        #expect(labels(["四半期計画の議事録とアクション項目一覧東京支社の分の最終版です", "四半期計画の議事録とアクション項目一覧大阪支社の分の最終版です"],
                       width: 16) == ["四半期計画の議…一覧東京支社の…", "四半期計画の議…一覧大阪支社の…"])
        // Two of three still look the same after the first difference.
        #expect(labels(["Release checklist: build the app for review by Monday morning", "Release checklist: build the app for signing by Monday morning",
                        "Release checklist: write the notes for review by Monday morning"], width: 24)
            == ["Release che…review by M…", "Release che…signing by …", "Release checklist: writ…"])
    }

    @Test(arguments: 16...32) func theNumberThatDiffersShowsOnACardOfAnyWidth(width: Int) {
        let numbers = [0, 8, 16, 1, 160]
        for (number, label) in zip(numbers, labels(numbers.map { "Safari window \($0) with a fairly long title" }, width: CGFloat(width))) {
            #expect(label?.contains("\(number) ") == true && (label?.count ?? 0) <= width, "\(label ?? "no label")")
        }
    }

    @Test func aDifferenceRightAtTheCutIsntEnough() {
        // Shortened in the middle: "Zed window 1…" beside "Zed window 9…", or without the 9 when it's a little wider.
        #expect(labels(["Zed window 1 with a fairly long title", "Zed window 9 with a fairly long title"], width: 25)
            == ["Zed window 1 with a fair…", "Zed window 9 with a fair…"])
        // "storefront…ev — 120×40" beside "storefront…om — 120×40".
        #expect(labels(["storefront — npm run dev — 120×40", "storefront — ssh deploy@example.com — 120×40"], width: 24)
            == ["storefront — npm run de…", "storefront — ssh deploy…"])
    }

    @Test func otherLongTitlesKeepShorteningInTheMiddle() {
        #expect(labels(["Quarterly planning notes for March", "A completely different page title"], width: 15) == [nil, nil])
        #expect(labels(["Same long title in both windows", "Same long title in both windows"], width: 15) == [nil, nil])
        #expect(labels(["Inbox", "A title that just fits"], width: 22) == [nil, nil])
        // Another app's window isn't confused with it: the card names the app.
        #expect(WindowTitle.distinctLabels([("Meeting notes, week 41 review", "Notes"), ("Meeting notes, week 42 review", "Safari")],
                                           width: 15, advance: { _ in 1 }).isEmpty)
    }

    @Test func rowsCutAtTheEndKeepADifferentEnding() {
        let titles = ["Review of the checkout redesign - analytics", "Review of the checkout redesign - rollout"]
        // Shortened in the middle the endings show anyway; cut at the end both read "Review of the checkout r…".
        #expect(labels(titles, width: 25) == [nil, nil])
        #expect(labels(titles, width: 25, cut: .end) == ["Review of t…analytics", "Review of t…rollout"])
        // Titles that already differ in what shows are left alone.
        #expect(labels(["Quarterly planning notes for March", "A completely different page title"], width: 15, cut: .end) == [nil, nil])
    }

    @Test func theAppsNameAtTheEndGoes() {
        #expect(WindowTitle.withoutAppName("frog-dream-2026 (Channel) - Frog - Slack", appName: "Slack")
            == "frog-dream-2026 (Channel) - Frog")
        #expect(WindowTitle.withoutAppName("KKoichi276052/segue · Discussions · GitHub - Helium", appName: "Helium")
            == "KKoichi276052/segue · Discussions · GitHub")
        #expect(WindowTitle.withoutAppName("index.html — Visual Studio Code", appName: "Visual Studio Code") == "index.html")
        #expect(WindowTitle.withoutAppName("Inbox – Mail", appName: "mail") == "Inbox")
    }

    @Test func otherTitlesStayAsTheyAre() {
        // Only at the end, only after a dash, and never leaving nothing.
        #expect(WindowTitle.withoutAppName("Slack - frog-dream", appName: "Slack") == "Slack - frog-dream")
        #expect(WindowTitle.withoutAppName("Notes on Slack", appName: "Slack") == "Notes on Slack")
        #expect(WindowTitle.withoutAppName("Slack", appName: "Slack") == "Slack")
        #expect(WindowTitle.withoutAppName(" - Slack", appName: "Slack") == " - Slack")
        #expect(WindowTitle.withoutAppName("Page - Google Chrome - Work", appName: "Google Chrome") == "Page - Google Chrome - Work")
        #expect(WindowTitle.withoutAppName("Untitled - Zed", appName: "") == "Untitled - Zed")
    }

    @Test func aListThatFitsDoesntScroll() {
        #expect(ListScroll.offset(40, revealing: 300...338, viewport: 400, content: 380) == 0)
    }

    @Test func scrollsAsLittleAsShowsTheSelection() {
        // Below the viewport: its bottom lines up with the viewport's.
        #expect(ListScroll.offset(0, revealing: 400...438, viewport: 300, content: 700) == 138)
        // Above it: its top lines up.
        #expect(ListScroll.offset(200, revealing: 100...138, viewport: 300, content: 700) == 100)
        // Already showing: no move.
        #expect(ListScroll.offset(120, revealing: 200...238, viewport: 300, content: 700) == 120)
        // Back to the first row and its header.
        #expect(ListScroll.offset(250, revealing: 0...64, viewport: 300, content: 700) == 0)
    }

    @Test func staysWithinTheContent() {
        #expect(ListScroll.offset(900, revealing: nil, viewport: 300, content: 700) == 400)
        #expect(ListScroll.offset(-30, revealing: nil, viewport: 300, content: 700) == 0)
        // Content got shorter (a new search) while scrolled down.
        #expect(ListScroll.offset(400, revealing: nil, viewport: 300, content: 350) == 50)
    }
}
