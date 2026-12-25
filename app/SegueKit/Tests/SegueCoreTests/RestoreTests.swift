import CoreGraphics
import Foundation
import Testing
@testable import SegueCore

private func window(_ id: WindowID, _ app: String, _ title: String, pid: Int32 = 100, otherDesktop: Bool = false) -> WindowInfo {
    WindowInfo(id: id, pid: pid, appName: app, bundleID: app, title: title, frame: .zero, isMinimized: false,
               isAppHidden: false, isOnScreen: !otherDesktop, hasAccessibilityElement: !otherDesktop)
}

private func slot(_ app: String, _ title: String, from id: WindowID? = nil, pid: Int32 = 100) -> Workspace.Slot {
    .init(bundleID: app, appPath: "/Applications/\(app).app", appName: app, title: title,
          unitFrame: CGRect(x: 0, y: 0, width: 1, height: 1), display: "DELL", window: id.map { LiveWindow(id: $0, pid: pid) })
}

private func server(_ id: WindowID, pid: Int32 = 100, onScreen: Bool = true) -> ServerWindow {
    ServerWindow(id: id, pid: pid, ownerName: "", title: nil, bounds: .zero, isOnScreen: onScreen)
}

/// A slot goes back to the very window it was saved from, while that's open.
@Suite struct LiveWindowTests {
    // Two projects in the same three apps, saved an hour ago: since then another file, another
    // page and another command.
    let storefront = [slot("Zed", "storefront — Cart.swift", from: 11), slot("Chrome", "Storefront staging", from: 12),
                      slot("Terminal", "storefront — -zsh — 120×40", from: 13)]
    let billing = [slot("Zed", "billing — Invoice.swift", from: 21), slot("Chrome", "Billing dashboard", from: 22),
                   slot("Terminal", "billing — -zsh — 120×40", from: 23)]
    let storefrontNow = [window(11, "Zed", "storefront — Checkout.swift"), window(12, "Chrome", "Fix cart rounding · Pull Request #42"),
                         window(13, "Terminal", "storefront — node — 120×40")]
    let billingNow = [window(21, "Zed", "billing — Receipt.swift"), window(22, "Chrome", "Stripe API reference"),
                      window(23, "Terminal", "billing — npm — 120×40")]

    @Test func eachProjectGetsItsOwnWindowsBackWhicheverWasUsedLast() {
        for windows in [storefrontNow + billingNow, billingNow + storefrontNow] {
            #expect(SlotMatcher.plan(storefront, windows: windows).place == [0: 11, 1: 12, 2: 13])
            #expect(SlotMatcher.plan(billing, windows: windows).place == [0: 21, 1: 22, 2: 23])
        }
    }

    @Test func theSavedWindowWinsOverAnotherThatNowHasItsTitle() {
        let windows = [window(22, "Chrome", "Storefront staging"), window(12, "Chrome", "New Tab")]
        #expect(SlotMatcher.match([slot("Chrome", "Storefront staging", from: 12)], windows: windows) == [0: 12])
    }

    @Test func windowsWithTheSameTitleKeepTheirPlaces() {
        let slots = [slot("Chrome", "New Tab", from: 1), slot("Chrome", "New Tab", from: 2)]
        #expect(SlotMatcher.match(slots, windows: [window(2, "Chrome", "New Tab"), window(1, "Chrome", "New Tab")]) == [0: 1, 1: 2])
    }

    @Test func aSlotForAnyWindowOfItsAppLeavesTheSavedOneAlone() {
        let slots = [slot("Chrome", ""), slot("Chrome", "Storefront staging", from: 12)]
        #expect(SlotMatcher.match(slots, windows: [window(12, "Chrome", "New Tab"), window(9, "Chrome", "News")]) == [0: 9, 1: 12])
    }

    @Test func aSavedWindowOnAnotherDesktopIsLeftThere() {
        let plan = SlotMatcher.plan([slot("Chrome", "Storefront staging", from: 12)],
                                    windows: [window(22, "Chrome", "Storefront staging"), window(12, "Chrome", "New Tab", otherDesktop: true)])
        #expect(plan.place.isEmpty)
        #expect(plan.elsewhere == [0])
    }

