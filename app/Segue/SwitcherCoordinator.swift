import AppKit
import QuartzCore
import SegueCore
import SegueSystem
import SegueUI

/// Coordinates Segue's switchers, launcher, workspace composer, snap assist, window snapping,
/// stashing, and pointer drag: routes key events into `SwitcherState` and `WorkspaceSwitcherState`,
/// applies their effects, and delegates specialized subsystems to focused collaborators.
@MainActor
final class SwitcherCoordinator {
    let inventory: WindowInventory
    let focuser: WindowFocuser
    let hotkeys = HotkeyRegistry()
    let catalog = LauncherSearchCatalog()
    let cache = IconAndPreviewCache()
    let holdMonitor = HoldMonitor()
    let window = SwitcherWindowController()

    lazy var snapper: WindowSnapper = {
        let snapper = WindowSnapper(inventory: inventory)
        snapper.onNote = { [hud] text in hud.show(text, busy: false, hideAfter: 2) }
        return snapper
    }()
    lazy var workspaces = WorkspaceRepository(inventory: inventory, focuser: focuser, hud: hud)
    lazy var composer: ComposerCoordinator = {
        let coordinator = ComposerCoordinator(inventory: inventory, catalog: catalog, cache: cache,
                                              workspaces: workspaces, hud: hud)
        coordinator.targetScreen = { [weak self] in self?.targetScreen() }
        coordinator.isOtherOverlayActive = { [weak self] in self?.isInteracting ?? false }
        coordinator.onWillShow = { [weak self] in
            self?.holdMonitor.ensureEnabled()
            self?.onWillShow?()
        }
        coordinator.onSaved = { [weak self] n in self?.report(.workspaceSaved(n)) }
        coordinator.onFocusWillChange = { [weak self] in self?.lastFocusAt = CACurrentMediaTime() }
        return coordinator
    }()
    lazy var assist: SnapAssistCoordinator = {
        let coordinator = SnapAssistCoordinator(inventory: inventory, focuser: focuser, snapper: snapper,
                                                catalog: catalog, cache: cache, workspaces: workspaces, hud: hud)
        coordinator.fillKeyStatus = { [weak self] action in
            self?.hotkeys.snapFill.first { $0.action == action }?.service.status ?? .notRegistered
        }
        coordinator.isOtherOverlayActive = { [weak self] in self?.isInteracting ?? false }
        coordinator.onWillShow = { [weak self] in self?.onWillShow?() }
        coordinator.onActivity = { [weak self] activity in self?.report(activity) }
        coordinator.onFocusWillChange = { [weak self] in self?.lastFocusAt = CACurrentMediaTime() }
        return coordinator
    }()
    private(set) lazy var chooser: WindowChooserCoordinator = {
        let coordinator = WindowChooserCoordinator(inventory: inventory, cache: cache, workspaces: workspaces)
        coordinator.isOtherOverlayActive = { [weak self] in self?.isInteracting ?? false }
        coordinator.onWillShow = { [weak self] in self?.onWillShow?() }
        coordinator.onFocusWillChange = { [weak self] in self?.lastFocusAt = CACurrentMediaTime() }
        return coordinator
    }()
    lazy var hud: StatusHUD = {
        let hud = StatusHUD()
        // Under the switcher or launcher while it shows, else atop the display you're on.
        hud.placement = { [weak self] in
            guard let self else { return nil }
            if let frame = window.frame, let screen = window.screen { return .near(frame, screen) }
            return targetScreen().map(StatusHUD.Placement.top)
        }
        return hud
    }()
    lazy var displayMover = DisplayMover(inventory: inventory)
    private let stashOverlay = StashOverlay()
    private(set) lazy var stasher = WindowStasher(inventory: inventory, focuser: focuser, storeURL: SwitcherCoordinator.stashURL)
    private let snapOutline = SnapOutline()
    private lazy var mover: WindowMover = {
        let mover = WindowMover(inventory: inventory, focuser: focuser)
        mover.onOutline = { [snapOutline] target, behind in snapOutline.show(target, behind: behind.map { Int($0) }) }
        return mover
    }()

    var state = SwitcherState(showDelayMs: Settings.showDelayMs)
    var workspaceState = WorkspaceSwitcherState(showDelayMs: Settings.showDelayMs)
    var lastFocusAt: CFTimeInterval = 0
    var showsPreviewsNote = false
    var restartingPIDs: Set<pid_t> = []
    /// The apps the Quit Apps With No Windows row last named when it asked: only
    /// these are quit, so nothing is quit unseen.
    var askedWindowless: Set<pid_t> = []
    /// The display chosen with D while the workspace switcher is open.
    var chosenScreen: NSScreen?

