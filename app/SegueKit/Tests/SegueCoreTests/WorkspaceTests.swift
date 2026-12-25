import CoreGraphics
import Foundation
import Testing
@testable import SegueCore

struct WorkspaceTests {
    func slot(_ bundleID: String, _ title: String) -> Workspace.Slot {
        .init(bundleID: bundleID, appPath: "/Applications/\(bundleID).app", appName: bundleID, title: title,
              unitFrame: CGRect(x: 0, y: 0, width: 0.5, height: 1), display: "Built-in")
    }

    func window(_ id: WindowID, _ bundleID: String, _ title: String, minimized: Bool = false) -> WindowInfo {
        WindowInfo(id: id, pid: 1, appName: bundleID, bundleID: bundleID, title: title, frame: .zero,
                   isMinimized: minimized, isAppHidden: false, isOnScreen: !minimized, hasAccessibilityElement: true)
    }

    // MARK: Frames

    @Test func framesRoundTripThroughFractions() {
        let area = CGRect(x: 0, y: 33, width: 1512, height: 949)
        let frame = CGRect(x: 756, y: 33, width: 756, height: 475)
        let unit = UnitFrame.fraction(of: frame, in: area)
        #expect(unit == CGRect(x: 0.5, y: 0, width: 0.5, height: 475.0 / 949.0))
        #expect(UnitFrame.frame(unit, in: area) == frame)
    }

    @Test func fractionsFitAnotherDisplay() {
        let unit = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let external = CGRect(x: -178, y: -1050, width: 1920, height: 1050)
        #expect(UnitFrame.frame(unit, in: external) == CGRect(x: 782, y: -1050, width: 960, height: 1050))
    }

    // MARK: Matching

    @Test func exactTitlesWinOverRecency() {
        let slots = [slot("zen", "ToDo | Notion"), slot("zen", "Gmail")]
        let windows = [window(1, "zen", "Gmail"), window(2, "zen", "ToDo | Notion")]
        #expect(SlotMatcher.match(slots, windows: windows) == [0: 2, 1: 1])
    }

    @Test func sharedTitleWordsBeatTheFallback() {
        // A title that changed a little (an unread count) still finds its window.
        let slots = [slot("zen", "受信トレイ (1,184) - Gmail"), slot("zen", "ToDo | Notion")]
        let windows = [window(1, "zen", "New Tab"), window(2, "zen", "受信トレイ (1,190) - Gmail")]
        #expect(SlotMatcher.match(slots, windows: windows) == [0: 2, 1: 1])
    }

    @Test func leftoverWindowsGoToLeftoverSlotsMostRecentFirst() {
        let slots = [slot("zen", "A"), slot("zen", "B")]
        let windows = [window(5, "zen", "Zen Browser"), window(6, "zen", "Release notes")]
        #expect(SlotMatcher.match(slots, windows: windows) == [0: 5, 1: 6])
    }

    @Test func windowsOnlyMatchTheirOwnApp() {
        let slots = [slot("zed", "career"), slot("muse", "Muse")]
        let windows = [window(1, "muse", "career"), window(2, "zed", "other")]
        #expect(SlotMatcher.match(slots, windows: windows) == [0: 2, 1: 1])
    }

    @Test func emptyTitlesUseTheFallback() {
        let slots = [slot("yt", "")]
        let windows = [window(9, "yt", "", minimized: true)]
        #expect(SlotMatcher.match(slots, windows: windows) == [0: 9])
    }

    func elsewhere(_ id: WindowID, _ bundleID: String, _ title: String) -> WindowInfo {
        WindowInfo(id: id, pid: 1, appName: bundleID, bundleID: bundleID, title: title, frame: .zero,
                   isMinimized: false, isAppHidden: false, isOnScreen: false, hasAccessibilityElement: false)
    }

    @Test func aWindowOnAnotherDesktopIsLeftAloneNotReplaced() {
        // The saved Zen window is on another desktop: don't move a different Zen window instead.
        let plan = SlotMatcher.plan([slot("zen", "Open Roles"), slot("muse", "Muse")],
                                    windows: [window(1, "zen", "開発者サイト", minimized: true), elsewhere(2, "zen", "Open Roles"),
                                              window(3, "muse", "Muse")])
        #expect(plan.place == [1: 3])
        #expect(plan.elsewhere == [0])
    }

