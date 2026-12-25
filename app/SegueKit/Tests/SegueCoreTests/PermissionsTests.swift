import CoreGraphics
import Foundation
import Testing
@testable import SegueCore

@Suite struct PermissionsTests {
    let none = PermissionStatus(accessibility: false, inputMonitoring: false, screenRecording: false)
    let control = PermissionStatus(accessibility: true, inputMonitoring: true, screenRecording: false)
    let all = PermissionStatus(accessibility: true, inputMonitoring: true, screenRecording: true)

    @Test func controlComesFirst() {
        #expect(PermissionsFlow.step(for: none, screenRecordingSkipped: false) == .control)
        #expect(PermissionsFlow.step(for: none, screenRecordingSkipped: true) == .control)
    }

    @Test func screenRecordingIsOptional() {
        #expect(PermissionsFlow.step(for: control, screenRecordingSkipped: false) == .screenRecording)
        #expect(PermissionsFlow.step(for: control, screenRecordingSkipped: true) == .done)
        #expect(PermissionsFlow.step(for: all, screenRecordingSkipped: false) == .done)
    }

    @Test func paneNamesFollowTheOS() {
        #expect(PermissionKind.control.paneName(macOSMajor: 26) == L("Accessibility"))
        #expect(PermissionKind.control.paneName(macOSMajor: 27) == L("Device Control and Data Access"))
    }

    @Test func warnings() {
        #expect(PermissionsFlow.warnings(for: all, macOSMajor: 27).isEmpty)
        // Screen Recording is optional, so its absence isn't a warning.
        #expect(PermissionsFlow.warnings(for: control, macOSMajor: 27).isEmpty)
        #expect(PermissionsFlow.warnings(for: none, macOSMajor: 27).count == 1)
        #expect(PermissionsFlow.warnings(for: none, macOSMajor: 27).first?.contains(L("Device Control and Data Access")) == true)
    }
}

@Suite struct PermissionGuideTests {
    @Test func paneTitlesMatchSystemSettings() {
        #expect(PermissionKind.control.settingsPaneTitle(macOSMajor: 26) == L("Accessibility"))
        #expect(PermissionKind.control.settingsPaneTitle(macOSMajor: 27) == L("Device Control and Data Access"))
        #expect(PermissionKind.screenRecording.settingsPaneTitle(macOSMajor: 27) == L("Screen & System Audio Recording"))
    }

    let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
    let helper = CGSize(width: 300, height: 260)

    @Test func sitsRightOfSettingsWhenThereIsRoom() {
        let settings = CGRect(x: 200, y: 200, width: 715, height: 600)
        let p = PermissionGuide.helperOrigin(helper: helper, settings: settings, visible: screen)
        #expect(p.x == settings.maxX + 12)
        #expect(p.y == settings.maxY - 52 - helper.height)
    }

    @Test func movesLeftThenBelowThenInside() {
        let rightEdge = CGRect(x: 700, y: 200, width: 715, height: 600)
        #expect(PermissionGuide.helperOrigin(helper: helper, settings: rightEdge, visible: screen).x == CGFloat(388))

        let wide = CGRect(x: 100, y: 400, width: 1300, height: 500)
        let below = PermissionGuide.helperOrigin(helper: helper, settings: wide, visible: screen)
        #expect(below.y == CGFloat(128))
        #expect(below.x == wide.midX - CGFloat(150))

        let full = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let inside = PermissionGuide.helperOrigin(helper: helper, settings: full, visible: screen)
        #expect(inside == CGPoint(x: 12, y: 12))
    }

    @Test func staysOnScreen() {
        // A short window at the bottom: beside it, the helper would hang below the screen.
        let low = CGRect(x: 100, y: 0, width: 600, height: 200)
        let p = PermissionGuide.helperOrigin(helper: helper, settings: low, visible: screen)
        #expect(p == CGPoint(x: low.maxX + 12, y: 0))
    }

    @Test func flipsWindowServerRects() {
        let r = PermissionGuide.appKitRect(fromWindowServer: CGRect(x: 10, y: 20, width: 100, height: 50), primaryHeight: 944)
        #expect(r == CGRect(x: 10, y: 944 - 70, width: 100, height: 50))
    }
}

@Suite struct SetupScreenTests {
    let none = PermissionStatus(accessibility: false, inputMonitoring: false, screenRecording: false)
    let control = PermissionStatus(accessibility: true, inputMonitoring: true, screenRecording: false)
    let all = PermissionStatus(accessibility: true, inputMonitoring: true, screenRecording: true)

    func screen(_ status: PermissionStatus, _ requested: Set<PermissionKind> = [], skipped: Bool = false,
                revoked: Bool = false) -> SetupScreen {
        SetupScreen.make(status: status, requested: requested, screenRecordingSkipped: skipped, revoked: revoked, macOSMajor: 27)
    }

    @Test func controlFirstWithOneMainAction() {
        let s = screen(none)
        #expect(s.stage == .control)
        #expect(s.primary == .openSettings)
        #expect(s.secondary == [.notNow])
        #expect(s.body.contains(L("Device Control and Data Access")))
        #expect(s.progress == L("Step 1 of 2"))
        #expect(!s.waiting)
    }

    @Test func controlWaitsOnceAsked() {
        let s = screen(none, [.control])
        #expect(s.waiting)
        #expect(s.primary == .openSettings)
        #expect(s.secondary.contains(.relaunch))
    }

    @Test func revokedSaysSo() {
        #expect(screen(none, revoked: true).title == L("Segue lost its permission"))
        #expect(screen(none).title == L("Command your workspace from the keyboard"))
    }