    @Test func aWindowOfTheAppOpenedAgainOrOfAnotherAppDoesntPassForIt() {
        // The same number, but another process or app: the title decides, as before.
        let saved = [slot("Chrome", "Storefront staging", from: 12)]
        #expect(SlotMatcher.match(saved, windows: [window(12, "Chrome", "New Tab", pid: 200),
                                                   window(30, "Chrome", "Storefront staging", pid: 200)]) == [0: 30])
        #expect(SlotMatcher.match(saved, windows: [window(12, "Zed", "Storefront staging")]).isEmpty)
    }

    // MARK: Picking them

    @Test func theComposerKeepsAChosenWindowAndNotAChosenApp() {
        let open = [window(12, "Chrome", "Storefront staging")]
        func pick(_ source: ComposerPick.Source, _ title: String) -> ComposerPick {
            ComposerPick(source: source, bundleID: "Chrome", appPath: "/Applications/Chrome.app", appName: "Chrome", title: title)
        }
        var composer = ComposerState()
        _ = composer.open()
        _ = composer.add(pick(.window(12), "Storefront staging"))
        _ = composer.handle(.add)
        _ = composer.add(pick(.app, ""))
        _ = composer.handle(.add)
        _ = composer.add(pick(.window(13), "Closed since"))
        let slots = ComposerState.slots(composer.ghosts, display: "DELL", windows: open)
        #expect(slots.map(\.window) == [LiveWindow(id: 12, pid: 100), nil, nil])
    }

    // MARK: Keeping and forgetting them

    let dell = DisplayKey(name: "DELL", size: CGSize(width: 2560, height: 1440))
    let laptop = DisplayKey(name: "Built-in", size: CGSize(width: 1512, height: 982))

    func store(_ workspaces: Workspace...) -> WorkspaceStore {
        var store = WorkspaceStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("segue-live-\(UUID()).json"))
        for w in workspaces { store.set(w) }
        return store
    }

    func windows(_ store: WorkspaceStore, _ n: Int, on display: DisplayKey) -> [WindowID?]? {
        store.workspaces[n]?.narrowed(to: display).workspace.slots.map { $0.window?.id }
    }

    @Test func theyAreNeverWrittenToDisk() throws {
        var saved = Workspace(number: 1, slots: storefront, savedAt: Date(timeIntervalSince1970: 0), display: dell)
        saved.save([slot("Zed", "storefront", from: 987_654, pid: 876_543)], on: laptop, at: Date(timeIntervalSince1970: 100))
        let s = store(saved)
        defer { try? FileManager.default.removeItem(at: s.url) }
        try s.save()
        let text = try String(contentsOf: s.url, encoding: .utf8)
        #expect(!text.contains("987654") && !text.contains("876543") && !text.contains("window"))
        let read = WorkspaceStore(url: s.url)
        #expect(windows(read, 1, on: dell) == [nil, nil, nil])
        #expect(windows(read, 1, on: laptop) == [nil])
        #expect(read.workspaces[1]?.slots.map(\.title) == ["storefront"])
    }

    @Test func aClosedWindowIsForgottenAndTheOthersKept() {
        var s = store(Workspace(number: 1, slots: storefront, savedAt: Date(), display: dell),
                      Workspace(number: 2, slots: billing, savedAt: Date(), display: dell))
        let open = [storefrontNow[0], storefrontNow[2]] + billingNow
        let forgot = s.forgetClosedWindows(open, existing: { [] })
        #expect(forgot)
        #expect(windows(s, 1, on: dell) == [11, nil, 13])
        #expect(windows(s, 2, on: dell) == [21, 22, 23])
        // Seen again under the same number, it's not the saved one any more.
        let again = s.forgetClosedWindows(storefrontNow + billingNow, existing: { [] })
        #expect(!again)
        #expect(windows(s, 1, on: dell) == [11, nil, 13])
    }

    @Test func anAppThatQuitTakesItsWindowsWithIt() {
        var s = store(Workspace(number: 1, slots: storefront, savedAt: Date(), display: dell))
        let forgot = s.forgetClosedWindows([storefrontNow[0], window(12, "Chrome", "Storefront staging", pid: 200), storefrontNow[2]],
                                           existing: { [server(12, pid: 200)] })
        #expect(forgot)
        #expect(windows(s, 1, on: dell) == [11, nil, 13])
    }

    @Test func aWindowTheListMissesForAMomentIsKept() {
        // Its app answered mid-change, or it's going into full screen, when it isn't even on
        // screen for half a second. The Window Server still has it.
        for onScreen in [true, false] {
            var s = store(Workspace(number: 1, slots: storefront, savedAt: Date(), display: dell))
            let forgot = s.forgetClosedWindows([storefrontNow[0], storefrontNow[2]], existing: { [server(12, onScreen: onScreen)] })
            #expect(!forgot)
            #expect(windows(s, 1, on: dell) == [11, 12, 13])
        }
    }

    @Test func theyFollowTheWorkspaceThroughRenumberingReplacingAndDeleting() {
        var s = store(Workspace(number: 1, slots: storefront, savedAt: Date(timeIntervalSince1970: 0), display: dell),
                      Workspace(number: 2, slots: billing, savedAt: Date(timeIntervalSince1970: 0), display: dell))
        s.renumber(1, to: 2)
        #expect(windows(s, 1, on: dell) == [21, 22, 23])
        #expect(windows(s, 2, on: dell) == [11, 12, 13])

        // Replaced on the laptop only: each display has its own.
        var moved = s.workspaces[2]!
        moved.save([slot("Zed", "storefront", from: 31)], on: laptop, at: Date(timeIntervalSince1970: 100))
        s.set(moved)
        #expect(windows(s, 2, on: laptop) == [31])
        #expect(windows(s, 2, on: dell) == [11, 12, 13])
        moved.save([slot("Zed", "storefront", from: 41)], on: dell, at: Date(timeIntervalSince1970: 200))
        s.set(moved)
        #expect(windows(s, 2, on: dell) == [41])

        // A new workspace under a deleted one's number has none of its windows.
        s.remove(2)
        s.set(Workspace(number: 2, slots: [slot("Zed", "")], savedAt: Date(), display: dell))
        #expect(windows(s, 2, on: dell) == [nil])
    }
}

