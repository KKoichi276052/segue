import AppKit
import QuartzCore
import SegueCore
import SegueSystem
import SegueUI

/// Window, app, tab, display, snap, and stash actions triggered from the switchers and launcher.
extension SwitcherCoordinator {
    static let restartWait: TimeInterval = 30
    static let newWindowWait: TimeInterval = 3
    static let launchWait: TimeInterval = 10

    /// The window a launcher row's ⌘ W, ⌘ Q and ⌘ R act on: a stashed row's window while open.
    func actingID(_ id: WindowID) -> WindowID {
        guard case .edge(let edge) = SearchItemID.kind(of: id) else { return id }
        return stashedWindow(edge)?.id ?? id
    }

    /// What a launcher row represents for snapping, moving, and stashing.
    enum LauncherRowTarget {
        case window(WindowInfo)
        case app(AppCatalog.App)
        case edge(StashEdge)
    }

    func launcherRowTarget(_ id: WindowID) -> LauncherRowTarget? {
        switch SearchItemID.kind(of: id) {
        case .window:
            return inventory.snapshot.windows.first { $0.id == id }.map { .window($0) }
        case .app(let index):
            let apps = catalog.appCatalog.apps
            guard apps.indices.contains(index) else { return nil }
            let app = apps[index]
            if let window = catalog.listedWindows.first(where: { $0.bundleID != nil && $0.bundleID == app.bundleID }) {
                return .window(window)
            }
            return .app(app)
        case .edge(let edge):
            return stasher.board.entries[edge] != nil ? .edge(edge) : nil
        case .tab, .settings, .newWorkspace, .quitWindowless, .moreWindows:
            return nil
        }
    }

