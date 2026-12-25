import AppKit
import ApplicationServices
import SegueCore

/// Keeps the list of windows current. The list is built
/// at launch and updated from notifications, never built when the hotkey is pressed:
/// reading `snapshot` costs nothing.
///
/// Threading: Accessibility calls, observers and all mutable state below live on one
/// `AXThread`. Results are published to the main thread.
public final class WindowInventory: @unchecked Sendable {
    public struct Snapshot: Equatable, Sendable {
        /// Most recently used first.
        public var windows: [WindowInfo] = []
        /// The focused window of the frontmost app, when known.
        public var focusedID: WindowID?
        /// How long the last refresh took.
        public var refreshMs: Double = 0
        public var refreshCount = 0

        public init() {}
    }

    /// Called on the main thread when the snapshot changes.
    @MainActor public var onChange: ((Snapshot) -> Void)?
    /// Called on the main thread when the focused window closed while its app was frontmost.
    @MainActor public var onFocusedWindowClosed: ((FocusAfterClose.Closed) -> Void)?
    @MainActor public private(set) var snapshot = Snapshot()
    /// Segue is about to unhide an app itself (see `unhideApp`).
    @MainActor var onWillUnhideApp: ((pid_t) -> Void)?

    private let thread = AXThread()
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    // AX-thread state.
    private var apps: [AppRecord] = []
    private var axWindows: [Int32: [(record: AXWindowRecord, element: AXUIElement)]] = [:]
    private var axReadPIDs: Set<Int32> = []
    /// Apps skipped while none of their windows was big and visible enough to list: read as
    /// soon as one is (a window fading in or growing changes neither the Window Server
    /// signature nor an observed attribute, so nothing else would mark them dirty).
    private var skippedPIDs: Set<Int32> = []
    private var dirty: Set<Int32> = []
    private var observers: [Int32: AXObserver] = [:]
    private var observedWindows: [Int32: Set<WindowID>] = [:]
    private var serverSignature: [Int32: [WindowID: Bool]] = [:]
    private var titles: [WindowID: String] = [:]
    private var elements: [WindowID: AXUIElement] = [:]
    private var recency = RecencyList()
    private var focusedID: WindowID?
    /// The window Segue is bringing forward.
    private var choice = FocusChoice()
    /// The frontmost app. Focus notifications from other apps (a background app opening a
    /// window) must not change the recency order.
    private var frontmostPID: Int32?
    /// The last focused window, kept when its app is left with none, so its close is noticed.
    private var lastFocused: FocusAfterClose.Closed?
    /// `lastFocused` was matched to an Accessibility element, so losing it means it closed.
    private var lastFocusedSeen = false
    /// Quick looks while the last focused window is closing: every 40 ms, up to 1.6 s.
    private var closingChecks = 0
    private static let closingCheckInterval: TimeInterval = 0.04
    private static let closingCheckLimit = 40
    /// Apps whose observer couldn't be registered yet (they weren't answering), and attempts.
    private var observeAttempts: [Int32: Int] = [:]
    private var observeRetryPending: Set<Int32> = []
    private var refreshScheduled = false
    /// On-screen windows left out for want of an Accessibility match, and how many times their
    /// app was read again for them.
    private var rechecks: [WindowID: Int] = [:]
    /// Those with a read already scheduled, so a burst of refreshes doesn't use up the tries.
    private var recheckPending: Set<WindowID> = []
    /// Reads again after 0.5, 1 and 2 seconds, then gives up: it's a helper window.
    private static let recheckDelays: [Double] = [0.5, 1, 2]
    private var trusted = false
    /// While the screen is locked, Accessibility lists no windows for any app (checked
    /// 2026-11-08 on macOS 27) though the Window Server still has them on screen, so reads
    /// then would hide every window. Refreshes wait for the unlock.
    private var screenLocked = false
    private var published = Snapshot()

    @MainActor private var started = false
    @MainActor private var notificationTokens: [(NotificationCenter, NSObjectProtocol)] = []

    public init() {}