/// What the pill says after bringing a workspace back, and when it counts as done.
@Suite struct RestoreOutcomeTests {
    let workspace = Workspace(number: 2, slots: [slot("Zed", ""), slot("Chrome", ""), slot("Slack", "")], savedAt: Date())

    func outcome(_ results: [Int: RestoreOutcome.Result], fittedFrom: String? = nil) -> RestoreOutcome {
        RestoreOutcome(workspace, results: results, fittedFrom: fittedFrom)
    }

    @Test func onlyEveryWindowInPlaceIsComplete() {
        #expect(outcome([0: .placed, 1: .placed, 2: .placed]).isComplete)
        #expect(!outcome([:]).isComplete)
        #expect(!outcome([0: .placed, 1: .placed]).isComplete)
        #expect(!RestoreOutcome(Workspace(number: 2, slots: [], savedAt: Date()), results: [:]).isComplete)
        for result in [RestoreOutcome.Result.elsewhere, .notChosen, .fullScreen, .inaccessible, .failed] {
            #expect(!outcome([0: .placed, 1: .placed, 2: result]).isComplete)
        }
    }

    @Test func theWindowsThatArentBackAreNamed() {
        #expect(outcome([0: .placed, 1: .placed, 2: .placed]).text(order: [2, 1]) == nil)
        #expect(outcome([0: .placed, 1: .elsewhere]).text(order: [2, 1])
            == "Workspace 2: Chrome on another desktop; no window for Slack; retry with ⌥ Tab, then ←")
        #expect(outcome([0: .fullScreen, 1: .inaccessible, 2: .failed]).text(order: [2])
            == "Workspace 2: Zed in full screen; couldn't place Chrome, Slack; retry with ⌥ Tab")
        #expect(outcome([0: .placed, 1: .notChosen, 2: .placed]).text(order: [2])
            == "Workspace 2: no window chosen for Chrome; retry with ⌥ Tab")
        #expect(outcome([:]).text(order: [2]) == "Workspace 2: no window for Chrome, Slack, Zed; retry with ⌥ Tab")
    }

    @Test func aWindowLeftWhereItIsOnPurposeIsntAFailure() {
        #expect(!outcome([0: .placed, 1: .notChosen, 2: .elsewhere]).isFailure)
        #expect(outcome([0: .placed, 1: .placed]).isFailure)
        #expect(outcome([0: .placed, 1: .placed, 2: .fullScreen]).isFailure)
    }

    @Test func savingAFittedLayoutIsOfferedOnlyWithEveryWindowThere() {
        #expect(outcome([0: .placed, 1: .placed, 2: .placed], fittedFrom: "DELL").text(order: [2])
            == "Workspace 2: fitted from DELL · S on its card saves this display's layout")
        #expect(outcome([0: .placed, 1: .placed], fittedFrom: "DELL").text(order: [2])
            == "Workspace 2: no window for Slack; retry with ⌥ Tab")
    }

    @Test func askingForAnotherMeanwhileIsAnswered() {
        #expect(RestoreOutcome.busyText(2, declined: 3) == "Still bringing back workspace 2… Choose 3 again after that")
        #expect(RestoreOutcome.busyText(2, declined: nil) == "Still bringing back workspace 2…")
        #expect(RestoreOutcome.declinedText(3, order: [2, 3, 1]) == "Workspace 3: not brought back; retry with ⌥ Tab")
        #expect(RestoreOutcome.declinedText(3, order: [2, 1]) == nil, "deleted meanwhile")
    }

    /// The keys the pill names really do bring the workspace back.
    @Test(arguments: [[2], [2, 1], [2, 1, 3], [1, 2], [1, 2, 3]])
    func theKeysToTryAgainReachTheWorkspace(order: [Int]) throws {
        var switcher = WorkspaceSwitcherState()
        switcher.order = order
        _ = switcher.handle(.tab(backward: false), holdKeyDown: true)
        switch try #require(RestoreOutcome.retry(2, order: order)) {
        case "retry with ⌥ Tab": break
        case "retry with ⌥ Tab, then ←": _ = switcher.handle(.arrow(.left), holdKeyDown: true)
        case let other: Issue.record("unexpected keys: \(other)")
        }
        #expect(switcher.holdKeyReleased().contains(.restoreWorkspace(2)))
    }

    @Test func aWindowCountsAsPlacedOnlyAtThePlaceAndSizeItWasSentTo() {
        let target = CGRect(x: 756, y: 33, width: 756, height: 949)
        #expect(RestoreOutcome.Result.landing(target, at: target) == .placed)
        #expect(RestoreOutcome.Result.landing(CGRect(x: 756, y: 33, width: 748, height: 940), at: target) == .placed)
        // At the right corner, but it didn't grow.
        #expect(RestoreOutcome.Result.landing(CGRect(x: 756, y: 33, width: 400, height: 300), at: target) == .failed)
        #expect(RestoreOutcome.Result.landing(CGRect(x: 756, y: 33, width: 756, height: 900), at: target) == .failed)
        #expect(RestoreOutcome.Result.landing(CGRect(x: 0, y: 33, width: 1512, height: 949), at: target) == .failed)
        #expect(RestoreOutcome.Result.landing(CGRect(x: 756, y: 400, width: 756, height: 949), at: target) == .failed)
        #expect(RestoreOutcome.Result.landing(nil, at: target) == .inaccessible)
    }
}

