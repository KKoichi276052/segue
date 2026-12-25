import CoreGraphics
import Testing
@testable import SegueCore

/// Several windows of a brought-back layout that won't shrink to their frames. One
/// such window on its own is in `WorkspaceTests.swift`.
@Suite struct LayoutFitSeveralMinimumsTests {
    // A 1512 × 949 laptop display below a 33 pt menu bar.
    let area = CGRect(x: 0, y: 33, width: 1512, height: 949)

    /// Full-height columns, as x ranges.
    func columns(_ spans: [ClosedRange<CGFloat>]) -> [CGRect] {
        spans.map { CGRect(x: $0.lowerBound, y: 33, width: $0.upperBound - $0.lowerBound, height: 949) }
    }

    /// Frames as x and y ranges.
    func grid(_ frames: [(ClosedRange<CGFloat>, ClosedRange<CGFloat>)]) -> [CGRect] {
        frames.map { x, y in
            CGRect(x: x.lowerBound, y: y.lowerBound, width: x.upperBound - x.lowerBound, height: y.upperBound - y.lowerBound)
        }
    }

    /// The frames apps with these minimum widths take when asked for `frames`.
    func taken(_ frames: [CGRect], minimumWidths: [CGFloat]) -> [CGRect] {
        zip(frames, minimumWidths).map { CGRect(origin: $0.origin, size: CGSize(width: max($0.width, $1), height: $0.height)) }
    }

    /// `frames` with x and y exchanged.
    func turned(_ frames: [CGRect]) -> [CGRect] {
        frames.map { CGRect(x: $0.minY, y: $0.minX, width: $0.height, height: $0.width) }
    }

    /// Fits columns whose apps have these minimum widths, which gives the same frames in either order.
    func fit(_ spans: [ClosedRange<CGFloat>], minimumWidths: [CGFloat]) -> [CGRect] {
        let wanted = columns(spans), actual = taken(wanted, minimumWidths: minimumWidths)
        let fitted = LayoutFit.adjust(wanted: wanted, actual: actual, area: area)
        #expect(LayoutFit.adjust(wanted: wanted.reversed(), actual: actual.reversed(), area: area) == fitted.reversed())
        return fitted
    }

    // MARK: Room for every minimum

