import AppKit
import SegueCore
import SegueSystem
import SegueUI

/// Connects the settings window to `Settings` and the running services:
/// every change is saved with `defaults` and applies at once, without a relaunch.
@MainActor
final class SettingsController {
    private let switcher: SwitcherCoordinator
    private let model = SettingsModel()
    private var window: SettingsWindowController?
    /// Something changed that the menu shows.
    var onChange: (() -> Void)?
    /// A tour control in Settings › General was clicked.
    var onTour: ((SettingsModel.TourCommand) -> Void)? {
        get { model.onTour }
        set { model.onTour = newValue }
    }

    /// Window previews' Turn On… in Settings › General.
    var onTurnOnPreviews: (() -> Void)? {
        get { model.onTurnOnPreviews }
        set { model.onTurnOnPreviews = newValue }
    }

    /// Check Now or Update… in Settings › General.
    var onCheckForUpdates: (() -> Void)? {
        get { model.onCheckForUpdates }
        set { model.onCheckForUpdates = newValue }
    }

    /// Whether automatic/manual update controls are active (disabled under `--no-input`).
    var updaterAvailable: Bool {
        get { model.updaterAvailable }
        set { model.updaterAvailable = newValue }
    }

    /// "Check for updates automatically": the updater keeps it, not `Settings`.
    var checksForUpdates: (get: () -> Bool, set: (Bool) -> Void) = ({ true }, { _ in })

    /// An update found while Segue was in use, or nil once it's been looked at.
    func setUpdate(waiting version: String?) {
        model.updateWaiting = version
    }

    var isVisible: Bool { window?.isVisible == true }

    /// What Settings › General shows about the tour.
    func setTour(_ state: SettingsModel.TourState) {
        model.tour = state
    }

    /// Closes the window, so the keys go back to the app in front (the tour starting).
    func close() {
        guard let window, window.isVisible else { return }
        window.close()
        // A key being recorded stops with the window; make sure Segue's keys are back.
        if switcher.inputSuspended { switcher.inputSuspended = false }
    }

    init(switcher: SwitcherCoordinator) {
        self.switcher = switcher
        model.onChange = { [weak self] in self?.apply() }
        model.onKey = { [weak self] key, text in self?.setKey(key, text) }
        model.onRecording = { [weak self] recording in
            guard let self else { return }
            switcher.inputSuspended = recording
            // The keys are registered again only now, so only now can one be found taken.
            if !recording {
                refreshKeys()
                onChange?()
            }
        }
        model.onForgetHistory = { [weak self] in self?.switcher.forgetLaunchHistory() }
        model.startedLanguage = Settings.language
        model.onReopen = { PermissionsCoordinator.relaunch() }
        model.onAllowBrowsers = { [weak self] in self?.switcher.allowBrowserTabs() }
        model.onDeleteWorkspace = { [weak self] n in self?.switcher.deleteWorkspaceFromSettings(n) }
        switcher.onBrowserConsentChanged = { [weak self] in
            guard let self else { return }
            model.browsersAwaitingConsent = switcher.browsersAwaitingConsent
        }
        model.onReorder = { [weak self] from, to in
            self?.switcher.renumberWorkspace(from, to: to)
        }
        switcher.onWorkspacesChanged = { [weak self] in self?.refreshWorkspaces() }
    }

    /// Opens the window, on `tab` when given, else where it was left.
    func show(tab: SettingsModel.Tab? = nil) {
        refresh()
        if let tab {
            // Open, it's a step Back can undo; closed, it opens there with no history.
            if isVisible { model.go(to: tab) } else { model.tab = tab }
        }
        let controller = window ?? {
            let controller = SettingsWindowController(model: model)
            window = controller
            return controller
        }()
        controller.present()
    }

    /// Opens the window to change a key: on the pane with a key that has a problem, such as one
    /// another app has taken, else on Windows, which has most of them.
    func showKeys() {
        refreshKeys()
        show(tab: model.tab(forKey: nil))
    }

    /// Updates the settings window if it is currently visible (e.g. after a menu bar toggle).
    func refreshIfVisible() {
        if isVisible { refresh() }
    }