    @Test func screenRecordingIsOptionalAndThenRelaunches() {
        let s = screen(control)
        #expect(s.stage == .screenRecording)
        #expect(s.secondary.contains(.skip))
        let asked = screen(control, [.control, .screenRecording])
        #expect(asked.primary == .relaunch)
        #expect(asked.secondary == [.openSettings, .skip])
    }

    @Test func readyOnceControlIsOnAndPreviewsAreOnOrSkipped() {
        #expect(screen(all).stage == .ready)
        #expect(screen(all).progress == nil)
        let skipped = screen(control, skipped: true)
        #expect(skipped.stage == .ready)
        #expect(skipped.body == L("Try these keys. Window previews are off; turn them on any time from the menu bar."))
        #expect(skipped.primary == .done)
    }
}

@Suite struct HelperScreenTests {
    @Test func startsWithTheTileAndNoButtons() {
        let s = HelperScreen.make(kind: .control, granted: false, drop: nil, stalled: false)
        #expect(s.showsTile)
        #expect(s.actions.isEmpty)
        #expect(s.headline == L("Drag Segue into the list"))
    }

    @Test func offersTheFallbackOnlyAfterTrouble() {
        // It can't tell "not in the list" from "on but not applied yet", so it offers both.
        #expect(HelperScreen.make(kind: .control, granted: false, drop: nil, stalled: true).actions == [.addForMe, .relaunch])
        #expect(HelperScreen.make(kind: .control, granted: false, drop: .missed, stalled: false).actions == [.addForMe])
    }

    @Test func afterADropAndNoGrantOffersRelaunchNotAdd() {
        // Segue is in the list: asking macOS to add it would only open Settings again.
        let s = HelperScreen.make(kind: .control, granted: false, drop: .landed, stalled: true)
        #expect(s.actions == [.relaunch])
        #expect(s.headline == L("Switch already on?"))
    }

    @Test func afterADropAsksForTheSwitch() {
        let control = HelperScreen.make(kind: .control, granted: false, drop: .landed, stalled: false)
        #expect(!control.showsTile)
        #expect(control.waiting)
        #expect(control.actions.isEmpty)
        let screen = HelperScreen.make(kind: .screenRecording, granted: false, drop: .landed, stalled: false)
        #expect(screen.detail == L("Then choose Quit & Reopen when macOS asks."))
        #expect(screen.actions == [.relaunch])
    }

    @Test func grantedOffersPreviewsThenFinishes() {
        #expect(HelperScreen.make(kind: .control, granted: true, drop: nil, stalled: false).actions == [.addPreviews, .skip])
        #expect(HelperScreen.make(kind: .screenRecording, granted: true, drop: .landed, stalled: false).actions == [.done])
    }

    @Test func aDropCountsOnlyOverSettings() {
        let settings = CGRect(x: 100, y: 100, width: 700, height: 600)
        #expect(HelperScreen.drop(accepted: true, at: CGPoint(x: 400, y: 400), settings: settings) == .landed)
        // Accepted by Finder or the Desktop: a copy, not a drop on the list.
        #expect(HelperScreen.drop(accepted: true, at: CGPoint(x: 20, y: 20), settings: settings) == .missed)
        #expect(HelperScreen.drop(accepted: false, at: CGPoint(x: 400, y: 400), settings: settings) == .missed)
        #expect(HelperScreen.drop(accepted: true, at: CGPoint(x: 400, y: 400), settings: nil) == .missed)
    }

    @Test func knowsWhichSideItLandedOn() {
        let settings = CGRect(x: 100, y: 100, width: 700, height: 600)
        #expect(PermissionGuide.side(of: CGRect(x: 812, y: 300, width: 260, height: 200), settings: settings) == .right)
        #expect(PermissionGuide.side(of: CGRect(x: 0, y: 300, width: 88, height: 200), settings: settings) == .left)
        #expect(PermissionGuide.side(of: CGRect(x: 300, y: 0, width: 260, height: 90), settings: settings) == .other)
    }
}

/// The Japanese strings ship in SegueCore's bundle and are found there, not in the app's.
@Suite struct LocalizationTests {
    @Test func japaneseIsInTheModuleBundle() {
        #expect(Bundle.module.localizations.contains("ja"))
        let skip = LocalizedStringResource("Skip", locale: Locale(identifier: "ja"), bundle: .atURL(Bundle.module.bundleURL))
        #expect(String(localized: skip) == "スキップ")
    }

    @Test func listsFollowSegueLanguage() {
        #expect(localizedList(["Chrome"]) == "Chrome")
        #expect(localizedList([]) == "")
    }
}


@Suite struct AppLanguageTests {
    @Test func readsSegueOwnLanguageList() {
        #expect(AppLanguage(appleLanguages: nil) == .system)
        #expect(AppLanguage(appleLanguages: []) == .system)
        #expect(AppLanguage(appleLanguages: ["ja"]) == .japanese)
        #expect(AppLanguage(appleLanguages: ["ja-JP", "en"]) == .japanese)
        #expect(AppLanguage(appleLanguages: ["en-GB"]) == .english)
        // A language Segue doesn't have shows as the Mac's, since that's what Segue falls back to.
        #expect(AppLanguage(appleLanguages: ["fr"]) == .system)
    }

    @Test func storesWhatItReads() {
        #expect(AppLanguage.system.appleLanguages == nil)
        for language in AppLanguage.allCases {
            #expect(AppLanguage(appleLanguages: language.appleLanguages) == language)
        }
    }
}