    private enum Switcher { case windows, workspaces }
    private var inputEnabled = false
    private var showWork: DispatchWorkItem?
    private var prewarmWork: [DispatchWorkItem] = []
    /// Whether prewarming has drawn the open windows; the list isn't in yet at launch.
    private var prewarmedWindows = false
    private(set) var timings = ShowTimings()
    private var nextShowIsFirst = true
    private var pendingShow: (kind: SwitcherWindowController.ShowKind, eventTime: CFTimeInterval)?
    private var activityMuted = false

    static var workspacesURL: URL { WorkspaceRepository.workspacesURL }
    static var stashURL: URL { workspacesURL.deletingLastPathComponent().appendingPathComponent("stash.json") }

    // MARK: Callbacks & forwarding properties

    var onWorkspacesChanged: (() -> Void)?
    var onBrowserConsentChanged: (() -> Void)?
    var onWillShow: (() -> Void)?
    var onNeedsPermission: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onActivity: ((TourActivity) -> Void)?

    var tourRunning = false {
        didSet { assist.tourRunning = tourRunning }
    }

    var isInteracting: Bool { state.phase != .hidden || workspaceState.isActive || composer.isActive || assist.isActive || chooser.isActive }
    var listedWindowCount: Int { catalog.listedWindows.count }
    var savedWorkspaceNumbers: Set<Int> { workspaces.numbers }
    var workspaceApps: [(number: Int, apps: [String], displays: [String])] { workspaces.workspaceApps }
    var browsersAwaitingConsent: [String] { catalog.browsersAwaitingConsent }
    var moverInstalled: Bool { mover.isInstalled }

    var searchesBrowserTabs: Bool {
        get { catalog.searchesBrowserTabs }
        set { catalog.searchesBrowserTabs = newValue }
    }

    var navigationKeys: NavigationKeys? {
        get { state.navigationKeys }
        set {
            state.navigationKeys = newValue
            workspaceState.navigationKeys = newValue
        }
    }

    var showDelayMs: Int {
        get { state.showDelayMs }
        set {
            state.showDelayMs = newValue
            workspaceState.showDelayMs = newValue
        }
    }

    var shiftSnapFills = Settings.shiftSnapFills {
        didSet {
            Settings.shiftSnapFills = shiftSnapFills
            reloadKeys()
        }
    }

    var movesWithModifiers = Settings.moveWithModifiers {
        didSet {
            Settings.moveWithModifiers = movesWithModifiers
            syncMover()
        }
    }

    var moveModifiers: (move: Set<HotkeySpec.Modifier>?, resize: Set<HotkeySpec.Modifier>?) {
        (HotkeySpec.parseModifiers(Settings.moveModifiersText), HotkeySpec.parseModifiers(Settings.resizeModifiersText))
    }

    var showsMinimizedWindows = Settings.showsMinimizedWindows {
        didSet {
            Settings.showsMinimizedWindows = showsMinimizedWindows
            listWindows(inventory.snapshot)
        }
    }

    /// After the focused window closes and leaves its app with none, focus the window in front.
    /// Off unless turned on.
    var focusesBehindOnClose = Settings.focusesBehindOnClose {
        didSet {
            Settings.focusesBehindOnClose = focusesBehindOnClose
            focusBehind.isEnabled = inputEnabled && focusesBehindOnClose
        }
    }

    private(set) lazy var focusBehind: FocusBehindOnClose = {
        let focusBehind = FocusBehindOnClose(inventory: inventory, focuser: focuser)
        focusBehind.isBusy = { [weak self] in self?.isInteracting ?? false }
        focusBehind.excludedIDs = { [weak self] in
            Set(self?.stasher.board.entries.values.compactMap(\.windowID) ?? [])
        }
        return focusBehind
    }()

    var workspacePreview = Settings.workspacePreview {
        didSet { Settings.workspacePreview = workspacePreview }
    }

    var previewSize = Settings.previewSize {
        didSet {
            Settings.previewSize = previewSize
            cache.resetHoldSharpCache()
        }
    }

    var keyLogEnabled: Bool {
        get { holdMonitor.logsRawEvents }
        set {
            holdMonitor.logsRawEvents = newValue
            Settings.debugKeyLog = newValue
        }
    }

    /// Segue's own keys are off while Settings records a new key, so the keys reach the field.
    var inputSuspended = false {
        didSet { syncSuspended() }
    }

    // MARK: Initialization

    init(inventory: WindowInventory) {
        self.inventory = inventory
        focuser = WindowFocuser(inventory: inventory)
        window.keepsPanelOnScreen = Settings.keepPanelOnScreen
        navigationKeys = Settings.navigationKeys
        setUpStasher()
        setUpCatalogAndCache()
        setUpPanels()
        setUpHotkeys()
        setUpHoldMonitor()
        setUpSystemObservers()
    }