    /// The middle column was asked for 417 pt after it had refused to go below 500, and covered
    /// 83 pt of the right one (everyday-use audit, 2026-12-25).
    @Test(arguments: [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]])
    func threeColumnsWhoseMinimumsFitDontOverlapInAnyOrder(order: [Int]) {
        let wanted = columns([0...756, 756...1134, 1134...1512]), minimums: [CGFloat] = [600, 500, 400]
        let fitted = LayoutFit.adjust(wanted: order.map { wanted[$0] },
                                      actual: order.map { taken(wanted, minimumWidths: minimums)[$0] }, area: area)
        let expected = columns([0...612, 612...1112, 1112...1512])
        #expect(fitted == order.map { expected[$0] })
        #expect(taken(fitted, minimumWidths: order.map { minimums[$0] }) == fitted, "every app accepts its frame")
    }

    @Test func rowsFitAsColumnsDo() {
        let wanted = columns([0...756, 756...1134, 1134...1512])
        let fitted = LayoutFit.adjust(wanted: turned(wanted), actual: turned(taken(wanted, minimumWidths: [600, 500, 400])),
                                      area: turned([area])[0])
        #expect(fitted == turned(columns([0...612, 612...1112, 1112...1512])))
    }

    @Test func aWindowPushedByTheOneBeforeItMovesOnRatherThanShrinking() {
        // The first keeps the left edge and reaches past the middle of the second.
        #expect(fit([0...378, 378...756, 756...1512], minimumWidths: [600, 500, 0])
            == columns([0...600, 600...1100, 1100...1512]))
    }

    @Test func windowsThatWouldBeSqueezedOutShareWhatIsLeft() {
        // The stubborn ones leave 112 pt for the second and fourth.
        #expect(fit([0...378, 378...756, 756...1134, 1134...1512], minimumWidths: [700, 0, 700, 0])
            == columns([0...700, 700...756, 756...1456, 1456...1512]))
        // Three behind one that covers the first of them, from either side.
        #expect(fit([0...378, 378...756, 756...1134, 1134...1512], minimumWidths: [1002, 0, 0, 0])
            == columns([0...1002, 1002...1172, 1172...1342, 1342...1512]))
        #expect(fit([0...378, 378...756, 756...1134, 1134...1512], minimumWidths: [0, 0, 0, 1002])
            == columns([0...170, 170...340, 340...510, 510...1512]))
    }

    @Test func aNarrowWindowThatWouldBeCoveredKeepsItsWidthWhenThereIsRoom() {
        // Growing both ways, the second would reach the right edge and cover the third.
        #expect(fit([0...1134, 1134...1260, 1260...1512], minimumWidths: [0, 656, 0])
            == columns([0...604, 604...1260, 1260...1512]))
    }

    @Test func windowsThatOnlyGiveWayAreNotEvenedOut() {
        // The middle one grows both ways by 61 pt, and each neighbor gives up that much.
        #expect(fit([0...756, 756...1134, 1134...1512], minimumWidths: [0, 500, 0])
            == columns([0...695, 695...1195, 1195...1512]))
    }

    @Test func aWindowAcrossAGapGivesWayOnlyOnceTheGapIsUsedUp() {
        #expect(fit([0...500, 600...1100], minimumWidths: [580, 0]) == columns([0...580, 600...1100]))
        #expect(fit([0...500, 600...1100], minimumWidths: [700, 0]) == columns([0...700, 700...1100]))
    }

    @Test func aWindowTooTallMissesOneThatGrewWiderBesideIt() {
        // Rows split at different heights: the wide bottom-left window comes under the top-right
        // one, which then grows down past its top edge.
        let wanted = [CGRect(x: 0, y: 33, width: 756, height: 474), CGRect(x: 0, y: 507, width: 756, height: 475),
                      CGRect(x: 756, y: 33, width: 756, height: 316), CGRect(x: 756, y: 349, width: 756, height: 633)]
        var actual = wanted
        actual[1].size.width = 900
        actual[2].size.height = 600
        #expect(LayoutFit.adjust(wanted: wanted, actual: actual, area: area)
            == [CGRect(x: 0, y: 33, width: 756, height: 474), CGRect(x: 0, y: 633, width: 900, height: 349),
                CGRect(x: 756, y: 33, width: 756, height: 600), CGRect(x: 900, y: 633, width: 612, height: 349)])
    }

    @Test func windowsThatOnlyFitOnceOneIsShorterAreFittedByHeightFirst() {
        // The second, third and last don't fit across. They needn't: the fourth keeps 450 pt of
        // height, which ends the third above the second. Widths first, the third covered the first.
        let wanted = grid([(0...252, 33...587), (0...252, 587...982), (252...630, 33...745), (252...630, 745...982),
                           (630...1134, 33...587), (630...1134, 587...982), (1134...1512, 33...982)])
        var actual = wanted
        actual[0].size.width = 293
        actual[1].size.width = 467
        actual[2].size.width = 596
        actual[3].size.height = 450
        actual[6].size.width = 530
        #expect(LayoutFit.adjust(wanted: wanted, actual: actual, area: area)
            == grid([(0...293, 33...587), (0...467, 587...982), (293...889, 33...532), (467...630, 532...982),
                     (889...982, 33...587), (630...982, 587...982), (982...1512, 33...982)]))
    }

    // MARK: Not enough room

    @Test func minimumsThatDontFitDontCoverAWindowThatShrank() {
        // The last three need 1552 pt. Moved left to overlap less, the second would hide the first.
        #expect(fit([0...504, 504...882, 882...1134, 1134...1512], minimumWidths: [0, 628, 392, 532])
            == columns([0...379, 379...1007, 812...1204, 980...1512]))
    }

    @Test func minimumsAFewPointsTooWideOverlapByOnlyThat() {
        // 400, 392 and 728 pt come to 1520, 8 more than there is.
        #expect(fit([0...300, 400...700, 800...1512], minimumWidths: [400, 392, 728])
            == columns([0...400, 400...792, 784...1512]))
    }

    @Test func minimumsThatDontFitShareTheOverlapAndStayOnTheDisplay() {
        #expect(fit([0...504, 504...1008, 1008...1512], minimumWidths: [700, 700, 700])
            == columns([0...700, 406...1106, 812...1512]))
    }

    @Test func aGridThatFitsNeitherWayIsFittedByWidthFirst() {
        // The top two overlap whatever the bottom left one does with its height.
        let wanted = grid([(0...756, 33...507), (756...1512, 33...507), (0...756, 507...982), (756...1512, 507...982)])
        var actual = wanted
        actual[0].size.width = 900
        actual[1].size.width = 900
        actual[2].size.height = 600
        #expect(LayoutFit.adjust(wanted: wanted, actual: actual, area: area)
            == grid([(0...900, 33...382), (612...1512, 33...382), (0...756, 382...982), (756...1512, 507...982)]))
    }

    @Test func aWindowWithNoRoomLeftStaysOnTheDisplay() {
        // It would otherwise be sent past the right edge.
        #expect(fit([0...756, 756...1512], minimumWidths: [1800, 0]) == columns([0...1800, 756...1512]))
        #expect(fit([0...756, 756...1512], minimumWidths: [0, 1800]) == columns([0...756, 0...1800]))
    }

    // MARK: Left alone

    @Test func windowsSavedOverlappingStillOverlap() {
        // The second lay over the first and the third when it was saved.
        #expect(fit([0...756, 600...1000, 756...1512], minimumWidths: [900, 500, 0])
            == columns([0...900, 550...1050, 900...1512]))
    }

    @Test func aWindowSavedPartlyOffTheDisplayStaysThere() {
        #expect(fit([-200...400, 1200...1700], minimumWidths: [0, 0]) == columns([-200...400, 1200...1700]))
        #expect(fit([-200...400, 900...1512], minimumWidths: [0, 700]) == columns([-200...400, 812...1512]))
    }

    @Test func sizesAFewPointsOffArentMinimums() {
        let wanted = columns([0...756, 756...1134, 1134...1512])
        // Terminals round to whole character cells, up or down.
        let actual = columns([0...768, 756...1128, 1134...1512])
        #expect(LayoutFit.adjust(wanted: wanted, actual: actual, area: area) == wanted)
        // One still gives way to a neighbor.
        #expect(LayoutFit.adjust(wanted: wanted, actual: columns([0...764, 756...1256, 1134...1512]), area: area)
            == columns([0...695, 695...1195, 1195...1512]))
    }

    // MARK: Once more, for a minimum seen only after giving way

    /// The second column kept 500 pt, so the first was asked for 695 and the third for 317.
    let threeColumns: [ClosedRange<CGFloat>] = [0...756, 756...1134, 1134...1512]
    let threeFitted: [ClosedRange<CGFloat>] = [0...695, 695...1195, 1195...1512]

    func correct(_ wanted: [ClosedRange<CGFloat>], fitted: [ClosedRange<CGFloat>], took: [ClosedRange<CGFloat>]) -> [CGRect]? {
        LayoutFit.correction(wanted: columns(wanted), fitted: columns(fitted), actual: columns(took), area: area)
    }

    @Test func aNeighborThatRefusesToGiveWayPushesTheOthersAlong() {
        #expect(correct(threeColumns, fitted: threeFitted, took: [0...720, 695...1195, 1195...1512])
            == columns([0...720, 720...1220, 1220...1512]))
        #expect(LayoutFit.correction(wanted: turned(columns(threeColumns)), fitted: turned(columns(threeFitted)),
                                     actual: turned(columns([0...720, 695...1195, 1195...1512])), area: turned([area])[0])
            == turned(columns([0...720, 720...1220, 1220...1512])), "rows, as columns")
    }

    @Test func aNeighborPushedOffTheDisplayComesBackOntoIt() {
        // The last refuses 317 and keeps 400: over the edge, though it covers nothing.
        #expect(correct(threeColumns, fitted: threeFitted, took: [0...695, 695...1195, 1195...1595])
            == columns([0...612, 612...1112, 1112...1512]))
        // No room for 500, 500 and 1100.
        #expect(correct(threeColumns, fitted: threeFitted, took: [0...695, 695...1195, 1195...2295]) == nil)
        // A few points over, as a terminal rounding to whole cells: left alone.
        #expect(correct(threeColumns, fitted: threeFitted, took: [0...695, 695...1195, 1195...1520]) == nil)
    }

    @Test func aWindowSavedPartlyOffTheDisplayIsLeftThere() {
        let wanted = threeColumns + [1400...1700]
        #expect(correct(wanted, fitted: threeFitted + [1400...1700], took: threeFitted + [1400...1700]) == nil)
    }

    @Test func aCorrectionKeepsWindowsSavedOverlapping() {
        // The last lay over the first when it was saved.
        #expect(correct(threeColumns + [300...600], fitted: threeFitted + [300...600], took: [0...720, 695...1195, 1195...1512, 300...600])
            == columns([0...720, 720...1220, 1220...1512, 300...600]))
        // This one lay over the third, partly off the display.
        #expect(correct(threeColumns + [1300...1700], fitted: threeFitted + [1300...1700], took: [0...720, 695...1195, 1195...1512, 1300...1700])
            == columns([0...720, 720...1220, 1220...1512, 1300...1700]))
    }

    @Test func nothingIsCorrectedWithoutANewMinimum() {
        #expect(correct(threeColumns, fitted: threeFitted, took: threeFitted) == nil)
        #expect(correct(threeColumns, fitted: threeFitted, took: [0...703, 695...1195, 1195...1512]) == nil, "a terminal rounding up")
        // The second took its size but not its place.
        #expect(correct(threeColumns, fitted: threeFitted, took: [0...695, 500...1000, 1195...1512]) == nil)
        // These overlapped after fitting because there was no room, not for a new minimum.
        #expect(correct([0...756, 756...1512], fitted: [0...900, 712...1512], took: [0...900, 712...1512]) == nil)
    }

    @Test func nothingIsCorrectedWhenItOnlyOverlapsAWindowSavedOverIt() {
        // The second keeps 400, on the display, and only overlaps the last, which lay over it.
        #expect(correct([0...500, 500...900, 700...1400], fitted: [0...600, 600...900, 700...1400],
                        took: [0...600, 600...1000, 700...1400]) == nil)
    }

    @Test func nothingIsCorrectedWhenItWouldntHelp() {
        // 650 and 900 pt don't fit side by side.
        #expect(correct([0...756, 756...1512], fitted: [0...612, 612...1512], took: [0...650, 612...1512]) == nil)
        // 720 and 780 pt do, with 12 pt left for the third.
        #expect(correct(threeColumns, fitted: [0...555, 555...1335, 1335...1512], took: [0...720, 555...1335, 1335...1512]) == nil)
        // The first needs 1100 pt, and the second its 500.
        #expect(correct(threeColumns, fitted: threeFitted, took: [0...1100, 695...1195, 1195...1512]) == nil)
        // The widths would fit, but the first is taller than the display.
        var fitted = columns(threeFitted), took = columns([0...720, 695...1195, 1195...1512])
        fitted[0].size.height = 1000
        took[0].size.height = 1000
        #expect(LayoutFit.correction(wanted: columns(threeColumns), fitted: fitted, actual: took, area: area) == nil)
    }
}