    /// Fills the window in from the settings and services.
    func refresh() {
        model.previewsOn = SnapshotService.isAllowed
        model.launchAtLogin = LoginItem.isEnabled
        model.checksForUpdates = checksForUpdates.get()
        model.showsMenuBarIcon = Settings.showsMenuBarIcon
        model.language = Settings.language
        model.showDelayMs = Double(Settings.showDelayMs)
        model.showsMinimizedWindows = switcher.showsMinimizedWindows
        model.focusesBehindOnClose = switcher.focusesBehindOnClose
        model.searchesBrowserTabs = switcher.searchesBrowserTabs
        model.browsersAwaitingConsent = switcher.browsersAwaitingConsent
        model.largePreview = switcher.workspacePreview == .large
        model.previewSize = switcher.previewSize
        model.moveWithModifiers = switcher.movesWithModifiers
        model.shiftSnapFills = switcher.shiftSnapFills
        let (move, resize) = switcher.moveModifiers
        model.moveModifiers = move ?? []
        model.resizeModifiers = resize ?? []
        model.moveProblem = Self.moveProblem(move: model.moveModifiers, resize: model.resizeModifiers)
        model.navigationKeys = NavigationKeyDraft(Settings.navigationKeysText)
        refreshKeys()
        refreshWorkspaces()
    }

    private func refreshKeys() {
        func row(_ key: String, _ label: String, _ text: String) -> SettingsModel.KeyRow {
            var problem: String?
            switch switcher.hotkeys.service(forKey: key)?.status {
            case .failed?: problem = L("Taken by another app")
            default: if !text.isEmpty && HotkeySpec.parse(text) == nil { problem = L("“\(text)” isn't a valid key") }
            }
            return .init(id: key, label: label, text: text, problem: problem)
        }
        model.snapGroup = Self.snapGroup
        let taken = switcher.hotkeys.snapFill.compactMap { entry -> String? in
            if case .failed(let spec, _) = entry.service.status { spec.description } else { nil }
        }
        let takenList = taken.joined(separator: localizedNameSeparator)
        model.shiftSnapProblem = taken.isEmpty ? nil : L("Taken by another app: \(takenList)")
        model.keyGroups = Self.keyGroups(row: row)
    }

    /// The title of the snap keys' group, under which the ⇧ with a snap key switch shows.
    static var snapGroup: String { L("Snap the focused window") }

    /// Every hotkey, grouped as Settings shows them and by the pane each group is on; `row`
    /// makes one row from its `defaults` key, label and text.
    static func keyGroups(row: (String, String, String) -> SettingsModel.KeyRow) -> [SettingsModel.KeyGroup] {
        [
            .init(tab: .launcher, title: L("Shortcut"), rows: [row(Settings.tapHotkeyKey, L("Open the launcher"), Settings.tapHotkeyText)]),
            .init(tab: .windows, title: snapGroup, rows: [
                row(Settings.snapHotkeyKey(.left), L("Left half"), Settings.snapHotkeyText(.left)),
                row(Settings.snapHotkeyKey(.right), L("Right half"), Settings.snapHotkeyText(.right)),
                row(Settings.snapHotkeyKey(.full), L("Fill the screen"), Settings.snapHotkeyText(.full)),
                row(Settings.snapHotkeyKey(.topLeft), L("Top-left quarter"), Settings.snapHotkeyText(.topLeft)),
                row(Settings.snapHotkeyKey(.topRight), L("Top-right quarter"), Settings.snapHotkeyText(.topRight)),
                row(Settings.snapHotkeyKey(.bottomLeft), L("Bottom-left quarter"), Settings.snapHotkeyText(.bottomLeft)),
                row(Settings.snapHotkeyKey(.bottomRight), L("Bottom-right quarter"), Settings.snapHotkeyText(.bottomRight)),
            ]),
            .init(tab: .windows, title: L("Move the focused window to another display"), rows: [
                row(Settings.displayHotkeyKey(backward: false), L("Next display"), Settings.displayHotkeyText(backward: false)),
                row(Settings.displayHotkeyKey(backward: true), L("Previous display"), Settings.displayHotkeyText(backward: true)),
            ]),
            .init(tab: .stash, title: L("Shortcuts"), rows: StashEdge.allCases.map { edge in
                row(Settings.stashHotkeyKey(edge), "\(edge.arrow) \(Self.edgeTitle(edge))", Settings.stashHotkeyText(edge))
            }),
        ]
    }