    func start(inputEnabled: Bool) {
        self.inputEnabled = inputEnabled
        if inputEnabled {
            hotkeys.registerAll(shiftSnapFills: shiftSnapFills)
            installTapIfPossible()
            focusBehind.isEnabled = focusesBehindOnClose
            focusBehind.start()
        }
        prewarm()
    }

    func installTapIfPossible() {
        syncMover()
        guard !holdMonitor.isInstalled, AXIsProcessTrusted() else { return }
        holdMonitor.install()
    }

    func reloadKeys() {
        holdMonitor.tapHotkey = Settings.tapHotkey
        hotkeys.unregisterAll()
        if inputEnabled && !inputSuspended { hotkeys.registerAll(shiftSnapFills: shiftSnapFills) }
    }

    func moveSettingsChanged() { syncMover() }
    func allowBrowserTabs() { catalog.allowBrowserTabs() }

    func forgetLaunchHistory() {
        catalog.forgetHistory()
        catalog.markSearchDirty()
    }

    func deleteWorkspaceFromSettings(_ n: Int) { deleteWorkspace(n) }

    func renumberWorkspace(_ from: Int, to: Int) {
        workspaces.renumber(from, to: to, hud: hud)
    }

    func previewSummary() async -> String {
        await cache.summary()
    }

    // MARK: Setup helpers

    private func setUpStasher() {
        stasher.onNote = { [hud] text in hud.show(text, busy: false, hideAfter: 2.5) }
        stasher.onBoardChange = { [weak self] in
            guard let self else { return }
            listWindows(inventory.snapshot)
        }
        stasher.capture = { [cache] id, size in await cache.captureNow(id, size: size) }
        stasher.slide = { [stashOverlay] image, from, to, display, duration, easeIn, done in
            stashOverlay.slide(image, from: from, to: to, display: display, duration: duration, easeIn: easeIn, done: done)
        }
        stasher.finishSlide = { [stashOverlay] in stashOverlay.finish() }
        stasher.reduceMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    }

    private func setUpCatalogAndCache() {
        catalog.onAppsChanged = { [weak self] in
            guard let self else { return }
            cache.resetAppIcons()
            catalog.markSearchDirty()
            if state.isSearching {
                apply([.search(state.query)])
            } else if state.isLauncher {
                apply([.suggest])
            }
            composer.refreshSearch()
            assist.refreshSearch()
        }
        catalog.onTabsChanged = { [weak self] in
            guard let self else { return }
            catalog.markSearchDirty()
            if state.isSearching { apply([.search(state.query)]) } else if state.isLauncher { apply([.suggest]) }
        }
        catalog.onConsentNotice = { [hud] message in
            hud.show(message, busy: false, hideAfter: 5)
        }
        catalog.onBrowserConsentChanged = { [weak self] in self?.onBrowserConsentChanged?() }

        cache.onPreviewArrived = { [weak self] id in
            guard let self else { return }
            let inWorkspaces = workspaceState.isActive && workspaces.slotMatchesContain(id)
            if window.isShowing, inWorkspaces || (!workspaceState.isActive && !state.isLauncher && state.items.contains(id)) {
                window.noteStep("start preview \(id)")
                window.update(model())
                window.noteStep("preview \(id)")
            }
            composer.previewArrived(for: id)
            chooser.previewArrived(for: id)
        }
        cache.onSharpPreviewArrived = { [weak self] id in
            guard let self else { return }
            if window.isShowing, workspaceState.isActive, workspacePreview == .large,
               let n = workspaceState.selected, workspaces.slotMatchesContain(id, inWorkspace: n) {
                window.update(model())
            }
            composer.previewArrived(for: id)
            chooser.previewArrived(for: id)
        }

        workspaces.onChanged = { [weak self] in
            guard let self else { return }
            workspaceState.order = workspaces.recentFirst
            onWorkspacesChanged?()
            if workspaceState.isVisible { window.update(model()) }
        }
        workspaces.service.onFocusWillChange = { [weak self] in self?.lastFocusAt = CACurrentMediaTime() }
        workspaces.service.hidesOnly = Settings.debugHideOnly
        workspaces.service.appsInDrawers = { [stasher] in
            Set(stasher.board.entries.values.filter { $0.windowID != nil }.map(\.pid))
        }
        workspaces.service.onQuestion = { [weak self] run, screen in self?.chooser.ask(run, on: screen) }
        workspaceState.order = workspaces.recentFirst
    }

