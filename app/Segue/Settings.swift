import Foundation
import SegueCore
import SegueUI

/// User defaults. Most are in the settings window (`SettingsController`),
/// which applies changes at once; `defaults write io.github.kkoichi276052.segue <key> <value>`
/// works too, with a relaunch.
///
/// - `TapHotkey` (string, default "option+space"): opens the switcher and keeps it open.
/// - `ShowDelayMs` (integer, default 100, 0–250): how long ⌥ Tab is held before the switcher shows.
/// - `KeepPanelOnScreen` (bool, default false): keep the panel on screen but transparent.
/// - `SnapLeftHotkey`, `SnapRightHotkey`, `SnapFullHotkey` (string, defaults "ctrl+command+h",
///   "ctrl+command+l", "ctrl+command+return"): snap the focused window; an empty string turns one off.
/// - `SnapTopLeftHotkey`, `SnapTopRightHotkey`, `SnapBottomLeftHotkey`, `SnapBottomRightHotkey`
///   (string, defaults "ctrl+command+u", "+i", "+j", "+k"): snap it to a quarter.
/// - `StashLeftHotkey`, `StashRightHotkey`, `StashTopHotkey`, `StashBottomHotkey` (string, defaults
///   "ctrl+option+h", "+l", "+k", "+j"): stash the focused window on that edge, then show and
///   hide it; an empty string turns one off.
/// - `ShiftSnapFills` (bool, default true): ⇧ with a snap key that leaves room (all but
///   ⌃⌘ return) snaps the window, or keeps it where that key already put it, then opens snap
///   assist beside it. The keys follow the snap keys; one that's another Segue key, or
///   already has ⇧, is skipped.
/// - `AssistHintsShown` (int), `AssistUsed` (bool): how often a snap has said that ⇧ with its key
///   adds a window beside it; it stops after three, or once snap assist has been used.
/// - `DisplayNextHotkey`, `DisplayPreviousHotkey` (string, defaults "ctrl+command+period",
///   "ctrl+command+comma"): move the focused window to the next or previous display, at the
///   same place and size as fractions of it; an empty string turns one off.
/// - `MoveWithModifiers` (bool, default false): move and resize the window under the pointer
///   while holding the modifiers below, with no click (also in the menu).
/// - `MoveModifiers`, `ResizeModifiers` (string, defaults "ctrl+option", "ctrl+option+shift"):
///   the modifiers that move and resize; only the exact set counts; an empty string turns one off.
/// - `FocusBehindOnClose` (bool, default true): when closing the focused window leaves its app
///   frontmost with no window, focus the window in front (also in Settings).
/// - `SearchBrowserTabs` (bool, default true): ⌥ Space search finds tabs in Safari and
///   Chrome-based browsers (also in Settings).
/// - `WorkspacePreview` (string, default "cards"): "large" shows a big map of the selected
///   workspace above smaller cards (also in the menu).
/// - `NavigationKeys` (string, default "hjkl"): four keys that move the selection during ⌥ Tab
///   and ⌘ Tab, as ← ↓ ↑ →; an empty string turns them off (also in Settings).
/// - `ShowMenuBarIcon` (bool, default true): show the menu bar item; while it's hidden it
///   still shows for a warning, and opening Segue again opens Settings (also in Settings).
/// - `AppleLanguages` (array, default none): Segue's language, ["en"] or ["ja"], as macOS's
///   per-app language setting stores it; none follows the Mac. Read when Segue starts (also in
///   Settings).
/// - `TourSeen` (bool, default false): the first-run tour was finished or ended, so the menu
///   doesn't offer it again (Settings › General still starts it).
/// - `TourProgress` (data): where a paused tour is, written on every change and
///   removed when it ends; a quit, a restart or ✕ keeps it, so the tour picks up there.
/// - `PreviewsNoteShows` (integer): how many times a switcher has said window previews are
///   off and where to turn them on; it stops at 3.
/// - `TourUnattendedLaunches` (integer): launches that opened a paused tour with nothing done
///   in it since; at 3 it stops opening at launch, and the menu still offers it.
/// - `AskToMoveToApplications` (bool, default true): at launch from outside an Applications
///   folder, offer to move Segue there; "Don't ask again" turns it off.
/// - `DebugKeyLog` (bool): log raw modifier and navigation keys (also in the Debug menu).
/// - `DebugDisableAXWindowID`, `DebugDisableSkyLight` (bool): pretend a private call is missing.
enum Settings {
    private static var defaults: UserDefaults { .standard }

