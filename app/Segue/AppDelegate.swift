import AppKit
import ServiceManagement
import SegueCore
import SegueSystem
import SegueUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let menuBar = MenuBarController()
    private var permissionsWindow: PermissionsWindowController?
    private var permissionsCloseObserver: NSObjectProtocol?
    /// Temporarily bypasses `Settings.screenRecordingSkipped` while the user explicitly opened
    /// "Turn On Window Previews…", so closing the window without acting leaves the setting intact.
    private var forcingPreviewsSetup = false
    private var permissions = PermissionsCoordinator.current()
    private var loginItemNeedsApproval = false
    private var permissionCheckInFlight = false
    private var permissionCheckGeneration = 0
    private let privateAPI = PrivateAPI.availability
    private lazy var report = ReportWindow()
    private let inventory = WindowInventory()
    private lazy var switcher = SwitcherCoordinator(inventory: inventory)
    private lazy var settings: SettingsController = {
        let settings = SettingsController(switcher: switcher)
        settings.updaterAvailable = inputEnabled
        settings.onChange = { [weak self] in self?.refreshMenu() }
        settings.onTurnOnPreviews = { [weak self] in self?.turnOnPreviews() }
        settings.onCheckForUpdates = { [weak self] in self?.updater.checkNow() }
        settings.checksForUpdates = (
            get: { [weak self] in self?.updater.checksAutomatically ?? true },
            set: { [weak self] in self?.updater.checksAutomatically = $0 }
        )
        settings.onTour = { [weak self] command in
            guard let self else { return }
            switch command {
            case .start: startTour()
            case .skipStep: tour.skip()
            case .end: tour.end()
            }
        }
        return settings
    }()
    /// The first-run tour.
    private lazy var tour: TourController = {
        let tour = TourController(switcher: switcher)
        tour.onChange = { [weak self] in
            guard let self else { return }
            settings.setTour(tour.settingsState)
            // The tour asks about previews itself; the switchers' note waits until it's done.
            switcher.tourRunning = tour.isRunning
            refreshMenu()
        }
        tour.onChangeKeys = { [weak self] in self?.settings.showKeys() }
        tour.onControlGranted = { [weak self] in self?.refreshPermissions() }
        tour.beforeStart = { [weak self] in
            self?.settings.close()
            self?.permissionsWindow?.close()
        }
        return tour
    }()
    /// `--no-input` runs without the hotkey and the event tap, for idle measurements.
    private let inputEnabled = !CommandLine.arguments.contains("--no-input")
    /// Updates (Sparkle); not with `--no-input`, which shouldn't touch the network.
    private lazy var updater: Updater = {
        let updater = Updater(start: inputEnabled)
        updater.isBusy = { [weak self] in
            guard let self else { return false }
            return tour.isRunning || switcher.isInteracting || settings.isVisible || permissionsWindow?.window?.isVisible == true
        }
        updater.onChange = { [weak self] in
            self?.settings.setUpdate(waiting: self?.updater.waitingVersion)
            self?.refreshMenu()
        }
        return updater
    }()
    /// `kill` and `pkill` (SIGTERM) or ⌃C in a terminal (SIGINT) quit the normal way, so
    /// stashed windows waiting off screen are put back (applicationWillTerminate).
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.info("Segue \(SegueVersion.string, privacy: .public) launched; \(PermissionsCoordinator.describe(self.permissions), privacy: .public)")
        // Opened from the disk image or Downloads: offer to move into Applications first; a
        // move reopens Segue from there and this process exits.
        InstallPrompt.runIfNeeded()
        quitOnSignals()
        menuBar.willOpen = { [weak self] in self?.refreshPermissions() }
        menuBar.mainItems = { [weak self] in self?.mainMenuItems() ?? [] }
        menuBar.debugItems = { [weak self] in self?.debugMenuItems() ?? [] }
        menuBar.editShortcuts = { [weak self] in self?.settings.showKeys() }
        menuBar.warningFix = { [weak self] index in
            guard let self, warningFixes.indices.contains(index) else { return nil }
            return warningFixes[index].map { fix in { [weak self] in self?.apply(fix) } }
        }
        switcher.onWillShow = { [weak self] in self?.refreshPermissionsAsync() }
        switcher.onNeedsPermission = { [weak self] in self?.showSetup() }
        switcher.onOpenSettings = { [weak self] in self?.settings.show() }
        // A grant made with the setup window closed, or a revoke, is noticed at the next app
        // switch, checked off the main thread so switching apps never stalls on TCC/XPC IPC.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshPermissionsAsync()
            }
        }
        for check in PrivateAPI.selfCheck() {
            Log.app.info("self-check \(check.ok ? "ok" : "MISSING", privacy: .public) \(check.name, privacy: .public): \(check.detail, privacy: .public)")
        }
        refreshMenu()
        refreshPermissionsAsync()
        inventory.start()
        switcher.start(inputEnabled: inputEnabled)
        // Stashed windows from last time go back on their edges, then any a crash left parked
        // off screen are brought back; the inventory needs a moment.
        if inputEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, AXIsProcessTrusted() else { return }
                self.switcher.stasher.reattachLast()
                self.switcher.stasher.rescueParked()
            }
        }
        firstLaunchFlow()
        _ = updater
    }

    /// Opens what `LaunchScreen` chooses at launch.
    private func firstLaunchFlow() {
        let pending = PermissionsFlow.step(for: permissions, screenRecordingSkipped: Settings.screenRecordingSkipped) != .done
        let screen = LaunchScreen.choose(
            usesTour: usesTour, control: permissions.accessibility, setupPending: pending, setupReady: Settings.setupReadyPending,
            tourPaused: tour.isPaused, tourSeen: Settings.tourSeen, unattendedLaunches: Settings.tourUnattendedLaunches)
        Settings.setupReadyPending = false
        switch screen {
        case .nothing: break
        case .tour: tour.start(atLaunch: true)
        case .setupWindow: showPermissions()
        }
        // A paused tour left closed: Settings › General says so, with Continue Tour.
        if tour.isPaused { settings.setTour(tour.settingsState) }
    }

    /// Whether onboarding runs as the tour. Not with `--no-input`, where there are no keys to
    /// try; not with VoiceOver, Switch Control or Full Keyboard Access on, since the coach panel
    /// never takes the keyboard: the setup window is the keyboard route.
    private var usesTour: Bool {
        inputEnabled && !NSWorkspace.shared.isVoiceOverEnabled && !NSWorkspace.shared.isSwitchControlEnabled
            && !NSApp.isFullKeyboardAccessEnabled
    }

    /// Where "set up Segue" goes while control is missing: the tour's first card, or the
    /// setup window on the keyboard route.
    private func showSetup() {
        refreshPermissions()
        if usesTour && !permissions.accessibility { tour.start() } else { showPermissions() }
    }

    private func quitOnSignals() {
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                Log.app.notice("quitting on signal \(number)")
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    /// Opening Segue again (Spotlight, Finder, `open -a Segue`) while it runs. With no Dock
    /// icon, and the menu bar icon possibly hidden, this is a way back in: setup while
    /// control is missing, else Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        refreshPermissions()
        if permissions.accessibility { settings.show() } else { showSetup() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Stashed windows wait off screen; put them back before going. Their edges and which
        // windows were on them are kept, so they go back on their edges next launch.
        switcher.stasher.releaseAll(wait: true, forget: false)
        switcher.workspaces.service.showHiddenApps()
        switcher.catalog.flushLaunchHistory()
    }

    // MARK: Permissions

    private func refreshPermissions() {
        permissionCheckGeneration += 1
        let status = PermissionsCoordinator.current()
        let needsApproval = LoginItem.needsApproval
        applyPermissions(status, loginNeedsApproval: needsApproval, forceMenuRefresh: true)
    }

    /// Checks permissions and Login Item approval status off the main thread so showing the
    /// switcher or switching apps never stalls on TCC/WindowServer/SMAppService IPC (~35–47 ms).
    private func refreshPermissionsAsync() {
        guard !permissionCheckInFlight else { return }
        permissionCheckInFlight = true
        let generation = permissionCheckGeneration
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let status = PermissionsCoordinator.current()
            let needsApproval = LoginItem.needsApproval
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.permissionCheckInFlight = false
                    guard self.permissionCheckGeneration == generation else { return }
                    self.applyPermissions(status, loginNeedsApproval: needsApproval, forceMenuRefresh: false)
                }
            }
        }
    }

    private func applyPermissions(_ status: PermissionStatus, loginNeedsApproval: Bool, forceMenuRefresh: Bool) {
        let permissionsChanged = status != permissions
        let approvalChanged = loginNeedsApproval != self.loginItemNeedsApproval
        self.loginItemNeedsApproval = loginNeedsApproval
        if permissionsChanged {
            Log.permissions.info("changed: \(PermissionsCoordinator.describe(status), privacy: .public)")
            let lostControl = permissions.accessibility && !status.accessibility
            permissions = status
            inventory.permissionsChanged()
            if inputEnabled { switcher.installTapIfPossible() }
            if lostControl {
                // The tour can't go on without it; the setup window says what happened, and the
                // tour picks up after it's back on.
                if tour.isRunning { tour.pause() }
                showPermissions(revoked: true)
            }
            settings.refreshIfVisible()
        }
        if forceMenuRefresh || permissionsChanged || approvalChanged {
            refreshMenu()
        }
    }

    private func showPermissions(revoked: Bool = false) {
        if revoked { forcingPreviewsSetup = false }
        if permissionsWindow == nil {
            let controller = PermissionsWindowController(macOSMajor: PermissionsCoordinator.macOSMajor, actions: .init(
                status: { PermissionsCoordinator.current() },
                request: { [weak self] kind in
                    if kind == .screenRecording {
                        Settings.screenRecordingSkipped = false
                        self?.forcingPreviewsSetup = false
                        Settings.setupReadyPending = true
                    }
                    PermissionsCoordinator.request(kind)
                },
                openSettings: { [weak self] kind in
                    if kind == .screenRecording {
                        Settings.screenRecordingSkipped = false
                        self?.forcingPreviewsSetup = false
                        Settings.setupReadyPending = true
                    }
                    PermissionsCoordinator.openSettings(kind)
                },
                relaunch: { PermissionsCoordinator.relaunch() },
                skipScreenRecording: { [weak self] in
                    Settings.screenRecordingSkipped = true
                    self?.forcingPreviewsSetup = false
                    Settings.setupReadyPending = false
                },
                screenRecordingSkipped: { [weak self] in
                    self?.forcingPreviewsSetup == true ? false : Settings.screenRecordingSkipped
                },
                changed: { [weak self] _ in self?.refreshPermissions() },
                settingsWindowFrame: { PermissionsCoordinator.settingsWindowFrame() },
                readyKeys: { [weak self] in self?.readyKeys() ?? [] }
            ))
            permissionsCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: controller.window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.forcingPreviewsSetup = false }
            }
            permissionsWindow = controller
        }
        permissionsWindow?.present(revoked: revoked)
    }

    /// Turn On Window Previews…, from the menu or Settings › General: the setup window on
    /// its previews step, which leads to System Settings and the restart.
    private func turnOnPreviews() {
        forcingPreviewsSetup = true
        settings.close()
        showPermissions()
    }

    // MARK: Tour

    /// Whether the menu offers the tour: not yet finished or ended, or paused, and not running. Never
    /// with `--no-input`, where the keys aren't there to try.
    private var offersTour: Bool {
        inputEnabled && !tour.isRunning && (!Settings.tourSeen || tour.isPaused)
    }

    /// Take the Tour, from the menu or Settings › General. Without control it starts by asking
    /// for it, except on the keyboard route, where the setup window does that first.
    private func startTour() {
        guard inputEnabled else { return }
        refreshPermissions()
        guard permissions.accessibility || usesTour else { return showPermissions() }
        tour.start()
    }

    /// The keys the setup window's ready screen suggests trying, as they're set now.
    private func readyKeys() -> [PermissionsWindowController.KeyHint] {
        var keys: [PermissionsWindowController.KeyHint] = [
            .init(keys: HotkeySpec(keyCode: 48, modifiers: [.command]).description, what: L("Switch windows")),
            .init(keys: HotkeySpec(keyCode: 48, modifiers: [.option]).description, what: L("Switch workspaces")),
        ]
        if case .registered(let spec) = switcher.hotkeys.tap.status {
            keys.append(.init(keys: spec.description, what: L("Search windows, apps and tabs")))
        }
        return keys
    }

    // MARK: Menu

    /// Where a warning in the menu can be fixed; choosing the warning goes there.
    private enum WarningFix { case permissions, keys, move, loginItems }

    /// One per warning in the menu, in order; nil when nothing in Segue fixes it.
    private var warningFixes: [WarningFix?] = []

    private func apply(_ fix: WarningFix) {
        switch fix {
        case .permissions: showSetup()
        case .keys: settings.showKeys()
        case .move: settings.show(tab: .windows)
        case .loginItems: SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func refreshMenu() {
        var state = MenuState()
        var fixes: [WarningFix?] = []
        func warn(_ text: String, fix: WarningFix?) {
            state.warnings.append(text)
            fixes.append(fix)
        }
        for text in PermissionsFlow.warnings(for: permissions, macOSMajor: PermissionsCoordinator.macOSMajor) {
            warn(text, fix: .permissions)
        }
        state.notes = privateAPI.fallbackNotes
        state.hidesIcon = !Settings.showsMenuBarIcon
        let keys = switcher.hotkeys.summary(inputEnabled: inputEnabled, suspended: switcher.inputSuspended)
        for warning in keys.warnings { warn(warning, fix: .keys) }
        state.shortcuts = Self.shortcuts(tap: keys.tap, fill: keys.fill,
                                         snap: keys.snap, display: keys.display, stash: keys.stash)
        if switcher.movesWithModifiers {
            let (move, resize) = switcher.moveModifiers
            if move == nil && !Settings.moveModifiersText.isEmpty {
                warn(L("MoveModifiers “\(Settings.moveModifiersText)” isn't modifiers, such as ctrl+option"), fix: .move)
            }
            if resize == nil && !Settings.resizeModifiersText.isEmpty {
                warn(L("ResizeModifiers “\(Settings.resizeModifiersText)” isn't modifiers, such as ctrl+option+shift"), fix: .move)
            } else if resize != nil && resize == move {
                warn(L("ResizeModifiers is the same as MoveModifiers, so it's off"), fix: .move)
            }
            if (move != nil || resize != nil) && inputEnabled && !switcher.inputSuspended
                && permissions.accessibility && !switcher.moverInstalled {
                warn(L("Moving with a modifier is off: its event tap couldn't be created"), fix: nil)
            }
        }
        if loginItemNeedsApproval {
            warn(L("Launch at Login needs approval in System Settings › General › Login Items"), fix: .loginItems)
        }
        if inputEnabled && permissions.accessibility && !switcher.holdMonitor.isInstalled {
            warn(L("Hold mode is off: the event tap couldn't be created"), fix: nil)
        }
        warningFixes = fixes
        menuBar.update(state)
    }

    /// The Keyboard Shortcuts menu: the launcher and the two holds, the snap keys and snapping
    /// and filling, the move-to-display keys, then the stash keys. A key that's off or taken shows
    /// without one; the warnings say why.
    static func shortcuts(tap: HotkeySpec?, fill: HotkeySpec?, snap: [SnapAction: HotkeySpec], display: [Bool: HotkeySpec],
                          stash: [StashEdge: HotkeySpec]) -> [[MenuState.Shortcut]] {
        let snapTitles: [(SnapAction, String)] = [
            (.left, L("Snap to Left Half")), (.right, L("Snap to Right Half")), (.full, L("Fill the Screen")),
            (.topLeft, L("Snap to Top-Left Quarter")), (.topRight, L("Snap to Top-Right Quarter")),
            (.bottomLeft, L("Snap to Bottom-Left Quarter")), (.bottomRight, L("Snap to Bottom-Right Quarter")),
        ]
        return [
            [
                .init(L("Open Launcher"), key: tap, toolTip: L("Search windows, apps and browser tabs")),
                .init(L("Switch Workspaces (Hold)"), key: HotkeySpec(keyCode: 48, modifiers: [.option]),
                      toolTip: L("Hold ⌥ and press Tab; let go to bring the selected workspace back")),
                .init(L("Switch Windows (Hold)"), key: HotkeySpec(keyCode: 48, modifiers: [.command]),
                      toolTip: L("Hold ⌘ and press Tab; let go to switch to the selected window")),
            ],
            snapTitles.map { action, title in
                .init(title, key: snap[action], toolTip: action.cycles ? L("Press again for ⅔, then ⅓") : nil)
            } + [
                .init(L("Snap and Choose the Next Window"), key: fill,
                      toolTip: L("Hold ⇧ while snapping to choose a window for the remaining space. This doesn’t apply to Fill the Screen.")),
            ],
            [
                .init(L("Move to Next Display"), key: display[false],
                      toolTip: L("Keeps its place and size as fractions of the display. In the launcher, moves the selected row's window.")),
                .init(L("Move to Previous Display"), key: display[true], toolTip: nil),
            ],
            StashEdge.allCases.map { edge in
                .init(Self.stashMenuTitle(edge), key: stash[edge],
                      toolTip: L("Puts the window in front in a drawer, then slides it in and out. In the launcher, puts the selected row in."))
            },
        ]
    }

    private static func stashMenuTitle(_ edge: StashEdge) -> String {
        switch edge {
        case .left: L("Put in Left Drawer")
        case .right: L("Put in Right Drawer")
        case .top: L("Put in Top Drawer")
        case .bottom: L("Put in Bottom Drawer")
        }
    }

    private func mainMenuItems() -> [MenuBarController.Item] {
        var items: [MenuBarController.Item] = []
        // An update a scheduled check found while Segue was in use waits here, first.
        if let version = updater.waitingVersion {
            items.append(.init(L("Update to Segue \(version)…")) { [weak self] in self?.updater.checkNow() })
            items.append(.separator)
        }
        if !switcher.stasher.board.isEmpty {
            // What's on each edge, then a way to put them all back.
            var stashed: [MenuBarController.Item] = StashEdge.allCases.compactMap { edge in
                switcher.stasher.board.entries[edge].map { .label("\(edge.arrow)  \($0.appName)") }
            }
            stashed.append(.separator)
            stashed.append(.init(L("Release All")) { [weak self] in self?.switcher.stasher.releaseAll() })
            items.append(.init(L("Drawers"), children: stashed))
        }
        // One choice: cards alone, or the large preview at one of its sizes.
        let large = switcher.workspacePreview == .large
        var preview: [MenuBarController.Item] = [
            .init(L("Cards Only"), checked: !large) { [weak self] in
                self?.switcher.workspacePreview = .cards
                self?.settings.refreshIfVisible()
            },
            .separator,
        ]
        for size in SwitcherModel.PreviewSize.allCases {
            preview.append(.init(size.menuTitle, checked: large && switcher.previewSize == size) { [weak self] in
                self?.switcher.previewSize = size
                self?.switcher.workspacePreview = .large
                self?.settings.refreshIfVisible()
            })
        }
        items.append(.init(L("Workspace Preview"), children: preview))
        items.append(.init(L("Show Minimized Windows"), checked: switcher.showsMinimizedWindows) { [weak self] in
            guard let self else { return }
            switcher.showsMinimizedWindows.toggle()
            settings.refreshIfVisible()
        })
        var moveItem = MenuBarController.Item(moveMenuTitle(), checked: switcher.movesWithModifiers) { [weak self] in
            guard let self else { return }
            switcher.movesWithModifiers.toggle()
            refreshMenu()
            settings.refreshIfVisible()
        }
        if let resize = switcher.moveModifiers.resize, resize != switcher.moveModifiers.move {
            moveItem.toolTip = L("\(HotkeySpec.symbols(resize)) resizes; change both in Settings › Windows")
        }
        items.append(moveItem)
        items.append(.separator)
        items.append(.init(L("Launch at Login"), checked: LoginItem.isEnabled) { [weak self] in
            LoginItem.setEnabled(!LoginItem.isEnabled)
            self?.loginItemNeedsApproval = LoginItem.needsApproval
            self?.refreshMenu()
            self?.settings.refreshIfVisible()
        })
        // The ⚠ warning above already leads to setup while control is missing; this is the
        // quieter way back to it, and to the optional previews after a Skip.
        if !permissions.accessibility {
            items.append(.init(L("Finish Setup…")) { [weak self] in self?.showSetup() })
        } else if !permissions.screenRecording {
            items.append(.init(L("Turn On Window Previews…")) { [weak self] in self?.turnOnPreviews() })
        }
        // A quiet offer for a Segue that started with its permissions already on, so never
        // ran onboarding, or for a tour left part way; Settings › General has it for good.
        if permissions.accessibility && offersTour {
            items.append(.init(tour.isPaused ? L("Continue Tour…") : L("Take the Tour…")) { [weak self] in self?.startTour() })
        }
        items.append(.init(L("About Segue")) { [weak self] in self?.settings.show(tab: .about) })
        // Not with `--no-input`, where the updater isn't started.
        if inputEnabled && updater.waitingVersion == nil {
            items.append(.init(L("Check for Updates…")) { [weak self] in self?.updater.checkNow() })
        }
        var settingsItem = MenuBarController.Item(L("Settings…")) { [weak self] in self?.settings.show() }
        settingsItem.keyEquivalent = (",", [.command])
        items.append(settingsItem)
        return items
    }

    /// "Move Windows with ⌃⌥", from the configured modifiers. The resize modifiers are in
    /// Settings › Windows, which keeps the menu item short.
    private func moveMenuTitle() -> String {
        let (move, resize) = switcher.moveModifiers
        switch (move, resize) {
        case let (move?, _): return L("Move Windows with \(HotkeySpec.symbols(move))")
        case let (nil, resize?): return L("Resize Windows with \(HotkeySpec.symbols(resize))")
        case (nil, nil): return L("Move Windows with a Modifier")
        }
    }

    private func debugMenuItems() -> [MenuBarController.Item] {
        [
            .init("Dump windows") { [weak self] in
                guard let self else { return }
                let snapshot = inventory.snapshot
                let text = WindowReport.table(snapshot.windows, focusedID: snapshot.focusedID)
                    + "\nlast refresh \(fmt(snapshot.refreshMs, 2)) ms; \(snapshot.refreshCount) refreshes since launch"
                report.show(title: "Windows", text: text)
            },
            .init("Timing summary") { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    let previews = await self.switcher.previewSummary()
                    self.report.show(title: "Timing summary", text: self.switcher.timings.summary()
                        + "\n\n" + previews
                        + "\n\nevent tap: \(self.switcher.holdMonitor.isInstalled ? "installed" : "not installed"), disabled by macOS \(self.switcher.holdMonitor.disabledCount) times"
                        + "\nmemory (physical footprint) \(physicalFootprint() / 1_048_576) MB; resident \(residentMemory() / 1_048_576) MB")
                }
            },
            .init("Log raw key events", checked: switcher.keyLogEnabled) { [weak self] in
                self?.switcher.keyLogEnabled.toggle()
            },
            .init("Private API self-check") { [weak self] in
                let text = PrivateAPI.selfCheck().map { "[\($0.ok ? "ok" : "MISSING")] \($0.name): \($0.detail)" }.joined(separator: "\n")
                self?.report.show(title: "Private API self-check", text: text)
            },
        ]
    }
}