    private func setUpPanels() {
        window.onFirstFrame = { [weak self] kind, ms in self?.recordFirstFrame(kind, ms) }
        window.onChoose = { [weak self] index in
            guard let self else { return }
            if workspaceState.isActive {
                apply(workspaceState.choose(index: index), .workspaces)
                return
            }
            guard state.items.indices.contains(index) else { return }
            apply(state.choose(state.items[index]))
        }
        window.onSearchTextChange = { [weak self] text in
            guard let self else { return }
            apply(state.queryChanged(text))
        }
        window.onSearchCommand = { [weak self] input in
            guard let self else { return }
            if case .arrow = input { syncColumns() }
            if let id = state.selectedID, SearchItemID.kind(of: id) == .quitWindowless {
                state.hasWindowlessApps = !windowlessApps().isEmpty
            }
            apply(state.handle(input, holdKeyDown: false, from: .panel).effects)
            syncKeyNeeds()
        }
        window.takesCommand = { [weak self] key in self?.state.takesCommand(key) ?? true }
        window.onClickOutside = { [weak self] in self?.dismissAll() }
        snapper.onSnapped = { [weak self] memory in self?.assist.handleSnapped(memory) }
    }

    private func setUpHotkeys() {
        holdMonitor.tapHotkey = Settings.tapHotkey
        for (action, service) in hotkeys.snap {
            service.onPress = { [weak self] _ in
                guard let self, !inputSuspended else { return }
                guard AXIsProcessTrusted() else { return onNeedsPermission?() ?? () }
                if composer.isActive { return composer.handleSnapAction(action) }
                if assist.isActive { return assist.snapCurrentWindow(action) }
                chooser.dismiss()
                if state.isLauncher {
                    snapFromLauncher(action)
                } else {
                    snapper.snap(action)
                    reportSnapIfNotOwnApp()
                }
            }
        }
        for (action, service) in hotkeys.snapFill {
            service.onPress = { [weak self] _ in
                guard let self, !inputSuspended else { return }
                guard AXIsProcessTrusted() else { return onNeedsPermission?() ?? () }
                if composer.isActive { return composer.handleSnapAction(action) }
                if assist.isActive { return assist.snapCurrentWindow(action) }
                chooser.dismiss()
                snapAndFill(action)
            }
        }
        for (backward, service) in hotkeys.display {
            service.onPress = { [weak self] _ in
                guard let self, !inputSuspended else { return }
                guard AXIsProcessTrusted() else { return onNeedsPermission?() ?? () }
                if composer.isActive { return }
                assist.dismiss()
                chooser.dismiss()
                if state.isLauncher {
                    moveFromLauncherToNextDisplay(backward: backward)
                } else {
                    moveFocusedToNextDisplay(backward: backward)
                }
            }
        }
        for (edge, service) in hotkeys.stash {
            service.onPress = { [weak self] _ in
                guard let self, !inputSuspended else { return }
                guard AXIsProcessTrusted() else { return onNeedsPermission?() ?? () }
                if composer.isActive { return }
                assist.dismiss()
                chooser.dismiss()
                if state.isLauncher {
                    stashKeyInLauncher(edge)
                } else {
                    lastFocusAt = CACurrentMediaTime()
                    stasher.use(edge)
                }
            }
        }
        hotkeys.tap.onPress = { [weak self] time in
            guard let self, !inputSuspended else { return }
            guard AXIsProcessTrusted() else { return onNeedsPermission?() ?? () }
            if composer.isActive { composer.dismiss() }
            if assist.isActive { assist.dismiss() }
            chooser.dismiss()
            if workspaceState.isActive { apply(workspaceState.dismiss(), .workspaces) }
            pendingShow = (.tap, time)
            apply(state.toggleTap())
        }
    }