/// Which windows are clear, and what's asked about the others.
/// After Segue restarts no slot has its window any more: one brought back by its exact title does again.
@Suite struct RecognizedWindowTests {
    let saved = Workspace(number: 1, slots: [slot("Chrome", "Storefront staging"), slot("Zed", "storefront — Cart.swift"),
                                             slot("Notes", ""), slot("Slack", "general", from: 9)], savedAt: Date())
    let windows = [window(1, "Chrome", "Storefront staging", pid: 7), window(2, "Chrome", "Billing"),
                   window(3, "Zed", "storefront — Checkout.swift"), window(4, "Notes", ""), window(9, "Slack", "general")]

    @Test func onlyAnExactTitleIsRecognized() {
        // Not a changed title, a slot for any window of its app, or one that has its window.
        #expect(saved.recognized([0: 1, 1: 3, 2: 4, 3: 9], in: windows) == [0: LiveWindow(id: 1, pid: 7)])
    }

    @Test func aWindowTakingThePlaceOfOneThatsGoneIsRecognized() {
        let now = [window(10, "Slack", "general")]
        #expect(saved.recognized([3: 10], in: now) == [3: LiveWindow(id: 10, pid: 100)])
    }

    @Test func itComesBackUnaskedOnceItsTitleChanges() {
        var store = WorkspaceStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("segue-live-\(UUID()).json"))
        store.set(saved)
        let later = [window(2, "Chrome", "Billing"), window(1, "Chrome", "Pull Request #42", pid: 7)]
        #expect(SlotMatcher.resolve(store.workspaces[1]!.slots, windows: later).questions.map(\.slot) == [0])
        for (i, live) in saved.recognized([0: 1], in: windows) { store.keep(live, for: saved.slots[i], inWorkspace: 1) }
        let now = SlotMatcher.resolve(store.workspaces[1]!.slots, windows: later)
        #expect(now.matched == [0: 1])
        #expect(now.questions.isEmpty)
    }
}