    @Test func windowsHereArePlacedAsBefore() {
        let plan = SlotMatcher.plan([slot("zen", "A"), slot("zen", "B")],
                                    windows: [window(1, "zen", "B"), window(2, "zen", "A"), elsewhere(3, "zen", "C")])
        #expect(plan.place == [0: 2, 1: 1])
        #expect(plan.elsewhere.isEmpty)
    }

    @Test func slotsWithoutAWindowStayUnmatched() {
        let slots = [slot("zen", "A"), slot("zen", "B")]
        #expect(SlotMatcher.match(slots, windows: [window(1, "zen", "B")]) == [1: 1])
    }

    // MARK: Storing

    @Test func storeRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("segue-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var store = WorkspaceStore(url: url)
        #expect(store.workspaces.isEmpty)
        store.set(Workspace(number: 2, slots: [slot("zen", "Gmail")], savedAt: Date(timeIntervalSince1970: 0)))
        try store.save()
        let loaded = WorkspaceStore(url: url)
        #expect(loaded.workspaces[2]?.slots.first?.title == "Gmail")
        #expect(loaded.numbers == [2])
    }
}

/// Which windows the save card takes.
@Suite struct DisplayPickTests {
    // The built-in display, and an external one above it, as on the owner's desk.
    let displays = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: -521, y: -1440, width: 2560, height: 1440)]

    @Test func aWindowIsOnTheDisplayThatHoldsItsCenter() {
        #expect(DisplayPick.display(of: CGRect(x: 0, y: 33, width: 1512, height: 949), among: displays) == 0)
        #expect(DisplayPick.display(of: CGRect(x: 759, y: -1410, width: 1280, height: 1410), among: displays) == 1)
    }

    @Test func aWindowAcrossTheEdgeGoesWithItsCenter() {
        // Mostly on the external display, a little over the edge onto the built-in one.
        #expect(DisplayPick.display(of: CGRect(x: 0, y: -600, width: 800, height: 700), among: displays) == 1)
        #expect(DisplayPick.display(of: CGRect(x: 0, y: -100, width: 800, height: 700), among: displays) == 0)
    }

    @Test func aWindowOffEveryDisplayIsOnNone() {
        #expect(DisplayPick.display(of: CGRect(x: 5000, y: 5000, width: 400, height: 300), among: displays) == nil)
    }
}

@Suite struct VisibilityTests {
    @Test func sideBySideWindowsAreBothVisible() {
        let frames = [CGRect(x: 0, y: 0, width: 600, height: 800), CGRect(x: 600, y: 0, width: 400, height: 800)]
        #expect(Visibility.uncoveredFractions(frames) == [1, 1])
        #expect(Visibility.visible(frames) == [true, true])
    }

    @Test func aWindowMostlyBehindOthersIsLeftOut() {
        // Zed and Ghostty side by side in front; Finder mostly behind Zed.
        let frames = [CGRect(x: 0, y: 0, width: 600, height: 800), CGRect(x: 600, y: 0, width: 400, height: 800),
                      CGRect(x: 100, y: 100, width: 400, height: 400)]
        #expect(Visibility.visible(frames) == [true, true, false])
    }

    @Test func coverFromSeveralWindowsAddsUpWithoutCountingOverlapsTwice() {
        // The back window is 100 × 100. Two windows in front overlap each other and together
        // cover 60 × 100 of it: 40% uncovered.
        let frames = [CGRect(x: 0, y: 0, width: 40, height: 100), CGRect(x: 20, y: 0, width: 40, height: 100),
                      CGRect(x: 0, y: 0, width: 100, height: 100)]
        let fractions = Visibility.uncoveredFractions(frames)
        #expect(abs(fractions[2] - 0.4) < 1e-9)
        #expect(Visibility.visible(frames) == [true, true, false])
    }

    @Test func exactlyHalfUncoveredCounts() {
        let frames = [CGRect(x: 0, y: 0, width: 50, height: 100), CGRect(x: 0, y: 0, width: 100, height: 100)]
        #expect(Visibility.visible(frames) == [true, true])
    }

    @Test func anEmptyFrameIsNotVisible() {
        #expect(Visibility.visible([CGRect(x: 0, y: 0, width: 0, height: 100)]) == [false])
    }