    private func setUpHoldMonitor() {
        holdMonitor.onKey = { [weak self] input, optionDown, commandDown in
            guard let self else { return false }
            if input.holdDirection(navigationKeys) != nil { syncColumns() }
            if case .tab = input, optionDown || commandDown {
                if composer.isActive { composer.dismiss() }
                if assist.isActive { assist.dismiss() }
                chooser.dismiss()
            }
            let before = workspaceState.isActive ? workspaceState.selectedIndex : state.selectedIndex
            let holding = holdMonitor.holding
            defer { logArrow(input, from: before, holding: holding) }
            let windowHold = state.phase == .holdPending || state.phase == .holding
            var startsWorkspaces = false
            if case .tab = input, optionDown, !commandDown, !workspaceState.isActive, !windowHold {
                startsWorkspaces = true
                workspaces.resetSlotCache()
                cache.resetHoldSharpCache()
                apply(state.dismiss())
            }
            if workspaceState.isActive || startsWorkspaces {
                workspaceState.canUndo = workspaces.service.canUndo
                let (swallow, effects) = workspaceState.handle(input, holdKeyDown: optionDown)
                if !effects.isEmpty {
                    pendingShow = (.hold, CACurrentMediaTime())
                    apply(effects, .workspaces)
                }
                syncKeyNeeds()
                return swallow
            }
            let wasHidden = state.phase == .hidden
            let (swallow, effects) = state.handle(input, holdKeyDown: commandDown, from: .eventTap)
            if !effects.isEmpty {
                if wasHidden { inventory.refreshSoon(reason: "hold") }
                pendingShow = (.hold, CACurrentMediaTime())
                apply(effects)
            }
            syncKeyNeeds()
            return swallow
        }
        holdMonitor.onOptionReleased = { [weak self] in
            guard let self else { return }
            apply(workspaceState.holdKeyReleased(), .workspaces)
            syncKeyNeeds()
        }
        holdMonitor.onCommandReleased = { [weak self] in
            guard let self else { return }
            apply(state.holdKeyReleased())
            syncKeyNeeds()
        }
        holdMonitor.logsRawEvents = Settings.debugKeyLog
    }