    private static func edgeTitle(_ edge: StashEdge) -> String {
        switch edge {
        case .left: L("Left edge")
        case .right: L("Right edge")
        case .top: L("Top edge")
        case .bottom: L("Bottom edge")
        }
    }

    private func refreshWorkspaces() {
        model.workspaces = switcher.workspaceApps.map { .init(number: $0.number, apps: $0.apps, displays: $0.displays) }
    }

    /// A General or Move setting changed: save it and apply what differs.
    private func apply() {
        if model.launchAtLogin != LoginItem.isEnabled {
            LoginItem.setEnabled(model.launchAtLogin)
            model.launchAtLogin = LoginItem.isEnabled
        }
        if model.checksForUpdates != checksForUpdates.get() { checksForUpdates.set(model.checksForUpdates) }
        if model.showsMenuBarIcon != Settings.showsMenuBarIcon { Settings.showsMenuBarIcon = model.showsMenuBarIcon }
        if model.language != Settings.language { Settings.language = model.language }
        let delay = Int(model.showDelayMs)
        if delay != Settings.showDelayMs {
            Settings.showDelayMs = delay
            switcher.showDelayMs = delay
        }
        if model.shiftSnapFills != switcher.shiftSnapFills {
            switcher.shiftSnapFills = model.shiftSnapFills
            refreshKeys()
        }
        if model.showsMinimizedWindows != switcher.showsMinimizedWindows { switcher.showsMinimizedWindows = model.showsMinimizedWindows }
        if model.focusesBehindOnClose != switcher.focusesBehindOnClose { switcher.focusesBehindOnClose = model.focusesBehindOnClose }
        if model.searchesBrowserTabs != switcher.searchesBrowserTabs { switcher.searchesBrowserTabs = model.searchesBrowserTabs }
        let preview: SwitcherModel.WorkspacePreview = model.largePreview ? .large : .cards
        if preview != switcher.workspacePreview { switcher.workspacePreview = preview }
        if model.previewSize != switcher.previewSize { switcher.previewSize = model.previewSize }
        // Saved only once it's four keys (or empty), so typing doesn't turn them off midway.
        if model.navigationKeys.problem == nil, model.navigationKeys.text != Settings.navigationKeysText {
            Settings.navigationKeysText = model.navigationKeys.text
            switcher.navigationKeys = Settings.navigationKeys
        }
        model.moveProblem = Self.moveProblem(move: model.moveModifiers, resize: model.resizeModifiers)
        let moveText = HotkeySpec.modifiersText(model.moveModifiers) ?? ""
        let resizeText = HotkeySpec.modifiersText(model.resizeModifiers) ?? ""
        if moveText != Settings.moveModifiersText || resizeText != Settings.resizeModifiersText
            || model.moveWithModifiers != switcher.movesWithModifiers {
            Settings.moveModifiersText = moveText
            Settings.resizeModifiersText = resizeText
            if model.moveWithModifiers != switcher.movesWithModifiers {
                switcher.movesWithModifiers = model.moveWithModifiers
            } else {
                switcher.moveSettingsChanged()
            }
        }
        onChange?()
    }

    private func setKey(_ key: String, _ text: String) {
        Settings.setText(text, forKey: key)
        switcher.reloadKeys()
        refreshKeys()
        onChange?()
    }

    static func moveProblem(move: Set<HotkeySpec.Modifier>, resize: Set<HotkeySpec.Modifier>) -> String? {
        if move.isEmpty && resize.isEmpty { return L("Choose at least one modifier for moving or resizing") }
        if !move.isEmpty && move == resize { return L("Move and resize can't use the same modifiers: resizing is off") }
        return nil
    }
}