@Suite struct RestoreRunTests {
    func run(_ slots: Workspace.Slot...) -> RestoreRun {
        RestoreRun(Workspace(number: 1, slots: slots, savedAt: Date()))
    }

    let tabs = [window(1, "Chrome", "New Tab"), window(2, "Chrome", "New Tab")]

    @Test func clearWindowsGoFirstAndTheUnclearOneIsAsked() {
        var r = run(slot("Zed", "storefront — Cart.swift"), slot("Chrome", "Storefront staging"))
        let placed = r.settle([window(8, "Chrome", "Stripe API reference"), window(9, "Chrome", "News"), window(5, "Zed", "Welcome")])
        #expect(placed == [0: 5])
        #expect(r.question == .init(slot: 1, candidates: [8, 9]))
    }

    @Test func nothingIsAskedWhenItsClear() {
        // The same title, most of its words, the only window, a slot for any window, a saved window.
        for (saved, open, expected) in [
            (slot("Chrome", "Inbox"), [window(1, "Chrome", "News"), window(2, "Chrome", "Inbox")], WindowID(2)),
            (slot("Chrome", "Inbox (3) - Mail"), [window(1, "Chrome", "News"), window(2, "Chrome", "Inbox (12) - Mail")], 2),
            (slot("Chrome", "Inbox"), [window(1, "Chrome", "News")], 1),
            (slot("Chrome", ""), tabs, 1),
            (slot("Chrome", "Inbox", from: 2), tabs, 2),
        ] {
            var r = run(saved)
            let placed = r.settle(open)
            #expect(placed == [0: expected])
            #expect(r.question == nil)
        }
        var none = run(slot("Chrome", "Inbox"))
        let placed = none.settle([])
        #expect(placed.isEmpty && none.question == nil && none.notChosen.isEmpty)
    }

    @Test func windowsWithTheSameTitleAreAskedAboutOnceAndNoneIsUsedTwice() {
        var r = run(slot("Chrome", "New Tab"), slot("Chrome", "New Tab"))
        let first = r.settle(tabs)
        #expect(first.isEmpty)
        #expect(r.question == .init(slot: 0, candidates: [1, 2]))
        #expect(r.laterSlots == [1])
        let chose = r.choose(2)
        #expect(chose)
        // The other has one window left, so it isn't asked about.
        let rest = r.settle(tabs)
        #expect(rest == [0: 2, 1: 1])
        #expect(r.question == nil)
    }