    private func setUpSystemObservers() {
        inventory.onChange = { [weak self] snapshot in
            guard let self else { return }
            workspaces.forgetClosedWindows(snapshot.windows)
            workspaces.service.refreshQuestion()
            listWindows(snapshot)
            cache.prune(windows: snapshot.windows)
            if !prewarmedWindows, !snapshot.windows.isEmpty {
                prewarmedWindows = true
                prewarm()
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.assist.handlesActivation(of: bundleID) || self.chooser.handlesActivation(of: bundleID) { return }
                    // A workspace coming back opens and focuses apps: ⌥ Tab stays, so Z can stop it.
                    if self.workspaceState.isActive, self.workspaces.service.restoring != nil { return }
                    guard self.state.isVisible || self.workspaceState.isActive || self.composer.isActive || self.assist.isActive
                        || self.chooser.isActive,
                          CACurrentMediaTime() - self.lastFocusAt > 1 else { return }
                    self.dismissAll()
                }
            }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.holdMonitor.ensureEnabled()
                self.mover.ensureEnabled()
                self.nextShowIsFirst = true
                self.prewarm()
            }
        }
    }

    // MARK: State & inventory helpers

    func report(_ activity: TourActivity) {
        if !activityMuted { onActivity?(activity) }
    }

    /// Focuses a window as choosing it in a switcher does (launch history, its Space, a fresh
    /// preview of the one left), without telling the tour.
    func focusQuietly(_ id: WindowID) {
        // The launcher it was chosen in had the keyboard, and only just closed.
        quietly { handleFocus(id, panelHadKeyboard: true) }
    }

    func quietly(_ body: () -> Void) {
        let was = activityMuted
        activityMuted = true
        body()
        activityMuted = was
    }

    func reportSnapIfNotOwnApp() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            report(.snapped)
        }
    }

    private func syncSuspended() {
        holdMonitor.paused = inputSuspended
        if inputSuspended {
            dismissAll()
            hotkeys.unregisterAll()
        } else if inputEnabled {
            hotkeys.registerAll(shiftSnapFills: shiftSnapFills)
        }
        syncMover()
    }

    private func syncMover() {
        let (move, resize) = moveModifiers
        let on = inputEnabled && movesWithModifiers && !inputSuspended && AXIsProcessTrusted() && (move != nil || resize != nil)
        if on { mover.configure(move: move, resize: resize == move ? nil : resize) }
        mover.isEnabled = on
    }

    func dismissAll() {
        composer.dismiss()
        assist.dismiss()
        chooser.dismiss()
        apply(state.dismiss())
        apply(workspaceState.dismiss(), .workspaces)
        syncKeyNeeds()
    }

    func listWindows(_ snapshot: WindowInventory.Snapshot) {
        catalog.updateWindows(snapshot.windows, hiddenWindowIDs: stasher.hiddenWindowIDs, showsMinimized: showsMinimizedWindows)
        catalog.markSearchDirty()
        apply(state.updateWindows(catalog.listedWindows.map(\.id), focusedID: snapshot.focusedID))
    }

    func stashedWindow(_ edge: StashEdge) -> WindowInfo? {
        guard let id = stasher.board.entries[edge]?.windowID else { return nil }
        return catalog.windowsByID[id] ?? inventory.snapshot.windows.first { $0.id == id }
    }

    func stashedTitle(_ edge: StashEdge) -> String? {
        let title = stashedWindow(edge)?.title ?? stasher.board.entries[edge]?.saved.title ?? ""
        return title.isEmpty ? nil : title
    }

    func syncKeyNeeds() {
        holdMonitor.holding = state.phase == .holdPending || state.phase == .holding || workspaceState.isActive
        holdMonitor.wantsCharacters = holdMonitor.holding
        holdMonitor.commandHold = state.phase == .holdPending || state.phase == .holding
    }

    // MARK: Effects

    private func apply(_ effects: [SwitcherEffect], _ switcher: Switcher = .windows) {
        let hadKeyboard = window.hasKeyboard   // before a .hide gives it back
        for effect in effects {
            switch effect {
            case .scheduleShow(let ms):
                showWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    let workspaces = switcher == .workspaces
                    if !(workspaces ? HoldMonitor.optionIsDown : HoldMonitor.commandIsDown) {
                        apply(workspaces ? workspaceState.holdKeyReleased() : state.holdKeyReleased(), switcher)
                        syncKeyNeeds()
                        return
                    }
                    pendingShow = (.hold, CACurrentMediaTime())
                    apply(workspaces ? workspaceState.showDelayElapsed() : state.showDelayElapsed(), switcher)
                }
                showWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: work)
            case .cancelScheduledShow:
                showWork?.cancel()
                showWork = nil
            case .show:
                show()
            case .hide:
                pendingShow = nil
                window.hide()
                cache.cancelPending()
            case .focus(let id):
                handleFocus(id, panelHadKeyboard: hadKeyboard)
            case .selectionChanged:
                guard window.isShowing else { break }
                window.update(model())
                if workspaceState.isActive { requestSharpImages() }
            case .takeKeyboard:
                report(.launcherOpened)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    window.noteStep("start take keyboard")
                    window.takeKeyboard()
                    window.noteStep("take keyboard")
                    catalog.refreshForOpen()
                }
            case .search(let query):
                catalog.ensureSearchIndex(board: stasher.board, stashedTitle: { [self] in stashedTitle($0) })
                apply(state.setResults(SearchGroup.arrange(catalog.searchIndex.search(query, limit: .max),
                                                          showsAllWindows: state.showsAllWindows)))
            case .suggest:
                apply(state.setSuggestions(catalog.suggestions(focusedID: inventory.snapshot.focusedID, board: stasher.board)))
            case .clearSearch:
                window.clearSearchText()
            case .restoreWorkspace(let n):
                guard let screen = workspaceScreen() else { break }
                workspaces.restore(n, on: screen) { [weak self] in self?.report(.workspaceRestored(n)) }
            case .saveWorkspace(let n):
                saveWorkspace(n, replacing: true)
            case .deleteWorkspace(let n):
                deleteWorkspace(n)
            case .freeEdge(let edge):
                stasher.free(edge, focuses: false)
            case .closeWindow(let id):
                closeWindow(actingID(id))
            case .minimizeWindow(let id):
                minimizeWindow(id)
            case .cantMinimize(let id):
                showCantMinimize(id)
            case .quitApp(let id):
                quitApp(of: actingID(id))
            case .restartApp(let id):
                restartApp(of: actingID(id))
            case .stashOnEdge(let id, let edge):
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.stash(id, on: edge) }
            case .cantAsk(let question):
                showCantAsk(question)
            case .newWindow(let id, let isPrivate):
                openNewWindow(for: id, isPrivate: isPrivate)
            case .saveNewWorkspace:
                if let n = workspaces.nextFreeNumber {
                    saveWorkspace(n, replacing: false)
                } else {
                    hud.show(L("All 9 workspaces are used: select one and press S to replace it"), busy: false, hideAfter: 4, tone: .failure)
                }
            case .nextDisplay:
                moveToNextDisplay()
            case .composeWorkspace:
                let screen = workspaceScreen()
                dismissAll()
                composer.open(on: screen)
            case .undoSwitch:
                undoSwitch()
            case .nothingToUndo:
                hud.show(L("Nothing to undo"), busy: false, hideAfter: 1.5)
            case .quitWindowlessApps:
                quitWindowlessApps()
            }
        }
        if !workspaceState.isActive { chosenScreen = nil }
        syncKeyNeeds()
    }

    private func handleFocus(_ id: WindowID, panelHadKeyboard: Bool) {
        switch SearchItemID.kind(of: id) {
        case .app(let index):
            if catalog.appCatalog.apps.indices.contains(index) {
                catalog.recordLaunch(catalog.appCatalog.apps[index].bundleID)
                catalog.markSearchDirty()
            }
            openApp(at: index)
            report(.launcherChose)
        case .tab(let index):
            switchToTab(at: index)
            report(.launcherChose)
        case .settings:
            onOpenSettings?()
        case .newWorkspace:
            dismissAll()
            composer.open(on: nil)
        case .quitWindowless:
            break  // Asked and confirmed instead (`quitWindowlessApps`).
        case .moreWindows:
            break  // Lists the rest instead (`SwitcherState.showsAllWindows`).
        case .edge(let edge):
            if let entry = stasher.board.entries[edge], entry.isShown, let window = stashedWindow(edge) {
                quietly { handleFocus(window.id, panelHadKeyboard: panelHadKeyboard) }
            } else {
                catalog.recordLaunch(stasher.board.entries[edge]?.saved.bundleID)
                catalog.markSearchDirty()
                lastFocusAt = CACurrentMediaTime()
                stasher.use(edge)
            }
        case .window:
            let info = catalog.windowsByID[id] ?? inventory.snapshot.windows.first { $0.id == id }
            catalog.recordLaunch(info?.bundleID,
                                 weight: state.closedLauncher ? 1 : LaunchHistory.switchWeight)
            catalog.markSearchDirty()
            report(state.closedLauncher ? .launcherChose : .windowSwitched)
            if let edge = stasher.hiddenEdge(of: id) {
                lastFocusAt = CACurrentMediaTime()
                stasher.use(edge)
                return
            }
            guard let info else { return }
            let left = inventory.snapshot.focusedID.flatMap { leftID in
                catalog.windowsByID[leftID] ?? inventory.snapshot.windows.first { $0.id == leftID }
            }
            lastFocusAt = CACurrentMediaTime()
            let bringForward: @MainActor @Sendable () -> Void = { [weak self] in
                guard let self else { return }
                let focus: @MainActor @Sendable (SpaceSwitcher.Result) -> Void = { [weak self] space in
                    guard let self else { return }
                    inventory.willFocus(info.id)
                    focuser.focus(info)
                    reportFocus(info, space: space)
                }
                if info.kind == .otherSpace {
                    SpaceSwitcher.moveToSpace(of: info.id, completion: focus)
                } else {
                    focus(.notNeeded)
                }
            }
            if panelHadKeyboard || info.kind == .otherSpace {
                // Once the panel is gone: closing one that had the keyboard hands it back to the
                // app that was in front, which could undo the switch.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: bringForward)
            } else {
                // Not now: this runs inside the ⌘ release, before the app being left gets it.
                holdMonitor.afterCommandRelease(bringForward)
            }
            if let left, left.id != id {
                cache.captureAfterSwitch(left) { [weak self] in self?.state.isVisible ?? false }
            }
        }
    }

    private func show() {
        let event = pendingShow ?? (.tap, CACurrentMediaTime())
        pendingShow = nil
        guard let screen = targetScreen() else { return }
        showsPreviewsNote = PreviewsNote.shows(previewsOn: SnapshotService.isAllowed, timesShown: Settings.previewsNoteShows,
                                               launcher: !workspaceState.isActive && state.isLauncher, tourRunning: tourRunning)
        if showsPreviewsNote { Settings.previewsNoteShows += 1 }
        window.show(model(), on: screen, kind: event.kind, eventTime: event.eventTime,
                    reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window.noteStep("start tap check")
            holdMonitor.ensureEnabled()
            window.noteStep("tap check")
            onWillShow?()
            window.noteStep("permissions and menu")
        }
        guard !workspaceState.isActive else {
            requestSharpImages()
            refreshWorkspacePreviews()
            return
        }
        inventory.refreshSoon(reason: "show")
        if !state.isLauncher {
            cache.refreshCardPreviews(visible: state.items, selected: state.selectedID, windows: inventory.snapshot.windows)
        }
    }

    private func refreshWorkspacePreviews() {
        guard SnapshotService.isAllowed, let screen = workspaceScreen() else { return }
        let selected = workspaceState.selected
        let numbers = (selected.map { [$0] } ?? []) + workspaceState.items.filter { $0 != selected }
        var ids: [WindowID] = []
        let windows = inventory.snapshot.windows
        for n in numbers {
            guard let workspace = workspaces[n] else { continue }
            for (_, id) in workspaces.slotWindows(for: workspace, on: screen, windows: windows).sorted(by: { $0.key < $1.key })
            where !ids.contains(id) { ids.append(id) }
        }
        cache.refreshCardPreviews(visible: ids, selected: nil, windows: windows)
    }

    private func requestSharpImages() {
        guard SnapshotService.isAllowed, workspacePreview == .large, let n = workspaceState.selected,
              let screen = workspaceScreen(), let saved = workspaces[n] else { return }
        let narrowed = workspaces.onDisplay(saved, screen: screen).workspace
        let drawnWidth = window.largePreviewSize(previewSize, on: screen).width * screen.backingScaleFactor
        let windows = inventory.snapshot.windows
        let matches = workspaces.slotWindows(for: saved, on: screen, windows: windows)
        cache.requestSharpPreviews(workspace: narrowed, slotMatches: matches, drawnWidth: drawnWidth, windows: windows)
    }

    // MARK: Workspaces & displays

    private func saveWorkspace(_ n: Int, replacing: Bool) {
        guard let screen = workspaceScreen() else { return }
        if workspaces.saveCaptured(n, on: screen, replacing: replacing, hud: hud), !replacing {
            report(.workspaceSaved(n))
        }
    }

    private func undoSwitch() {
        lastFocusAt = CACurrentMediaTime()
        workspaces.undoSwitch { [weak self] id in
            // Not a window put away since; one in a drawer slides in.
            guard let self, let window = inventory.snapshot.windows.first(where: { $0.id == id }),
                  window.kind == .onScreen || stasher.hiddenEdge(of: id) != nil else { return }
            focusQuietly(id)
        }
    }

    private func deleteWorkspace(_ n: Int) {
        workspaces.delete(n, hud: hud)
    }

    private func moveToNextDisplay() {
        let screens = NSScreen.screens
        let frames = DisplayArea.all.map(\.frame)
        let current = (window.screen ?? targetScreen()).flatMap { screens.firstIndex(of: $0) }
        guard let next = DisplayOrder.next(from: current, among: frames, backward: false) else {
            hud.show(L("There's only one display"), busy: false, hideAfter: 1.5, tone: .failure)
            return
        }
        chosenScreen = screens[next]
        workspaces.resetSlotCache()
        cache.resetHoldSharpCache()
        window.move(to: screens[next], model: model())
        syncColumns()
        Log.app.info("workspace switcher moved to \(screens[next].localizedName, privacy: .public)")
        if workspaceState.isActive {
            requestSharpImages()
            refreshWorkspacePreviews()
        }
    }

    func targetScreen() -> NSScreen? {
        if let chosenScreen, NSScreen.screens.contains(chosenScreen) { return chosenScreen }
        let snapshot = inventory.snapshot
        if let id = snapshot.focusedID, let w = snapshot.windows.first(where: { $0.id == id }), w.isOnScreen,
           let screen = Screens.screen(containingAXRect: w.frame) {
            return screen
        }
        return Screens.withPointer() ?? NSScreen.screens.first
    }

    func workspaceScreen() -> NSScreen? {
        targetScreen() ?? NSScreen.screens.first
    }

    private func syncColumns() {
        if workspaceState.isActive {
            if let drawn = window.drawnColumns(for: .workspaces) {
                workspaceState.columns = drawn
            } else if let screen = targetScreen() {
                workspaceState.columns = window.columns(forCount: workspaceState.cardCount, showsSearchBar: false,
                                                        largePreview: workspacePreview == .large ? previewSize : nil, on: screen)
            }
        } else if state.isLauncher {
            state.columns = 1
        } else if let drawn = window.drawnColumns(for: .windows) {
            state.columns = drawn
        } else if let screen = targetScreen() {
            state.columns = window.columns(forCount: state.items.count, showsSearchBar: false, on: screen)
        }
    }

    private func logArrow(_ input: KeyInput, from before: Int?, holding: Bool) {
        guard keyLogEnabled, let direction = input.holdDirection(navigationKeys) else { return }
        if case .character = input, !holding { return }
        let (columns, count, after) = workspaceState.isActive
            ? (workspaceState.columns, workspaceState.cardCount, workspaceState.selectedIndex)
            : (state.columns, state.items.count, state.selectedIndex)
        Log.keys.info("arrow \(String(describing: direction), privacy: .public): columns \(columns) cards \(count) selected \(before ?? -1) → \(after ?? -1)")
    }

    private func recordFirstFrame(_ kind: SwitcherWindowController.ShowKind, _ ms: Double) {
        let first = nextShowIsFirst
        nextShowIsFirst = false
        timings.record(kind == .tap ? .tap : .hold, ms: ms, first: first)
        Log.app.info("show (\(kind == .tap ? "tap" : "hold", privacy: .public))\(first ? " first" : "", privacy: .public): event → first frame \(fmt(ms), privacy: .public) ms")
    }

    private func screensChanged() {
        dismissAll()
        workspaces.service.displaysChanged()
        window.removeSurfaces(except: NSScreen.screens)
        nextShowIsFirst = true
        prewarm()
    }

    private func prewarm() {
        for item in prewarmWork { item.cancel() }
        prewarmWork.removeAll()
        for (i, screen) in NSScreen.screens.enumerated() {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                for model in prewarmModels() { window.prewarm(on: screen, model: model) }
            }
            prewarmWork.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2 * Double(i), execute: work)
        }
    }

    static func uniqueNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }
}