    /// Set when the owner skips Screen Recording in the first-launch window.
    static var screenRecordingSkipped: Bool {
        get { defaults.bool(forKey: "ScreenRecordingSkipped") }
        set { defaults.set(newValue, forKey: "ScreenRecordingSkipped") }
    }

    /// Set while Screen Recording is being turned on, which needs a relaunch, so the setup
    /// window can say "ready" when Segue comes back. Cleared once it has.
    static var setupReadyPending: Bool {
        get { defaults.bool(forKey: "SetupReadyPending") }
        set { defaults.set(newValue, forKey: "SetupReadyPending") }
    }

    /// Whether launching from outside an Applications folder offers to move Segue there.
    static var asksToMoveToApplications: Bool {
        get { defaults.object(forKey: "AskToMoveToApplications") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "AskToMoveToApplications") }
    }

    /// Set once the first-run tour has been finished or ended, so the menu doesn't
    /// offer it again; Settings › General can still start it.
    static var tourSeen: Bool {
        get { defaults.bool(forKey: "TourSeen") }
        set { defaults.set(newValue, forKey: "TourSeen") }
    }

    /// Where a paused tour is; nil when there's none. Written on every change, so a
    /// restart (Segue's own, or macOS's Quit & Reopen) or a crash loses nothing.
    static var tourProgress: TourProgress? {
        get { defaults.data(forKey: "TourProgress").flatMap { try? JSONDecoder().decode(TourProgress.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: "TourProgress")
            } else {
                defaults.removeObject(forKey: "TourProgress")
            }
        }
    }

    /// How many times a switcher has shown the note that window previews are off.
    static var previewsNoteShows: Int {
        get { defaults.integer(forKey: "PreviewsNoteShows") }
        set { defaults.set(newValue, forKey: "PreviewsNoteShows") }
    }

    /// Launches that opened a paused tour with nothing done in it since.
    static var tourUnattendedLaunches: Int {
        get { defaults.integer(forKey: "TourUnattendedLaunches") }
        set {
            if newValue == 0 { defaults.removeObject(forKey: "TourUnattendedLaunches") } else { defaults.set(newValue, forKey: "TourUnattendedLaunches") }
        }
    }

    static let tapHotkeyKey = "TapHotkey"

    static var tapHotkeyText: String { defaults.string(forKey: tapHotkeyKey) ?? DefaultHotkeys.launcher }

    static var tapHotkey: HotkeySpec? { HotkeySpec.parse(tapHotkeyText) }

    static var showDelayMs: Int {
        get {
            guard defaults.object(forKey: "ShowDelayMs") != nil else { return 100 }
            return min(250, max(0, defaults.integer(forKey: "ShowDelayMs")))
        }
        set { defaults.set(min(250, max(0, newValue)), forKey: "ShowDelayMs") }
    }

    /// The navigation keys as written: "hjkl" unless changed; "" is off.
    static var navigationKeysText: String {
        get { defaults.string(forKey: "NavigationKeys") ?? NavigationKeys.vim.text }
        set { defaults.set(newValue, forKey: "NavigationKeys") }
    }

    /// The navigation keys in effect: the default when what was written isn't four keys.
    static var navigationKeys: NavigationKeys? {
        let text = navigationKeysText
        if text.isEmpty { return nil }
        return NavigationKeys(text) ?? .vim
    }

    /// Writes a hotkey or modifier text from the settings window; "" turns it off.
    static func setText(_ text: String, forKey key: String) {
        defaults.set(text, forKey: key)
    }

    /// The text of a snap hotkey: the default, or what was written; empty turns it off.
    static func snapHotkeyText(_ action: SnapAction) -> String {
        defaults.string(forKey: snapHotkeyKey(action)) ?? action.defaultHotkey
    }

    static func snapHotkeyKey(_ action: SnapAction) -> String {
        "Snap\(action.rawValue.prefix(1).uppercased() + action.rawValue.dropFirst())Hotkey"
    }

    static func stashHotkeyText(_ edge: StashEdge) -> String {
        defaults.string(forKey: stashHotkeyKey(edge)) ?? edge.defaultHotkey
    }

    static func stashHotkeyKey(_ edge: StashEdge) -> String {
        "Stash\(edge.rawValue.prefix(1).uppercased() + edge.rawValue.dropFirst())Hotkey"
    }

    /// Whether a snap still says that ⇧ with its key adds a window beside it: three
    /// times, until snap assist is used.
    static var showsAssistHint: Bool {
        !defaults.bool(forKey: "AssistUsed") && defaults.integer(forKey: "AssistHintsShown") < 3
    }

    static func assistHintShown() {
        defaults.set(defaults.integer(forKey: "AssistHintsShown") + 1, forKey: "AssistHintsShown")
    }

    static func assistUsed() {
        defaults.set(true, forKey: "AssistUsed")
    }

    /// The text of a move-to-display hotkey: the default, or what was written; empty turns it off.
    static func displayHotkeyText(backward: Bool) -> String {
        defaults.string(forKey: displayHotkeyKey(backward: backward)) ?? (backward ? DefaultHotkeys.previousDisplay : DefaultHotkeys.nextDisplay)
    }

    static func displayHotkeyKey(backward: Bool) -> String {
        backward ? "DisplayPreviousHotkey" : "DisplayNextHotkey"
    }

    /// Whether holding the move modifiers moves the window under the pointer. Off unless turned on.
    static var moveWithModifiers: Bool {
        get { defaults.bool(forKey: "MoveWithModifiers") }
        set { defaults.set(newValue, forKey: "MoveWithModifiers") }
    }

    static var moveModifiersText: String {
        get { defaults.string(forKey: "MoveModifiers") ?? "ctrl+option" }
        set { defaults.set(newValue, forKey: "MoveModifiers") }
    }

    static var resizeModifiersText: String {
        get { defaults.string(forKey: "ResizeModifiers") ?? "ctrl+option+shift" }
        set { defaults.set(newValue, forKey: "ResizeModifiers") }
    }

    /// Whether ⇧ with a snap key also opens snap assist beside the window. On unless turned off.
    static var shiftSnapFills: Bool {
        get { defaults.object(forKey: "ShiftSnapFills") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "ShiftSnapFills") }
    }

    /// Whether closing the focused window, leaving its app with none, focuses the window in front.
    /// On unless turned off.
    static var focusesBehindOnClose: Bool {
        get { defaults.object(forKey: "FocusBehindOnClose") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "FocusBehindOnClose") }
    }

    /// Whether ⌥ Space search finds browser tabs. On unless turned off.
    static var searchBrowserTabs: Bool {
        get { defaults.object(forKey: "SearchBrowserTabs") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "SearchBrowserTabs") }
    }

    static var keepPanelOnScreen: Bool { defaults.bool(forKey: "KeepPanelOnScreen") }

    static var workspacePreview: SwitcherModel.WorkspacePreview {
        get { defaults.string(forKey: "WorkspacePreview").flatMap(SwitcherModel.WorkspacePreview.init(rawValue:)) ?? .cards }
        set { defaults.set(newValue.rawValue, forKey: "WorkspacePreview") }
    }

    static var previewSize: SwitcherModel.PreviewSize {
        get { defaults.string(forKey: "WorkspacePreviewSize").flatMap(SwitcherModel.PreviewSize.init(rawValue:)) ?? .large }
        set { defaults.set(newValue.rawValue, forKey: "WorkspacePreviewSize") }
    }

    /// Whether the window switcher lists minimized windows. On unless turned off.
    static var showsMinimizedWindows: Bool {
        get { defaults.object(forKey: "ShowMinimizedWindows") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "ShowMinimizedWindows") }
    }

    /// Whether the menu bar item shows when there's no warning. On unless turned off.
    static var showsMenuBarIcon: Bool {
        get { defaults.object(forKey: "ShowMenuBarIcon") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "ShowMenuBarIcon") }
    }

    /// Segue's language from its own defaults only: `defaults.array(forKey:)` would also read
    /// the Mac's list and the launch arguments.
    static var language: AppLanguage {
        get {
            let own = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }
            return AppLanguage(appleLanguages: own?["AppleLanguages"] as? [String])
        }
        set {
            if let list = newValue.appleLanguages { defaults.set(list, forKey: "AppleLanguages") }
            else { defaults.removeObject(forKey: "AppleLanguages") }
        }
    }

    /// The bundle ID of the one app a workspace switch may hide, so a test never hides yours.
    static var debugHideOnly: String? { defaults.string(forKey: "DebugHideOnly") }

    static var debugKeyLog: Bool {
        get { defaults.bool(forKey: "DebugKeyLog") }
        set { defaults.set(newValue, forKey: "DebugKeyLog") }
    }
}