    @Test func aBetterMatchForAnotherSlotIsntOffered() {
        var r = run(slot("Chrome", "Storefront staging"), slot("Chrome", "Billing dashboard"))
        let placed = r.settle([window(3, "Chrome", "Billing dashboard"), window(1, "Chrome", "News"), window(2, "Chrome", "Docs")])
        #expect(placed == [1: 3])
        #expect(r.question == .init(slot: 0, candidates: [1, 2]))
        let stolen = r.choose(3)
        #expect(!stolen)
    }

    @Test func aSlotForAnyWindowWaitsForTheAnswer() {
        var r = run(slot("Chrome", ""), slot("Chrome", "Storefront staging"))
        let first = r.settle(tabs)
        #expect(first.isEmpty)
        #expect(r.question?.slot == 1)
        _ = r.choose(1)
        let rest = r.settle(tabs)
        #expect(rest == [0: 2, 1: 1])
    }

    @Test func aWindowTakenOnAnotherDesktopIsNeitherOfferedNorUsedAgain() {
        let open = [window(7, "Chrome", "Inbox", otherDesktop: true)] + tabs
        var r = run(slot("Chrome", "Inbox"), slot("Chrome", "Storefront staging"), slot("Chrome", "Billing dashboard"),
                    slot("Chrome", "Docs"))
        let first = r.settle(open)
        #expect(first.isEmpty)
        #expect(r.elsewhere == [0])
        #expect(r.question?.candidates == [1, 2])
        let stillOpen = r.refresh(open)
        #expect(stillOpen)
        #expect(r.question?.candidates == [1, 2])
        _ = r.choose(1)
        let second = r.settle(open)
        #expect(second == [1: 1, 2: 2])
        #expect(r.elsewhere == [0])
        #expect(r.question == nil)
    }

    @Test func windowsThatAreAllOnOtherDesktopsAreLeftThereUnasked() {
        var r = run(slot("Chrome", "Storefront staging"))
        let placed = r.settle([window(1, "Chrome", "News", otherDesktop: true), window(2, "Chrome", "Docs", otherDesktop: true)])
        #expect(placed.isEmpty)
        #expect(r.elsewhere == [0])
        #expect(r.question == nil)
    }

    @Test func choosingAWindowOnAnotherDesktopLeavesItThere() {
        let open = [window(1, "Chrome", "News"), window(2, "Chrome", "Docs", otherDesktop: true)]
        var r = run(slot("Chrome", "Storefront staging"))
        _ = r.settle(open)
        _ = r.choose(2)
        let placed = r.settle(open)
        #expect(placed.isEmpty)
        #expect(r.elsewhere == [0])
    }

    @Test func theQuestionKeepsUpWithTheWindows() {
        var r = run(slot("Chrome", "Storefront staging"))
        _ = r.settle(tabs + [window(3, "Chrome", "News")])
        // One closed, one opened, and another used last: the rows left keep their order.
        let open = [window(4, "Chrome", "Docs"), window(3, "Chrome", "News"), window(1, "Chrome", "New Tab")]
        let some = r.refresh(open)
        #expect(some)
        #expect(r.question?.candidates == [1, 3, 4])
        let gone = r.choose(2)
        #expect(!gone)
        let none = r.refresh([])
        #expect(!none)
        let placed = r.settle([])
        #expect(placed.isEmpty && r.question == nil && r.notChosen.isEmpty)
    }

    @Test func aTitleThatArrivesLateMakesItClear() {
        var r = run(slot("Chrome", "Storefront staging"))
        let early = r.settle([window(1, "Chrome", ""), window(2, "Chrome", "")])
        #expect(early.isEmpty && r.question != nil)
        let late = r.settle([window(1, "Chrome", "News"), window(2, "Chrome", "Storefront staging")])
        #expect(late == [0: 2])
        #expect(r.question == nil)
    }