    @Test func sweepLineHandlesNestedDisjointAndTouchingCoverRects() {
        // Back 100×100 covered by: nested 20×20 inside 40×40 at (0,0), touching 30×40 at (40,0),
        // disjoint 20×20 at (70,70), and an overlapping strip across (30,20,50,20).
        // Union: [0,70]×[0,40] (2800) + [70,80]×[20,40] (200) + [70,90]×[70,90] (400) = 3400 → 66% uncovered.
        let frames = [
            CGRect(x: 0, y: 0, width: 40, height: 40),
            CGRect(x: 10, y: 10, width: 20, height: 20),
            CGRect(x: 40, y: 0, width: 30, height: 40),
            CGRect(x: 70, y: 70, width: 20, height: 20),
            CGRect(x: 30, y: 20, width: 50, height: 20),
            CGRect(x: 0, y: 0, width: 100, height: 100),
        ]
        let fractions = Visibility.uncoveredFractions(frames)
        #expect(abs(fractions[5] - 0.66) < 1e-9)
    }
}

@Suite struct NextFreeNumberTests {
    func store(_ numbers: [Int]) -> WorkspaceStore {
        var store = WorkspaceStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("segue-free-\(UUID()).json"))
        for n in numbers { store.set(Workspace(number: n, slots: [], savedAt: Date())) }
        return store
    }

    @Test func theLowestUnusedNumber() {
        #expect(store([]).nextFreeNumber == 1)
        #expect(store([1, 2, 4]).nextFreeNumber == 3)
    }

    @Test func noneWhenAllNineAreUsed() {
        #expect(store(Array(1...9)).nextFreeNumber == nil)
    }

    @Test func deletingFreesTheNumberAndTheOthersKeepTheirs() throws {
        var s = store([1, 2, 3])
        defer { try? FileManager.default.removeItem(at: s.url) }
        #expect(s.remove(2)?.number == 2)
        #expect(s.remove(2) == nil)
        #expect(s.numbers == [1, 3])
        #expect(s.nextFreeNumber == 2, "the next save fills the gap")
        try s.save()
        #expect(WorkspaceStore(url: s.url).numbers == [1, 3])
    }
}

/// A brought-back layout when a window won't shrink to its frame.
@Suite struct LayoutFitTests {
    // A 1512 × 949 laptop display below a 33 pt menu bar.
    let area = CGRect(x: 0, y: 33, width: 1512, height: 949)
    var left: CGRect { CGRect(x: 0, y: 33, width: 756, height: 949) }
    var right: CGRect { CGRect(x: 756, y: 33, width: 756, height: 949) }

    @Test func aLeftHalfThatWontShrinkPushesItsNeighbor() {
        // T3 Code keeps 900 pt: the right half gives way rather than being covered.
        let actual = [CGRect(x: 0, y: 33, width: 900, height: 949), right]
        let fitted = LayoutFit.adjust(wanted: [left, right], actual: actual, area: area)
        #expect(fitted == [CGRect(x: 0, y: 33, width: 900, height: 949), CGRect(x: 900, y: 33, width: 612, height: 949)])
    }

    @Test func aRightHalfThatWontShrinkStaysOnTheDisplay() {
        // macOS grows it to the right, off the display; it's put back against the right edge.
        let actual = [left, CGRect(x: 756, y: 33, width: 900, height: 949)]
        let fitted = LayoutFit.adjust(wanted: [left, right], actual: actual, area: area)
        #expect(fitted == [CGRect(x: 0, y: 33, width: 612, height: 949), CGRect(x: 612, y: 33, width: 900, height: 949)])
    }

    @Test func aMiddleThirdGrowsBothWays() {
        let third: CGFloat = 504
        let wanted = (0..<3).map { CGRect(x: CGFloat($0) * third, y: 33, width: third, height: 949) }
        var actual = wanted
        actual[1].size.width = 604
        let fitted = LayoutFit.adjust(wanted: wanted, actual: actual, area: area)
        #expect(fitted.map(\.minX) == [0, 454, 1058])
        #expect(fitted.map(\.width) == [454, 604, 454])
    }

    @Test func windowsThatFitAndOnesNotBesideItAreLeftAlone() {
        // A top-right quarter that grew taller pushes the bottom-right one down, not the left half.
        let topRight = CGRect(x: 756, y: 33, width: 756, height: 474)
        let bottomRight = CGRect(x: 756, y: 507, width: 756, height: 475)
        var actual = [left, topRight, bottomRight]
        actual[1].size.height = 574
        let fitted = LayoutFit.adjust(wanted: [left, topRight, bottomRight], actual: actual, area: area)
        #expect(fitted[0] == left)
        #expect(fitted[1] == CGRect(x: 756, y: 33, width: 756, height: 574))
        #expect(fitted[2] == CGRect(x: 756, y: 607, width: 756, height: 375))
        #expect(LayoutFit.adjust(wanted: [left, right], actual: [left, right], area: area) == [left, right])
    }
}