    // MARK: Lifecycle

    /// Builds the first list and starts watching. Call once, on the main thread.
    @MainActor
    public func start() {
        guard !started else { return }
        started = true
        AX.setGlobalTimeout(0.25)
        let apps = AppRecord.running()
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let locked = Self.isScreenLocked()
        thread.perform { [self] in
            self.apps = apps
            self.trusted = AXIsProcessTrusted()
            self.screenLocked = locked
            dirty = Set(apps.map(\.pid))
            for app in apps { observe(app.pid) }
            refresh(reason: "start")
            if let frontmost {
                frontmostPID = frontmost
                noteFocus(in: frontmost)
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        let appNotifications: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
        ]
        for name in appNotifications {
            notificationTokens.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated { self?.appsChanged(pid: pid, name: name) }
            }))
        }
        notificationTokens.append((center, center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
            self?.thread.perform {
                self?.frontmostPID = pid
                // Another app came forward: a close in the one before isn't the focused window's.
                if self?.lastFocused?.pid != pid { self?.lastFocused = nil }
                self?.noteFocus(in: pid)
            }
        }))
        notificationTokens.append((center, center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.thread.perform {
                guard let self else { return }
                self.dirty.formUnion(self.apps.map(\.pid))
                self.scheduleRefresh(reason: "wake")
            }
        }))
        notificationTokens.append((center, center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.thread.perform {
                guard let self else { return }
                self.dirty.formUnion(self.apps.map(\.pid))
                self.scheduleRefresh(reason: "space changed")
            }
        }))
        // Waking from sleep usually lands on the lock screen, where the wake refresh above
        // waits; the unlock is when windows can be read again.
        let distributed = DistributedNotificationCenter.default()
        notificationTokens.append((distributed, distributed.addObserver(forName: Self.screenLockedNotification, object: nil, queue: .main) { [weak self] _ in
            self?.thread.perform { self?.screenLocked = true }
        }))
        notificationTokens.append((distributed, distributed.addObserver(forName: Self.screenUnlockedNotification, object: nil, queue: .main) { [weak self] _ in
            self?.thread.perform {
                guard let self else { return }
                self.screenLocked = false
                // Windows hidden by a read made while locking have used up their rechecks.
                self.rechecks.removeAll()
                self.dirty.formUnion(self.apps.map(\.pid))
                self.scheduleRefresh(reason: "screen unlocked")
            }
        }))
        // A display plugged in or out moves windows between displays and Spaces without
        // changing which are on screen, so nothing else says to read them again.
        let appCenter = NotificationCenter.default
        notificationTokens.append((appCenter, appCenter.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.thread.perform {
                guard let self else { return }
                self.dirty.formUnion(self.apps.map(\.pid))
                self.scheduleRefresh(reason: "displays changed")
            }
        }))
    }

    /// Stops watching notifications, clears Accessibility observers, and stops the background thread.
    @MainActor
    public func stop() {
        guard started else { return }
        started = false
        for (center, token) in notificationTokens { center.removeObserver(token) }
        notificationTokens.removeAll()
        thread.perform { [self] in
            clearObservers()
            thread.stop()
        }
    }

    /// Asks for a refresh soon, for example when the switcher opens. Cheap when nothing changed:
    /// only apps whose windows changed in the Window Server list are re-read.
    public func refreshSoon(reason: String) {
        thread.perform { [self] in scheduleRefresh(reason: reason) }
    }

    /// Re-reads permissions, for example after Device Control and Data Access is granted or revoked.
    public func permissionsChanged() {
        thread.perform { [self] in
            let now = AXIsProcessTrusted()
            guard now != trusted else { return }
            trusted = now
            if now {
                dirty.formUnion(apps.map(\.pid))
                for app in apps { observe(app.pid) }
            } else {
                clearObservers()
                axWindows.removeAll()
                axReadPIDs.removeAll()
                elements.removeAll()
            }
            scheduleRefresh(reason: "permissions changed")
        }
    }

    /// Runs `body` on the Accessibility thread with the window's element, if it has one.
    func withElement(_ id: WindowID, _ body: @escaping @Sendable (AXUIElement?) -> Void) {
        thread.perform { [self] in body(elements[id]) }
    }

    /// Runs `body` on the Accessibility thread with the windows' elements, in order.
    func withElements(_ ids: [WindowID], _ body: @escaping @Sendable ([AXUIElement?]) -> Void) {
        thread.perform { [self] in body(ids.map { elements[$0] }) }
    }

    /// Runs `body` on the Accessibility thread, after any Accessibility work already queued.
    /// `@Sendable` so a closure written on the main actor isn't inferred as main-actor
    /// isolated, which traps when it runs here.
    public func onAccessibilityThread(_ body: @escaping @Sendable () -> Void) {
        thread.perform(body)
    }

    /// Runs `body` on the Accessibility thread and waits for it, up to 10 s. False when it
    /// hadn't run by then.
    @discardableResult
    public func onAccessibilityThreadAndWait(_ body: @escaping @Sendable () -> Void) -> Bool {
        thread.sync(body)
    }

    /// Marks a window as used now (Segue just focused it).
    public func touch(_ id: WindowID) {
        thread.perform { [self] in
            guard choice.accepts(id, at: CACurrentMediaTime()) else { return }
            recency.touch(id)
            focusedID = id
            publish()
        }
    }

    /// Marks a window as used before Segue focuses it. Focusing takes macOS some 5–40 ms, longer
    /// when the Mac is busy, and a ⌘ Tab pressed meanwhile has to count from this window.
    @MainActor
    public func willFocus(_ id: WindowID) {
        guard let index = snapshot.windows.firstIndex(where: { $0.id == id }) else { return }
        var next = snapshot
        next.windows.insert(next.windows.remove(at: index), at: 0)
        next.focusedID = id
        show(next)
        thread.perform { [self] in
            choice = FocusChoice(id, at: CACurrentMediaTime())
            recency.touch(id)
            focusedID = id
            publish()
            // What really has the focus by then, should the switch have failed or you moved on.
            thread.perform(after: FocusChoice.lifetime + 0.02) { [self] in
                if let frontmostPID, !choice.isFresh(at: CACurrentMediaTime()) { noteFocus(in: frontmostPID) }
            }
        }
    }

    @MainActor
    private func show(_ next: Snapshot) {
        let changed = next.windows != snapshot.windows || next.focusedID != snapshot.focusedID
        snapshot = next
        if changed { onChange?(next) }
    }

    /// Unhides an app so one of its windows can be placed or focused. Go through this rather
    /// than `NSRunningApplication.unhide()`, so the app coming back isn't taken for you opening
    /// the drawer its window is in.
    @MainActor
    public func unhideApp(_ pid: pid_t) {
        onWillUnhideApp?(pid)
        _ = NSRunningApplication(processIdentifier: pid)?.unhide()
    }

    // MARK: Building once (for --dump-windows)

    /// Builds the list once, synchronously, without observers.
    @MainActor
    public static func buildOnce() -> (windows: [WindowInfo], ms: Double, accessibility: Bool) {
        let apps = AppRecord.running()
        let trusted = AXIsProcessTrusted()
        AX.setGlobalTimeout(0.25)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let (windows, ms) = measure { () -> [WindowInfo] in
            let server = WindowServer.list()
            let candidatePIDs = candidateServerPIDs(server, ownPID: ownPID)
            var records: [AXWindowRecord] = []
            var read: Set<Int32> = []
            var matchedAXIDs: Set<WindowID> = []
            if trusted {
                var toRead: [Int32] = []
                toRead.reserveCapacity(apps.count)
                for app in apps {
                    if candidatePIDs.contains(app.pid) {
                        toRead.append(app.pid)
                    } else {
                        read.insert(app.pid)
                    }
                }
                let batch = readWindowsBatch(pids: toRead)
                for app in apps where candidatePIDs.contains(app.pid) {
                    if let windows = batch[app.pid] ?? nil {
                        read.insert(app.pid)
                        records.reserveCapacity(records.count + windows.count)
                        for w in windows {
                            records.append(w.record)
                            if let id = w.record.windowID { matchedAXIDs.insert(id) }
                        }
                    }
                }
            }
            let out = orderedOut(server, apps: apps, matchedAXIDs: matchedAXIDs, ownPID: ownPID)
            return WindowMerger.merge(server: server, ax: records, apps: apps, axReadPIDs: read,
                                      orderedOut: out, ownPID: ownPID).windows
        }
        return (windows, ms, trusted)
    }

    /// PIDs that have at least one user-sized layer-0 window in `server` (the only apps
    /// `WindowMerger.merge` can match against).
    static func candidateServerPIDs(_ server: [ServerWindow], ownPID: Int32) -> Set<Int32> {
        let side = WindowMerger.minimumSide
        var pids: Set<Int32> = []
        for s in server where s.pid != ownPID && s.layer == 0 && s.alpha > 0
            && s.bounds.width >= side && s.bounds.height >= side {
            pids.insert(s.pid)
        }
        return pids
    }

    /// Off-screen user-sized windows that aren't ordered in (see WindowMerger.merge). Scoped to
    /// non-hidden regular apps without an Accessibility ID match (plus an optional `alwaysCheck`
    /// window), avoiding `SLSWindowIsOrderedIn` calls on system and already-matched windows.
    static func orderedOut(_ server: [ServerWindow], apps: [AppRecord], matchedAXIDs: Set<WindowID>,
                           ownPID: Int32, alwaysCheck: WindowID? = nil) -> Set<WindowID> {
        let side = WindowMerger.minimumSide
        var nonHiddenPIDs: Set<Int32> = []
        nonHiddenPIDs.reserveCapacity(apps.count)
        for app in apps where !app.isHidden && app.pid != ownPID { nonHiddenPIDs.insert(app.pid) }
        var ids: [WindowID] = []
        for s in server where !s.isOnScreen {
            if s.id == alwaysCheck {
                ids.append(s.id)
                continue
            }
            guard s.layer == 0, s.alpha > 0, s.bounds.width >= side, s.bounds.height >= side,
                  nonHiddenPIDs.contains(s.pid), !matchedAXIDs.contains(s.id)
            else { continue }
            ids.append(s.id)
        }
        guard !ids.isEmpty else { return [] }
        return PrivateAPI.orderedOut(ids)
    }

    // MARK: Apps

    @MainActor
    private func appsChanged(pid: Int32?, name: Notification.Name) {
        let apps = AppRecord.running()
        thread.perform { [self] in
            self.apps = apps
            if let pid {
                if name == NSWorkspace.didTerminateApplicationNotification {
                    forget(pid)
                } else {
                    observe(pid)
                    dirty.insert(pid)
                }
            }
            scheduleRefresh(reason: name.rawValue)
        }
    }

    private func forget(_ pid: Int32) {
        if let observer = observers.removeValue(forKey: pid) {
            CFRunLoopRemoveSource(thread.runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observedWindows[pid] = nil
        observeAttempts[pid] = nil
        observeRetryPending.remove(pid)
        axWindows[pid] = nil
        axReadPIDs.remove(pid)
        skippedPIDs.remove(pid)
        dirty.remove(pid)
    }

    private func clearObservers() {
        for observer in observers.values {
            CFRunLoopRemoveSource(thread.runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observers.removeAll()
        observedWindows.removeAll()
        observeAttempts.removeAll()
        observeRetryPending.removeAll()
    }

    // MARK: Observers

    private static let appNotifications = [
        kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
        kAXApplicationHiddenNotification, kAXApplicationShownNotification,
    ]
    private static let windowNotifications = [
        kAXUIElementDestroyedNotification, kAXTitleChangedNotification,
        kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
    ]

    private func observe(_ pid: Int32) {
        guard trusted, observers[pid] == nil, pid != ownPID else { return }
        var observer: AXObserver?
        guard AXObserverCreate(pid, { _, element, notification, refcon in
            guard let refcon else { return }
            let inventory = Unmanaged<WindowInventory>.fromOpaque(refcon).takeUnretainedValue()
            inventory.received(notification as String, element: element)
        }, &observer) == .success, let observer else { return }
        let app = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var registered = 0
        for name in Self.appNotifications {
            let result = AXObserverAddNotification(observer, app, name as CFString, refcon)
            if result == .success || result == .notificationAlreadyRegistered { registered += 1 }
        }
        guard registered > 0 else {
            // Apps that just launched often don't answer yet. Try again later, a few times.
            guard observeRetryPending.insert(pid).inserted else { return }
            let attempts = observeAttempts[pid, default: 0] + 1
            observeAttempts[pid] = attempts
            if attempts <= 6 {
                thread.perform(after: Double(attempts)) { [self] in
                    observeRetryPending.remove(pid)
                    guard apps.contains(where: { $0.pid == pid }) else { return }
                    observe(pid)
                    dirty.insert(pid)
                    scheduleRefresh(reason: "observer retry")
                }
            } else {
                observeRetryPending.remove(pid)
                Log.inventory.error("couldn't observe pid \(pid) after \(attempts) attempts")
            }
            return
        }
        observeAttempts[pid] = nil
        observeRetryPending.remove(pid)
        CFRunLoopAddSource(thread.runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private func observeWindow(_ element: AXUIElement, id: WindowID, pid: Int32) {
        guard let observer = observers[pid], observedWindows[pid, default: []].insert(id).inserted else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var registered = false
        for name in Self.windowNotifications {
            let result = AXObserverAddNotification(observer, element, name as CFString, refcon)
            registered = registered || result == .success || result == .notificationAlreadyRegistered
        }
        // Not registered: forget it, so the next refresh of this app tries again.
        if !registered { observedWindows[pid]?.remove(id) }
    }

    private func received(_ notification: String, element: AXUIElement) {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        if notification == kAXFocusedWindowChangedNotification || notification == kAXMainWindowChangedNotification, pid == frontmostPID {
            noteFocus(in: pid)
        }
        if pid != 0 { dirty.insert(pid) }
        scheduleRefresh(reason: notification)
    }

    // MARK: Focus

    private func noteFocus(in pid: Int32) {
        guard trusted, pid == frontmostPID else { return }
        let app = AXUIElementCreateApplication(pid)
        guard let window: AXUIElement = AX.attribute(app, kAXFocusedWindowAttribute),
              let id = PrivateAPI.windowID(of: window) ?? elements.first(where: { CFEqual($0.value, window) })?.key
        else {
            // The frontmost app has no focused window (the desktop, an app with all windows
            // closed): no window is current, so ⌥ Tab goes to the most recent one.
            if focusedID != nil, choice.accepts(nil, at: CACurrentMediaTime()) {
                focusedID = nil
                publish()
            }
            return
        }
        guard choice.accepts(id, at: CACurrentMediaTime()) else { return }
        if lastFocused?.id != id {
            let watched = watchedWindow(in: app, focused: window, id: id)
            // Nothing ordinary focused (Finder's phantom panel once its window is closing): keep
            // watching the window from before, so its close is still noticed.
            if let watched, watched.id != lastFocused?.id {
                closingChecks = 0
                lastFocused = FocusAfterClose.Closed(id: watched.id, pid: pid, wasFullScreen: AX.isFullScreen(watched.element))
                lastFocusedSeen = elements[watched.id] != nil
                Log.focus.debug("focused \(id) of pid \(pid): watching \(watched.id) for a close")
            }
        }
        if focusedID != id || recency.order.first != id {
            recency.touch(id)
            focusedID = id
            publish()
        }
    }

    /// The window watched for a close: the focused one when it's ordinary, else the
    /// app's main window (Finder can report a Quick Look panel as focused, checked 2026-12-06).
    private func watchedWindow(in app: AXUIElement, focused: AXUIElement, id: WindowID) -> (element: AXUIElement, id: WindowID)? {
        if isOrdinary(focused, id: id) { return (focused, id) }
        guard let main: AXUIElement = AX.attribute(app, kAXMainWindowAttribute),
              let mainID = PrivateAPI.windowID(of: main) ?? elements.first(where: { CFEqual($0.value, main) })?.key,
              mainID != id, isOrdinary(main, id: mainID) else { return nil }
        return (main, mainID)
    }

    /// A window the switcher lists, or (one just opened isn't listed yet) a standard window or dialog.
    private func isOrdinary(_ window: AXUIElement, id: WindowID) -> Bool {
        if current.contains(where: { $0.id == id }) { return true }
        let subrole: String? = AX.attribute(window, kAXSubroleAttribute)
        return subrole.map(WindowMerger.userSubroles.contains) == true
    }

    /// Notices the last focused window closing: gone from the Window Server, or kept
    /// ordered out by its app, which is how many apps close a window. A minimized window or
    /// one on another Space is still there. Call after `current` is updated.
    private func checkFocusedWindowClosed(server: [ServerWindow], orderedOut: Set<WindowID>, refreshedPIDs: Set<Int32>, reason: String) {
        guard let last = lastFocused else { return }
        var leaving = false
        if let window = server.first(where: { $0.id == last.id }), window.isOnScreen || !orderedOut.contains(last.id) {
            if let element = elements[last.id] {
                // Still open: keep whether it's in full screen up to date when its app or Space changed.
                if refreshedPIDs.contains(last.pid) || reason == "space changed" || reason == "displays changed" || reason == "start" {
                    lastFocused?.wasFullScreen = AX.isFullScreen(element)
                }
                lastFocusedSeen = true
                closingChecks = 0
                return
            }
            // On another Space (or minimized without an element): still open.
            guard window.isOnScreen else { return }
            if !lastFocusedSeen {
                // Never matched in Accessibility: wait for it to leave the screen, looking
                // again soon, since nothing else may refresh once it's gone.
                guard closingChecks < Self.closingCheckLimit else { return }
                closingChecks += 1
                thread.perform(after: Self.closingCheckInterval) { [self] in scheduleRefresh(reason: "closing") }
                return
            }
            // Gone from Accessibility but still drawn: a close animating out (Finder fades
            // for about 250 ms, checked 2026-12-06). Counted now; the check after settling
            // reads the app's windows again, so a window that's still there is left alone.
            leaving = true
        }
        lastFocused = nil
        closingChecks = 0
        guard last.pid == frontmostPID else { return }
        Log.focus.info("focused window \(last.id) of pid \(last.pid) closed\(leaving ? " (leaving the screen)" : "", privacy: .public)")
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { onFocusedWindowClosed?(last) }
        }
    }

    /// Runs `body` on the Accessibility thread with the user windows on screen, front to back.
    func withWindowsFrontToBack(_ body: @escaping @Sendable ([WindowInfo]) -> Void) {
        thread.perform { [self] in
            let byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            body(WindowServer.list(onScreenOnly: true).compactMap { byID[$0.id] })
        }
    }

    // MARK: Refreshing

    private func scheduleRefresh(reason: String) {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        // Coalesce bursts (an app opening several windows, a Space switch).
        thread.perform(after: 0.03) { [self] in
            refreshScheduled = false
            refresh(reason: reason)
        }
    }

    private func refresh(reason: String) {
        guard !screenLocked else {
            // Keep `dirty`: the unlock reads every app anyway.
            Log.inventory.debug("refresh (\(reason, privacy: .public)) skipped: screen locked")
            return
        }
        let start = ContinuousClock.now
        let server = WindowServer.list()

        // Re-read apps whose windows changed in (or disappeared from) the Window Server list, plus any marked dirty.
        let side = WindowMerger.minimumSide
        var signature: [Int32: [WindowID: Bool]] = [:]
        var candidatePIDs: Set<Int32> = []
        for s in server where s.layer == 0 {
            signature[s.pid, default: [:]][s.id] = s.isOnScreen
            if s.pid != ownPID && s.alpha > 0 && s.bounds.width >= side && s.bounds.height >= side {
                candidatePIDs.insert(s.pid)
            }
        }
        for (pid, windows) in signature where serverSignature[pid] != windows { dirty.insert(pid) }
        for pid in serverSignature.keys where signature[pid] == nil { dirty.insert(pid) }
        dirty.formUnion(skippedPIDs.intersection(candidatePIDs))
        serverSignature = signature

        let pids = Set(apps.map(\.pid))
        let refreshedPIDs = dirty
        if trusted {
            var toRead: [Int32] = []
            for pid in dirty where pids.contains(pid) {
                if candidatePIDs.contains(pid) {
                    toRead.append(pid)
                    skippedPIDs.remove(pid)
                } else {
                    axWindows[pid] = []
                    axReadPIDs.insert(pid)
                    skippedPIDs.insert(pid)
                }
            }
            if !toRead.isEmpty {
                let batch = Self.readWindowsBatch(pids: toRead)
                for pid in toRead {
                    if let windows = batch[pid] ?? nil {
                        axWindows[pid] = windows
                        axReadPIDs.insert(pid)
                        for w in windows {
                            if let id = w.record.windowID {
                                observeWindow(w.element, id: id, pid: pid)
                                if let title = w.record.title, !title.isEmpty { titles[id] = title }
                            }
                        }
                    } else {
                        axReadPIDs.remove(pid)
                    }
                }
            }
        }
        dirty.removeAll()

        var entries: [(record: AXWindowRecord, element: AXUIElement)] = []
        var records: [AXWindowRecord] = []
        var matchedAXIDs: Set<WindowID> = []
        for app in apps {
            guard let list = axWindows[app.pid], !list.isEmpty else { continue }
            entries.append(contentsOf: list)
            records.reserveCapacity(records.count + list.count)
            for item in list {
                records.append(item.record)
                if let id = item.record.windowID { matchedAXIDs.insert(id) }
            }
        }
        let orderedOut = Self.orderedOut(server, apps: apps, matchedAXIDs: matchedAXIDs, ownPID: ownPID, alwaysCheck: lastFocused?.id)
        let result = WindowMerger.merge(server: server, ax: records, apps: apps, axReadPIDs: axReadPIDs,
                                        rememberedTitles: titles, orderedOut: orderedOut,
                                        ownPID: ownPID)
        elements = result.axIndex.mapValues { entries[$0].element }
        scheduleRechecks(result.unmatched, server: server, shown: result.windows)
        let ids = Set(result.windows.map(\.id))
        titles = titles.filter { ids.contains($0.key) }
        for pid in Array(observedWindows.keys) {
            observedWindows[pid]?.formIntersection(ids)
            if observedWindows[pid]?.isEmpty == true { observedWindows[pid] = nil }
        }
        recency.sync(result.windows.map(\.id))
        current = result.windows
        checkFocusedWindowClosed(server: server, orderedOut: orderedOut, refreshedPIDs: refreshedPIDs, reason: reason)
        lastRefreshMs = (ContinuousClock.now - start).milliseconds
        refreshCount += 1
        Log.inventory.debug("refresh (\(reason, privacy: .public)): \(result.windows.count) windows in \(fmt(self.lastRefreshMs, 2), privacy: .public) ms")
        publish()
    }

    /// Reads an app again for its on-screen windows that Accessibility didn't list, a few
    /// times: an app read while it was opening a window can leave a real one out, and nothing
    /// else would read it again until its windows change.
    private func scheduleRechecks(_ unmatched: [WindowID], server: [ServerWindow], shown: [WindowInfo]) {
        guard !unmatched.isEmpty || !rechecks.isEmpty else { return }
        let unmatchedSet = Set(unmatched)
        let pids = Dictionary(server.map { ($0.id, $0.pid) }, uniquingKeysWith: { a, _ in a })
        for id in shown.map(\.id) where rechecks[id] != nil {
            Log.inventory.notice("window \(id) of pid \(pids[id] ?? 0) found after \(self.rechecks[id] ?? 0) recheck(s)")
        }
        rechecks = rechecks.filter { unmatchedSet.contains($0.key) }
        for id in unmatched where !recheckPending.contains(id) {
            let attempt = rechecks[id, default: 0]
            guard attempt < Self.recheckDelays.count, let pid = pids[id] else { continue }
            rechecks[id] = attempt + 1
            recheckPending.insert(id)
            thread.perform(after: Self.recheckDelays[attempt]) { [self] in
                recheckPending.remove(id)
                guard apps.contains(where: { $0.pid == pid }) else { return }
                dirty.insert(pid)
                scheduleRefresh(reason: "recheck")
            }
        }
    }

    private var current: [WindowInfo] = []
    private var lastRefreshMs: Double = 0
    private var refreshCount = 0

    private func publish() {
        var next = Snapshot()
        next.windows = recency.sorted(current)
        next.focusedID = focusedID
        next.refreshMs = lastRefreshMs
        next.refreshCount = refreshCount
        guard next.windows != published.windows || next.focusedID != published.focusedID else { return }
        published = next
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { show(next) }
        }
    }

    // MARK: Screen lock

    private static let screenLockedNotification = Notification.Name("com.apple.screenIsLocked")
    private static let screenUnlockedNotification = Notification.Name("com.apple.screenIsUnlocked")

    /// Whether the login window's lock screen is up, for starting while locked.
    static func isScreenLocked() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    // MARK: Reading Accessibility

    nonisolated(unsafe) private static let attributes = [kAXTitleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXMinimizedAttribute,
                                     kAXRoleAttribute, kAXSubroleAttribute] as [CFString]

    /// Reads Accessibility windows for multiple PIDs concurrently (each PID is an independent IPC target).
    static func readWindowsBatch(pids: [Int32]) -> [Int32: [(record: AXWindowRecord, element: AXUIElement)]?] {
        if pids.isEmpty { return [:] }
        if pids.count == 1 { return [pids[0]: readWindows(pid: pids[0])] }
        typealias AppWindows = [(record: AXWindowRecord, element: AXUIElement)]?
        let count = pids.count
        let storage = UnsafeMutablePointer<AppWindows>.allocate(capacity: count)
        storage.initialize(repeating: nil, count: count)
        defer {
            storage.deinitialize(count: count)
            storage.deallocate()
        }
        nonisolated(unsafe) let ptr = storage
        DispatchQueue.concurrentPerform(iterations: count) { i in
            ptr[i] = readWindows(pid: pids[i])
        }
        var results: [Int32: AppWindows] = [:]
        results.reserveCapacity(count)
        for i in 0..<count { results[pids[i]] = storage[i] }
        return results
    }

    /// The app's Accessibility windows (current Space only), or nil if they couldn't be read.
    static func readWindows(pid: Int32) -> [(record: AXWindowRecord, element: AXUIElement)]? {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        if error == .noValue { return [] }
        guard error == .success, let windows = value as? [AXUIElement] else { return nil }
        return windows.map { element in
            var values: CFArray?
            AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, AXCopyMultipleAttributeOptions(), &values)
            let list = values as? [Any] ?? []
            func item(_ i: Int) -> Any? { i < list.count ? list[i] : nil }
            var frame: CGRect?
            if let p = item(1), let s = item(2), CFGetTypeID(p as CFTypeRef) == AXValueGetTypeID(),
               CFGetTypeID(s as CFTypeRef) == AXValueGetTypeID() {
                var origin = CGPoint.zero
                var size = CGSize.zero
                if AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) {
                    frame = CGRect(origin: origin, size: size)
                }
            }
            let record = AXWindowRecord(
                windowID: PrivateAPI.windowID(of: element), pid: pid, title: item(0) as? String, frame: frame,
                isMinimized: (item(3) as? Bool) ?? false, role: item(4) as? String, subrole: item(5) as? String)
            return (record, element)
        }
    }
}