    @Test func leavingAQuestionLeavesItsWindowsForTheNext() {
        var r = run(slot("Chrome", "Storefront staging"), slot("Chrome", "Billing dashboard"))
        _ = r.settle(tabs)
        r.skip()
        let placed = r.settle(tabs)
        #expect(placed.isEmpty)
        #expect(r.notChosen == [0])
        #expect(r.question == .init(slot: 1, candidates: [1, 2]))
    }

    @Test func leavingThemAllAsksNothingMore() {
        var r = run(slot("Chrome", "Storefront staging"), slot("Zed", "storefront"), slot("Chrome", ""))
        _ = r.settle(tabs)
        r.skipAll()
        // Two windows that could be the Zed slot's open just then.
        let placed = r.settle(tabs + [window(5, "Zed", "Welcome"), window(6, "Zed", "Untitled")])
        #expect(placed == [2: 1])
        #expect(r.question == nil)
        #expect(r.notChosen == [0, 1])
    }

    @Test func aChosenWindowComesBackUnaskedUntilItCloses() {
        let saved = Workspace(number: 1, slots: [slot("Chrome", "New Tab"), slot("Zed", "")], savedAt: Date())
        var store = WorkspaceStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("segue-live-\(UUID()).json"))
        store.set(saved)
        store.keep(LiveWindow(id: 2, pid: 100), for: saved.slots[0], inWorkspace: 1)
        #expect(SlotMatcher.resolve(store.workspaces[1]!.slots, windows: tabs).matched == [0: 2])
        store.forgetClosedWindows([tabs[0]], existing: { [] })
        #expect(SlotMatcher.resolve(store.workspaces[1]!.slots, windows: [tabs[0], window(3, "Chrome", "New Tab")]).questions.count == 1)
        // Saved again meanwhile, the answer isn't about this workspace any more.
        store.set(Workspace(number: 1, slots: [slot("Chrome", "Docs")], savedAt: Date()))
        store.keep(LiveWindow(id: 2, pid: 100), for: saved.slots[0], inWorkspace: 1)
        #expect(store.workspaces[1]!.slots.map(\.window) == [nil])
    }
}

@Suite struct WindowChooserTests {
    let windows = [window(1, "Chrome", "New Tab"), window(2, "Chrome", "Stripe API reference"), window(3, "Chrome", "News")]

    @Test func theKeyboardChooses() {
        var s = WindowChooserState(windows)
        #expect(s.selectedID == 1)
        _ = s.handle(.arrow(.down))
        _ = s.handle(.tab(backward: false))
        _ = s.handle(.arrow(.down))
        #expect(s.selectedID == 3, "it stops at the end")
        _ = s.handle(.tab(backward: true))
        let answer = s.handle(.enter)
        #expect(answer == .choose(2))
    }

    @Test func typingFiltersAndEscapeClearsBeforeItLeaves() {
        var s = WindowChooserState(windows)
        s.queryChanged("stripe")
        #expect(s.items == [2])
        #expect(s.selectedID == 2)
        let first = s.handle(.escape)
        #expect(first == nil)
        #expect(s.query.isEmpty && s.items == [1, 2, 3])
        let second = s.handle(.escape)
        #expect(second == .skip)
    }

    @Test func returnNeverChoosesAWindowThatTookAClosedOnesPlace() {
        var s = WindowChooserState(windows)
        s.refresh(Array(windows.dropFirst()))
        let answer = s.handle(.enter)
        #expect(answer == nil)
        _ = s.handle(.arrow(.down))
        #expect(s.selectedID == 2)
    }

    @Test func aTitleThatChangesIsSearchedAsItIsNow() {
        var s = WindowChooserState(windows)
        s.queryChanged("storefront")
        #expect(s.items.isEmpty)
        s.refresh([window(1, "Chrome", "Storefront staging")] + windows.dropFirst())
        #expect(s.items == [1])
    }
}