/// One layout per display.
@Suite struct PerDisplayLayoutTests {
    let laptop = DisplayKey(name: "Built-in Retina Display", size: CGSize(width: 1512, height: 982))
    let dell = DisplayKey(name: "DELL U2723QE", size: CGSize(width: 2560, height: 1440))

    func slot(_ app: String, _ display: String = "DELL U2723QE") -> Workspace.Slot {
        .init(bundleID: app, appPath: "/Applications/\(app).app", appName: app, title: app,
              unitFrame: CGRect(x: 0, y: 0, width: 0.5, height: 1), display: display)
    }

    @Test func eachDisplayGetsItsOwnLayout() {
        var w = Workspace(number: 2, slots: [slot("zed"), slot("t3")], savedAt: Date(timeIntervalSince1970: 100), display: dell)
        // On the laptop it has none yet: the DELL's comes back, fitted.
        #expect(w.layout(for: laptop).exact == false)
        #expect(w.narrowed(to: laptop).workspace.slots.map(\.bundleID) == ["zed", "t3"])
        // Saving on the laptop adds the laptop's and keeps the DELL's.
        w.save([slot("t3", "Built-in Retina Display")], on: laptop, at: Date(timeIntervalSince1970: 200))
        #expect(w.layouts.count == 2)
        #expect(w.layout(for: laptop) == (w.layouts[0], true))
        #expect(w.layout(for: dell).layout.slots.map(\.bundleID) == ["zed", "t3"])
        #expect(w.savedAt == Date(timeIntervalSince1970: 200))
        // Saving on the laptop again replaces only the laptop's.
        w.save([slot("zed", "Built-in Retina Display")], on: laptop, at: Date(timeIntervalSince1970: 300))
        #expect(w.layouts.map(\.display) == [laptop, dell])
        #expect(w.slots.map(\.bundleID) == ["zed"])
    }

    @Test func displaysAreToldApartByNameAndSize() {
        let renamed = DisplayKey(name: "DELL (2)", size: dell.size)
        let oldFile = DisplayKey(name: "DELL U2723QE", size: nil)
        #expect(DisplayKey.best(dell, among: [laptop, dell]) == 1)
        #expect(DisplayKey.best(renamed, among: [laptop, dell]) == 1, "the same size is the same kind of display")
        #expect(DisplayKey.best(dell, among: [oldFile]) == 0, "a layout from before sizes matches by name")
        #expect(DisplayKey.best(laptop, among: [oldFile]) == nil)
        #expect(DisplayKey.best(DisplayKey(name: "", size: nil), among: [DisplayKey(name: "", size: nil)]) == nil)
    }

    @Test func readsOldFilesAndOldSegueCanReadNewOnes() throws {
        let old = """
        [{"number":3,"savedAt":"2026-11-02T10:00:00Z","usedAt":"2026-11-02T11:00:00Z","slots":[{"bundleID":"zed","appPath":"/Applications/zed.app",
          "appName":"zed","title":"zed","unitFrame":[[0,0],[0.5,1]],"display":"DELL U2723QE"}]}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let read = try decoder.decode([Workspace].self, from: Data(old.utf8))
        #expect(read[0].layouts.count == 1)
        #expect(read[0].layouts[0].display == DisplayKey(name: "DELL U2723QE", size: nil))
        #expect(read[0].layout(for: dell).exact, "an old workspace is the DELL's layout")

        var w = read[0]
        w.save([slot("t3")], on: laptop, at: Date(timeIntervalSince1970: 2_000_000_000))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode([w])
        #expect(try decoder.decode([Workspace].self, from: data) == [w])
        // A Segue from before reads the top-level slots: the newest layout.
        struct OldWorkspace: Decodable { var number: Int; var slots: [Workspace.Slot]; var savedAt: Date }
        let seenByOld = try decoder.decode([OldWorkspace].self, from: data)
        #expect(seenByOld[0].slots.map(\.bundleID) == ["t3"])
    }
}