    /// The app behind a launcher row: a window's, an app row's, a tab's browser, or a stashed row's app.
    func launcherRowApp(_ id: WindowID) -> (bundleID: String?, url: URL?, running: NSRunningApplication?, name: String)? {
        func running(_ bundleID: String?) -> NSRunningApplication? {
            bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        }
        switch SearchItemID.kind(of: id) {
        case .window:
            guard let info = inventory.snapshot.windows.first(where: { $0.id == id }) else { return nil }
            let app = NSRunningApplication(processIdentifier: info.pid)
            return (info.bundleID, app?.bundleURL, app, info.appName)
        case .app(let index):
            let apps = catalog.appCatalog.apps
            guard apps.indices.contains(index) else { return nil }
            let entry = apps[index]
            return (entry.bundleID, entry.url, running(entry.bundleID), entry.name)
        case .tab(let index):
            let tabs = catalog.tabService.tabs
            guard tabs.indices.contains(index) else { return nil }
            let browser = tabs[index].browser
            let app = running(browser.bundleID)
            return (browser.bundleID, app?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID),
                    app, browser.name)
        case .edge(let edge):
            if let window = stashedWindow(edge) { return launcherRowApp(window.id) }
            guard let saved = stasher.board.entries[edge]?.saved, !saved.bundleID.isEmpty else { return nil }
            return (saved.bundleID, NSWorkspace.shared.urlForApplication(withBundleIdentifier: saved.bundleID),
                    running(saved.bundleID), saved.appName)
        case .settings, .newWorkspace, .quitWindowless, .moreWindows:
            return nil
        }
    }

    // MARK: Tabs & apps

    func switchToTab(at index: Int) {
        let tabs = catalog.tabService.tabs
        guard tabs.indices.contains(index) else { return }
        let tab = tabs[index]
        lastFocusAt = CACurrentMediaTime()
        catalog.tabService.switchTo(tab) { [weak self] ok in
            guard let self else { return }
            if ok {
                catalog.recordRecentTab(tab)
            } else {
                hud.show(L("Couldn't switch to the tab in \(tab.browser.name)"), busy: false, hideAfter: 3, tone: .failure)
            }
        }
    }

    func openApp(at index: Int) {
        let apps = catalog.appCatalog.apps
        guard apps.indices.contains(index) else { return }
        let app = apps[index]
        lastFocusAt = CACurrentMediaTime()
        catalog.appCatalog.open(app) { [hud] ok in
            guard !ok else { return }
            hud.show(L("Couldn't open \(app.name)"), busy: false, hideAfter: 3, tone: .failure)
        }
    }

    // MARK: Close, minimize, quit, restart

    func closeWindow(_ id: WindowID) {
        if case .edge(let edge) = SearchItemID.kind(of: id) {
            let text = stasher.board.entries[edge].map { L("\($0.appName) has no window on \(edge.arrow)") }
                ?? L("Its app has no window on \(edge.arrow)")
            hud.show(text, busy: false, hideAfter: 2, tone: .failure)
            return
        }
        guard let info = inventory.snapshot.windows.first(where: { $0.id == id }) else { return }
        let name = info.title.isEmpty ? info.appName : info.title
        focuser.close(id) { [hud] result in
            let text = switch result {
            case .pressed: L("Closed \(name)")
            case .noElement: L("Can't close \(name) on another desktop")
            case .noButton: L("\(name) can't be closed")
            }
            let tone: StatusHUD.Tone = if case .pressed = result { .success } else { .failure }
            hud.show(text, busy: false, hideAfter: 2, tone: tone)
        }
    }

    func minimizeWindow(_ id: WindowID) {
        guard let info = inventory.snapshot.windows.first(where: { $0.id == id }) else { return }
        let name = info.title.isEmpty ? info.appName : info.title
        focuser.minimize(id) { [hud] result in
            let text = switch result {
            case .minimized: L("Minimized \(name)")
            case .alreadyMinimized: L("\(name) is already minimized")
            case .noElement: L("Can't minimize \(name) on another desktop")
            case .fullScreen: L("\(name) is in full screen, so it can't be minimized")
            case .refused: L("\(name) can't be minimized")
            }
            let tone: StatusHUD.Tone = if case .minimized = result { .success } else { .failure }
            hud.show(text, busy: false, hideAfter: 2, tone: tone)
        }
    }

    func showCantMinimize(_ id: WindowID) {
        let text = switch SearchItemID.kind(of: id) {
        case .settings: L("Press return to open Segue Settings")
        case .newWorkspace: L("Press return to make a new workspace")
        case .quitWindowless: L("Press return to quit the apps with no windows")
        case .moreWindows: L("Press return to show the other windows")
        case .app: L("Choose one of its windows to minimize it")
        case .tab: L("Tabs can't be minimized")
        case .edge(let edge): L("Free \(edge.arrow) first (⌘⌫), then minimize its window")
        case .window: L("Choose a window")
        }
        hud.show(text, busy: false, hideAfter: 2.5, tone: .failure)
    }

    func showCantAsk(_ question: SwitcherState.Asking) {
        let text = switch (question, SearchItemID.kind(of: question.windowID)) {
        case (_, .settings): L("Press return to open Segue Settings")
        case (_, .newWorkspace): L("Press return to make a new workspace")
        case (.quit, .quitWindowless): L("Every open app has a window")
        case (_, .quitWindowless): L("Press return to quit the apps with no windows")
        case (_, .moreWindows): L("Press return to show the other windows")
        case (.replaceEdge, _): L("Open the tab first, then put its window in the drawer")
        case (.close, .app): L("Choose one of its windows to close it")
        case (.close, .tab): L("Tabs can't be closed from here")
        case (.quit, .tab): L("Choose the browser's window to quit it")
        case (_, .tab): L("Choose the browser's window to restart it")
        default: L("Choose a window")
        }
        hud.show(text, busy: false, hideAfter: 2.5, tone: .failure)
    }

    func quitApp(of id: WindowID) {
        guard let (app, name) = runningApp(of: id, restarting: false) else { return }
        let ok = app.terminate()
        Log.app.info("quit \(name, privacy: .public): \(ok ? "asked" : "refused", privacy: .public)")
        hud.show(ok ? L("Quitting \(name)") : L("\(name) can't be quit"), busy: false, hideAfter: 2, tone: ok ? .info : .failure)
    }

    func restartApp(of id: WindowID) {
        guard let (app, name) = runningApp(of: id, restarting: true), let url = app.bundleURL else { return }
        let pid = app.processIdentifier
        guard restartingPIDs.insert(pid).inserted else { return }
        guard app.terminate() else {
            restartingPIDs.remove(pid)
            Log.app.info("restart \(name, privacy: .public): refused")
            hud.show(L("\(name) can't be quit, so it can't be restarted"), busy: false, hideAfter: 3, tone: .failure)
            return
        }
        Log.app.info("restart \(name, privacy: .public): asked to quit")
        hud.show(L("Restarting \(name)"), busy: true, hideAfter: nil)
        let deadline = ContinuousClock.now + .seconds(Self.restartWait)
        pollRestart(app: app, pid: pid, name: name, url: url, deadline: deadline)
    }

    private func pollRestart(app: NSRunningApplication, pid: pid_t, name: String, url: URL, deadline: ContinuousClock.Instant) {
        if app.isTerminated {
            restartingPIDs.remove(pid)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [hud] running, error in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if let error { Log.app.error("restart \(name, privacy: .public): open failed: \(error.localizedDescription, privacy: .public)") }
                        hud.show(running != nil ? L("Restarted \(name)") : L("\(name) quit but didn't open again"),
                                 busy: false, hideAfter: 2.5, tone: running != nil ? .success : .failure)
                    }
                }
            }
        } else if ContinuousClock.now >= deadline {
            restartingPIDs.remove(pid)
            Log.app.info("restart \(name, privacy: .public): didn't quit in time")
            hud.show(L("\(name) didn't quit, so it wasn't restarted"), busy: false, hideAfter: 3, tone: .failure)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.pollRestart(app: app, pid: pid, name: name, url: url, deadline: deadline)
            }
        }
    }

    // MARK: Quit apps with no windows

    /// Running apps with no window open, by name: never Segue or Finder.
    func windowlessApps() -> [AppRecord] {
        WindowlessApps.find(apps: AppRecord.running(), windows: inventory.snapshot.windows,
                            onScreen: WindowServer.list(onScreenOnly: true), ownPID: ProcessInfo.processInfo.processIdentifier)
    }

    /// Quits the apps the row named when it asked that still have no window, the usual kind
    /// of quit, so an app with unsaved work asks first.
    func quitWindowlessApps() {
        let asked = askedWindowless
        askedWindowless = []
        let apps = windowlessApps().filter { asked.contains($0.pid) }
        guard !apps.isEmpty else {
            hud.show(L("Every open app has a window"), busy: false, hideAfter: 2.5, tone: .failure)
            return
        }
        var quitting: [String] = []
        var refused: [String] = []
        for app in apps {
            guard let running = NSRunningApplication(processIdentifier: app.pid), !running.isTerminated else { continue }
            if running.terminate() { quitting.append(app.name) } else { refused.append(app.name) }
        }
        Log.app.info("quit windowless: \(quitting.count) asked, \(refused.count) refused")
        let refusedNames = localizedList(refused)
        let text = switch (quitting.count, refused.isEmpty) {
        case (0, _): L("\(refusedNames) can't be quit")
        case (1, true): L("Quitting \(quitting[0])")
        case (_, true): L("Quitting \(quitting.count) apps")
        case (_, false): L("Quitting \(quitting.count) apps; \(refusedNames) can't be quit")
        }
        hud.show(text, busy: false, hideAfter: 2.5, tone: refused.isEmpty ? .info : .failure)
    }

    private func runningApp(of id: WindowID, restarting: Bool) -> (NSRunningApplication, String)? {
        let app: NSRunningApplication?
        let name: String
        switch SearchItemID.kind(of: id) {
        case .window:
            guard let info = inventory.snapshot.windows.first(where: { $0.id == id }) else { return nil }
            app = NSRunningApplication(processIdentifier: info.pid)
            name = info.appName
        case .app(let index):
            let apps = catalog.appCatalog.apps
            guard apps.indices.contains(index) else { return nil }
            let entry = apps[index]
            app = entry.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
            name = entry.name
        case .edge(let edge):
            guard let saved = stasher.board.entries[edge]?.saved else { return nil }
            app = saved.bundleID.isEmpty ? nil : NSRunningApplication.runningApplications(withBundleIdentifier: saved.bundleID).first
            name = saved.appName
        case .tab, .settings, .newWorkspace, .quitWindowless, .moreWindows:
            return nil
        }
        guard let app else {
            hud.show(L("\(name) isn't running"), busy: false, hideAfter: 2, tone: .failure)
            return nil
        }
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            hud.show(restarting ? L("Segue can't restart itself") : L("Segue can't quit itself"), busy: false, hideAfter: 2, tone: .failure)
            return nil
        }
        return (app, name)
    }

    // MARK: New & private windows

    func openNewWindow(for id: WindowID, isPrivate: Bool) {
        guard let target = launcherRowApp(id) else { return }
        let name = target.name
        if target.running?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            hud.show(L("Segue has no windows to open"), busy: false, hideAfter: 2, tone: .failure)
            return
        }
        if isPrivate, !catalog.isBrowser(target.bundleID) {
            hud.show(L("\(name) isn't a browser, so it has no private window"), busy: false, hideAfter: 2.5, tone: .failure)
            return
        }
        dismissAll()
        catalog.recordLaunch(target.bundleID)
        catalog.markSearchDirty()
        lastFocusAt = CACurrentMediaTime()
        if let app = target.running, !app.isTerminated {
            pressNewWindow(in: app, name: name, isPrivate: isPrivate)
        } else if let url = target.url {
            launchForNewWindow(url, bundleID: target.bundleID, name: name, isPrivate: isPrivate)
        }
    }

    private func pressNewWindow(in app: NSRunningApplication, name: String, isPrivate: Bool) {
        let pid = app.processIdentifier
        let before = Set(inventory.snapshot.windows.filter { $0.pid == pid }.map(\.id))
        inventory.onAccessibilityThread { [weak self] in
            let pressed = AppMenu.pressNewWindow(pid: pid, isPrivate: isPrivate)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    Log.app.info("new \(isPrivate ? "private " : "", privacy: .public)window in \(name, privacy: .public): \(pressed ? "pressed" : "no menu item", privacy: .public)")
                    guard pressed else {
                        self.hud.show(isPrivate ? L("\(name) has no New Private Window in its menus") : L("\(name) has no New Window in its menus"),
                                      busy: false, hideAfter: 2.5, tone: .failure)
                        return
                    }
                    self.focusNewWindow(pid: pid, besides: before, until: ContinuousClock.now + .seconds(Self.newWindowWait))
                }
            }
        }
    }

    private func focusNewWindow(pid: pid_t, besides before: Set<WindowID>, until deadline: ContinuousClock.Instant) {
        if let window = inventory.snapshot.windows.first(where: { $0.pid == pid && !before.contains($0.id) }) {
            lastFocusAt = CACurrentMediaTime()
            focuser.focus(window)
        } else if ContinuousClock.now >= deadline {
            lastFocusAt = CACurrentMediaTime()
            _ = NSRunningApplication(processIdentifier: pid)?.activate()
        } else if NSRunningApplication(processIdentifier: pid)?.isTerminated != false {
            return
        } else {
            inventory.refreshSoon(reason: "new window")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.focusNewWindow(pid: pid, besides: before, until: deadline)
            }
        }
    }

    private func launchForNewWindow(_ url: URL, bundleID: String?, name: String, isPrivate: Bool) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let incognitoFlag = isPrivate && BrowserTabs.browser(bundleID: bundleID)?.family == .chromium
        if incognitoFlag { configuration.arguments = ["--incognito"] }
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] running, error in
            if let error { Log.app.error("new window: couldn't open \(name, privacy: .public): \(error.localizedDescription, privacy: .public)") }
            let pid = running?.processIdentifier
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    guard let pid else {
                        self.hud.show(L("Couldn't open \(name)"), busy: false, hideAfter: 3, tone: .failure)
                        return
                    }
                    if isPrivate, !incognitoFlag {
                        self.pressPrivateWindowAfterLaunch(pid: pid, name: name, until: ContinuousClock.now + .seconds(Self.launchWait))
                    }
                }
            }
        }
    }

    private func pressPrivateWindowAfterLaunch(pid: pid_t, name: String, until deadline: ContinuousClock.Instant) {
        guard NSRunningApplication(processIdentifier: pid)?.isTerminated == false else { return }
        inventory.onAccessibilityThread { [weak self] in
            let pressed = AppMenu.pressNewWindow(pid: pid, isPrivate: true)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !pressed else { return }
                    if ContinuousClock.now >= deadline {
                        self.hud.show(L("\(name) opened, but has no New Private Window in its menus"), busy: false, hideAfter: 3, tone: .failure)
                    } else if NSRunningApplication(processIdentifier: pid)?.isTerminated == false {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                            self?.pressPrivateWindowAfterLaunch(pid: pid, name: name, until: deadline)
                        }
                    }
                }
            }
        }
    }

    // MARK: Snapping, display moves, and stashing

    func snapAndFill(_ action: SnapAction) {
        Settings.assistUsed()
        if state.isLauncher {
            snapFromLauncher(action, staysAtStep: true) { [weak self] memory in
                self?.assist.open(after: memory)
            }
            return
        }
        snapper.snap(action, staysAtStep: true) { [weak self] memory in
            guard let self, let memory else { return }
            dismissAll()
            assist.open(after: memory)
        }
        reportSnapIfNotOwnApp()
    }

    func snapFromLauncher(_ action: SnapAction, staysAtStep: Bool = false, then: ((Snap.Memory) -> Void)? = nil) {
        guard let id = state.selectedID else {
            hud.show(L("Choose a window to snap"), busy: false, hideAfter: 2, tone: .failure)
            return
        }
        let target: WindowInfo
        switch launcherRowTarget(id) {
        case .window(let window):
            target = window
        case .app(let app):
            hud.show(L("\(app.name) has no window to snap"), busy: false, hideAfter: 2, tone: .failure)
            return
        case .edge(let edge):
            hud.show(L("Free \(edge.arrow) first (⌘⌫), then snap its window"), busy: false, hideAfter: 2.5, tone: .failure)
            return
        case nil:
            if case .tab = SearchItemID.kind(of: id) {
                hud.show(L("Open the tab first, then snap its window"), busy: false, hideAfter: 2.5, tone: .failure)
            } else {
                hud.show(L("Choose a window to snap"), busy: false, hideAfter: 2, tone: .failure)
            }
            return
        }
        dismissAll()
        let name = target.title.isEmpty ? target.appName : target.title
        snapper.snap(action, window: target.id, staysAtStep: staysAtStep) { [weak self] memory in
            guard let self else { return }
            guard let memory else {
                hud.show(target.kind == .otherSpace ? L("Can't snap \(name) on another desktop") : L("Couldn't snap \(name)"),
                         busy: false, hideAfter: 2.5, tone: .failure)
                return
            }
            report(.snapped)
            lastFocusAt = CACurrentMediaTime()
            // As choosing it would: counts toward most used, hops to its Space if needed.
            focusQuietly(target.id)
            then?(memory)
        }
    }

    func moveFocusedToNextDisplay(backward: Bool) {
        displayMover.moveFocused(backward: backward) { [weak self] step in
            guard let self else { return }
            switch step {
            case .moved: break
            case .onlyOneDisplay: hud.show(L("There's only one display"), busy: false, hideAfter: 1.5, tone: .failure)
            case .noWindow: hud.show(L("No window to move"), busy: false, hideAfter: 2, tone: .failure)
            case .fullScreen: hud.show(L("Leave full screen first, then move the window"), busy: false, hideAfter: 2.5, tone: .failure)
            }
        }
    }

    func moveFromLauncherToNextDisplay(backward: Bool) {
        guard let id = state.selectedID else {
            hud.show(L("Choose a window to move"), busy: false, hideAfter: 2, tone: .failure)
            return
        }
        let info: WindowInfo
        switch launcherRowTarget(id) {
        case .window(let window):
            info = window
        case .app(let app):
            hud.show(L("\(app.name) has no window to move"), busy: false, hideAfter: 2, tone: .failure)
            return
        case .edge(let edge):
            hud.show(L("Free \(edge.arrow) first (⌘⌫), then move its window"), busy: false, hideAfter: 2.5, tone: .failure)
            return
        case nil:
            if case .tab = SearchItemID.kind(of: id) {
                hud.show(L("Open the tab first, then move its window"), busy: false, hideAfter: 2.5, tone: .failure)
            } else {
                hud.show(L("Choose a window to move"), busy: false, hideAfter: 2, tone: .failure)
            }
            return
        }
        let displays = DisplayArea.all
        guard let next = DisplayMove.next(info.frame, among: displays.map { ($0.frame, $0.visible) }, backward: backward) else {
            hud.show(L("There's only one display"), busy: false, hideAfter: 1.5, tone: .failure)
            return
        }
        dismissAll()
        bring(info, to: displays[next.index])
    }

    private func bring(_ info: WindowInfo, to display: DisplayArea) {
        lastFocusAt = CACurrentMediaTime()
        let focus: @MainActor @Sendable (SpaceSwitcher.Result) -> Void = { [weak self] space in
            guard let self else { return }
            lastFocusAt = CACurrentMediaTime()
            focuser.focus(info)
            reportFocus(info, space: space)
        }
        switch info.kind {
        case .onScreen, .appHidden:
            moveWindow(info, to: display) { _ in focus(.notNeeded) }
        case .minimized:
            focus(.notNeeded)
            moveWindow(info, to: display)
        case .otherSpace:
            SpaceSwitcher.moveToSpace(of: info.id) { [weak self] space in
                focus(space)
                self?.moveWindow(info, to: display, attempts: 6)
            }
        }
    }

    private func moveWindow(_ info: WindowInfo, to display: DisplayArea, attempts: Int = 1,
                            done: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        displayMover.move(info.id, to: display) { [weak self] result in
            guard let self else { return }
            switch result {
            case .moved: done?(true)
            case .alreadyThere: done?(false)
            case .unreachable where attempts > 1:
                inventory.refreshSoon(reason: "move to display")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    self?.moveWindow(info, to: display, attempts: attempts - 1, done: done)
                }
            case .unreachable:
                let name = info.title.isEmpty ? info.appName : info.title
                hud.show(L("Couldn't move \(name) to \(display.name)"), busy: false, hideAfter: 2.5, tone: .failure)
                done?(false)
            }
        }
    }

    func stashKeyInLauncher(_ edge: StashEdge) {
        guard let id = state.selectedID else {
            hud.show(L("Choose a window to put in the drawer"), busy: false, hideAfter: 2, tone: .failure)
            return
        }
        let occupied: Bool
        if let entry = stasher.board.entries[edge] {
            switch launcherRowTarget(id) {
            case .window(let info): occupied = entry.windowID != info.id
            case .app(let app): occupied = entry.windowID != nil || entry.saved.bundleID != app.bundleID
            case .edge(let from): occupied = from != edge
            case nil: occupied = false
            }
        } else {
            occupied = false
        }
        let effects = state.stashKeyPressed(edge, occupied: occupied)
        for effect in effects {
            switch effect {
            case .hide:
                window.hide()
                cache.cancelPending()
            case .selectionChanged:
                if window.isShowing { window.update(model()) }
            case .stashOnEdge(let targetID, let targetEdge):
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.stash(targetID, on: targetEdge) }
            case .cantAsk(let question):
                showCantAsk(question)
            default:
                break
            }
        }
        syncKeyNeeds()
    }

    func stash(_ id: WindowID, on edge: StashEdge) {
        lastFocusAt = CACurrentMediaTime()
        switch launcherRowTarget(id) {
        case .window(let info):
            stasher.stash(info, on: edge)
        case .app(let app):
            let slot = Workspace.Slot(bundleID: app.bundleID ?? "", appPath: app.url.path, appName: app.name, title: "",
                                      unitFrame: StashGeometry.defaultUnitFrame(edge), display: "")
            stasher.stash(app: slot, on: edge)
        case .edge(let from):
            stasher.move(from, to: edge)
        case nil:
            break
        }
    }

    /// Logs what ended up in front shortly after a switch, to diagnose Space-switch misses.
    func reportFocus(_ target: WindowInfo, space: SpaceSwitcher.Result) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            let front = NSWorkspace.shared.frontmostApplication
            let focused = inventory.snapshot.focusedID
            let showing = SpaceRoute.compute(windowSpaces: PrivateAPI.spaces(ofWindow: target.id) ?? [],
                                             displays: PrivateAPI.displaySpaces() ?? []) == nil
            let ok = front?.processIdentifier == target.pid && focused == target.id && showing
            Log.focus.notice("""
                after switch to \(target.id) (\(target.appName, privacy: .public), \(target.kind.rawValue, privacy: .public)): \
                \(space.description, privacy: .public); front is \(front?.localizedName ?? "none", privacy: .public), \
                focused window \(focused.map(String.init) ?? "none", privacy: .public), \
                its Space \(showing ? "showing" : "not showing", privacy: .public) [\(ok ? "ok" : "MISSED", privacy: .public)]
                """)
        }
    }
}
