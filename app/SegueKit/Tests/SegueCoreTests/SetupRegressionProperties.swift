import Foundation
import Testing
@testable import SegueCore

/// Bugs fixed in setup, the tour and Settings, each as a property of any input.
@Suite struct SetupRegressionProperties {
    /// Once Segue was in System Settings' list, the helper waited for good on a switch that
    /// was already on, offering only to add Segue again (2026-11-13).
    @Test(arguments: [PermissionKind.control, .screenRecording], [HelperScreen.Drop.landed, .missed, nil])
    func aStalledHelperAlwaysOffersAWayOn(kind: PermissionKind, drop: HelperScreen.Drop?) {
        let actions = HelperScreen.make(kind: kind, granted: false, drop: drop, stalled: true).actions
        #expect(!actions.isEmpty)
        if drop == .landed { #expect(actions == [.relaunch], "Segue is in the list already, so adding it does nothing") }
    }

    /// Restarting Segue partway ended the tour (2026-11-22). Whenever it stops, it picks up at
    /// the same step, or the next when that one was just done.
    @Test(arguments: Gen.seeds) func theTourPicksUpWhereItStopped(seed: UInt64) throws {
        var g = Gen(seed)
        let env = TourEnvironment(savedWorkspaces: [1, 2])
        var tour = Tour(env)
        for _ in 0..<g.int(0...25) {
            switch g.int(0...3) {
            case 0: tour.skip()
            case 1: tour.advance()
            default:
                tour.handle(g.pick([.windowSwitched, .launcherOpened, .launcherChose, .snapped, .assistOpened, .filledBeside,
                                    .workspaceSaved(2), .workspaceRestored(2)]), in: env)
            }
        }
        let saved = try JSONDecoder().decode(TourProgress.self, from: JSONEncoder().encode(tour.progress))
        var expected = tour
        expected.advance()

        let restarted = Tour(env, restoring: saved)
        #expect(restarted.phase == expected.phase)
        #expect(restarted.completed == tour.completed && restarted.skipped == tour.skipped)
        #expect(restarted.savedNumber == tour.savedNumber)

        // Started again with the permission off: the setup card, then the same step.
        guard !tour.isFinished else { return }
        var locked = Tour(TourEnvironment(hasControl: false), restoring: saved)
        #expect(expected.isFinished || locked.phase == .setup)
        locked.sync(env)
        #expect(locked.phase == expected.phase)
    }

    /// Segue's language was read as Same as Mac when macOS wrote it as ja_JP (2026-12-05).
    @Test(arguments: Gen.seeds) func aLanguageIsReadWhateverItsRegionAndSeparator(seed: UInt64) {
        var g = Gen(seed)
        let language = g.pick([AppLanguage.english, .japanese])
        let parts = [language.rawValue] + g.some(["Latn", "Jpan", "JP", "US", "GB"])
        let code = parts.dropFirst().reduce(parts[0]) { $0 + g.pick(["-", "_"]) + $1 }
        #expect(AppLanguage(appleLanguages: [code, "fr-FR"]) == language, "\(code)")
    }

    /// [, ] and \ couldn't be used in a hotkey (2026-12-05). Every key that types something,
    /// by its US key code, is kept as text that reads back.
    @Test(arguments: Array(0...9) + Array(11...35) + Array(37...47) + [49, 50] as [UInt32])
    func everyTypingKeyWorksInAHotkey(keyCode: UInt32) throws {
        for modifiers in [[.command], [.control, .option], [.shift, .command]] as [Set<HotkeySpec.Modifier>] {
            let spec = HotkeySpec(keyCode: keyCode, modifiers: modifiers)
            #expect(HotkeySpec.parse(try #require(spec.text)) == spec)
            #expect(!spec.description.contains("key \(keyCode)"))
        }
    }
}
