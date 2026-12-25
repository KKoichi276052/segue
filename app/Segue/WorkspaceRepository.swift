import AppKit
import QuartzCore
import SegueCore
import SegueSystem
import SegueUI

/// Owns workspace persistence (`WorkspaceStore`), capture/restore (`WorkspaceService`),
/// and per-hold slot-to-window matching cache.
@MainActor
final class WorkspaceRepository {
    /// Everything Segue saves is beside it; `--data` puts it all in another folder.
    static let workspacesURL: URL = {
        let folder = CommandLineTools.dataFolder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Segue", isDirectory: true)
        return folder.appendingPathComponent("workspaces.json")
    }()

    private(set) var store = WorkspaceStore(url: WorkspaceRepository.workspacesURL)
    let service: WorkspaceService
    /// Each workspace's slots matched to open windows (slot index → window), cached for one ⌥ Tab hold.
    private(set) var slotWindowCache: [Int: [Int: WindowID]] = [:]
    /// The pill saying a composed workspace was saved, kept until a restore finishes with nothing to add.
    private var savedPill: (text: String, until: CFTimeInterval)?
    /// The workspace asked for while another was being brought back.
    private var declined: Int?
    /// The pill shows how bringing a workspace back is going.
    private var showsProgress = false
    private let hud: StatusHUD

    var onChanged: (() -> Void)?

    init(inventory: WindowInventory, focuser: WindowFocuser, hud: StatusHUD) {
        self.hud = hud
        service = WorkspaceService(inventory: inventory, focuser: focuser)
        service.onProgress = { [weak self, hud] text in
            // The pill saying another workspace has to wait stays until this one is back.
            guard let self, declined == nil else { return }
            showsProgress = true
            hud.show(text, busy: true)
        }
        service.onRecognized = { [weak self] window, slot, n in
            self?.store.keep(window, for: slot, inWorkspace: n)
            self?.slotWindowCache[n] = nil
        }
    }

    var recentFirst: [Int] { store.recentFirst }
    var numbers: Set<Int> { store.numbers }
    var nextFreeNumber: Int? { store.nextFreeNumber }
    subscript(number: Int) -> Workspace? { store.workspaces[number] }

    /// Each workspace number 1–9 with its apps and display names, empty when free, for Settings.
    var workspaceApps: [(number: Int, apps: [String], displays: [String])] {
        (1...9).map { n in
            let saved = store.workspaces[n]
            return (n, saved.map { SwitcherCoordinator.uniqueNames($0.slots.map(\.appName)) } ?? [],
                    saved.map { SwitcherCoordinator.uniqueNames($0.layouts.map(\.display.name)) } ?? [])
        }
    }

    func resetSlotCache() {
        slotWindowCache.removeAll()
    }

    func slotMatchesContain(_ id: WindowID, inWorkspace number: Int? = nil) -> Bool {
        if let number { return slotWindowCache[number]?.values.contains(id) == true }
        return slotWindowCache.values.contains { $0.values.contains(id) }
    }

    /// Narrowed layout for `screen`, and whether this display has its own saved layout.
    func onDisplay(_ workspace: Workspace, screen: NSScreen) -> (workspace: Workspace, exact: Bool) {
        workspace.narrowed(to: WorkspaceService.displayKey(screen))
    }

    /// Workspace N's slots narrowed to `screen` and matched to open windows, cached for the
    /// hold. A slot that several windows could fill has none: bringing it back asks.
    func slotWindows(for workspace: Workspace, on screen: NSScreen, windows: [WindowInfo]) -> [Int: WindowID] {
        if let cached = slotWindowCache[workspace.number] { return cached }
        let narrowed = onDisplay(workspace, screen: screen).workspace
        let own = ProcessInfo.processInfo.processIdentifier
        let matches = SlotMatcher.resolve(narrowed.slots, windows: windows.filter { $0.pid != own }).matched
        slotWindowCache[workspace.number] = matches
        return matches
    }

    /// Forgets the windows workspaces were saved from that aren't open any more.
    func forgetClosedWindows(_ windows: [WindowInfo]) {
        if store.forgetClosedWindows(windows, existing: { WindowServer.list() }) { resetSlotCache() }
    }

    /// Restores workspace `n` on `screen`, updating MRU order only if the restore started.
    /// `onComplete` runs once every one of its windows is back in place, and not otherwise.
    func restore(_ n: Int, on screen: NSScreen, onComplete: @escaping () -> Void) {
        guard let workspace = store.workspaces[n] else { return }
        // How the last one went is out of date now, and would stay up behind a question.
        hud.hide()
        guard start(workspace, on: screen, onComplete: onComplete) else { return }
        store.markUsed(n, at: Date())
        saveQuietly()
        onChanged?()
    }

    /// Starts bringing `workspace` back, with a pill for how it went. While another is still
    /// being brought back, a pill says so instead. Returns whether it started.
    @discardableResult
    private func start(_ workspace: Workspace, on screen: NSScreen, onComplete: @escaping () -> Void = {}) -> Bool {
        let started = service.restore(workspace, on: screen) { [weak self] outcome in
            self?.showOutcome(outcome)
            if outcome.isComplete { onComplete() }
        }
        if !started, let current = service.restoring {
            if workspace.number != current { declined = workspace.number }
            showsProgress = true
            hud.show(RestoreOutcome.busyText(current, declined: declined), busy: true)
        }
        return started
    }

    /// Undoes the last switch, stopping it if it's still under way. `focus` gets the window that
    /// had the keyboard before it.
    func undoSwitch(focus: @escaping (WindowID) -> Void) {
        showsProgress = false
        declined = nil
        hud.hide()
        service.undo { [hud] focused, note in
            if let note { hud.show(note, busy: false, hideAfter: 6, tone: .failure) }
            if let focused { focus(focused) }
        }
    }

    /// Takes the progress pill away while a question waits for its answer.
    func hideProgress() {
        if showsProgress { hud.hide() }
        showsProgress = false
    }

    private func showOutcome(_ outcome: RestoreOutcome) {
        showsProgress = false
        let waiting = declined
        declined = nil
        let now = CACurrentMediaTime()
        if let text = outcome.text(order: recentFirst) {
            hud.show(text, busy: false, hideAfter: outcome.isComplete ? 4 : 6, tone: outcome.isFailure ? .failure : .info)
        } else if let text = waiting.flatMap({ RestoreOutcome.declinedText($0, order: recentFirst) }) {
            hud.show(text, busy: false, hideAfter: 6)
        } else if let pill = savedPill, now < pill.until {
            // A composed workspace's "Saved as" pill, shown first, keeps its time when bringing
            // it back has nothing to say.
            hud.show(pill.text, busy: false, hideAfter: pill.until - now, tone: .success)
        } else {
            hud.hide()
        }
    }

    /// Captures and saves the windows visible on `screen` as workspace `n`.
    func saveCaptured(_ n: Int, on screen: NSScreen, replacing: Bool, hud: StatusHUD) -> Bool {
        let captured = service.capture(number: n, on: screen)
        guard !captured.slots.isEmpty else {
            hud.show(L("No windows on this screen to save"), busy: false, hideAfter: 3, tone: .failure)
            return false
        }
        var workspace = captured
        if replacing, var existing = store.workspaces[n] {
            existing.save(captured.slots, on: captured.layouts[0].display, at: captured.layouts[0].savedAt)
            workspace = existing
        }
        let perDisplay = workspace.layouts.count > 1
        let previous = store.workspaces[n]
        store.set(workspace)
        slotWindowCache[n] = nil
        let apps = SwitcherCoordinator.uniqueNames(workspace.slots.map(\.appName)).joined(separator: localizedNameSeparator)
        do {
            try store.save()
            let text = !replacing ? L("Saved as \(n) · \(apps)")
                : perDisplay ? L("Workspace \(n) saved for this display · \(apps)") : L("Workspace \(n) replaced · \(apps)")
            hud.show(text, busy: false, hideAfter: 3, tone: .success)
            Log.app.notice("saved workspace \(n)\(replacing ? " (replaced)" : "", privacy: .public): \(workspace.slots.map(\.appName).joined(separator: ", "), privacy: .public)")
            onChanged?()
            return true
        } catch {
            if let previous { store.set(previous) } else { store.remove(n) }
            hud.show(L("Couldn't save workspace \(n)"), busy: false, hideAfter: 4, tone: .failure)
            Log.app.error("saving workspaces failed: \(error.localizedDescription, privacy: .public)")
            onChanged?()
            return false
        }
    }

    /// Saves a newly constructed workspace (from the composer or snap assist) once, returning
    /// the saved workspace and formatted app list on success.
    func saveNew(_ workspace: Workspace, hud: StatusHUD) -> String? {
        let n = workspace.number
        store.set(workspace)
        do {
            try store.save()
        } catch {
            store.remove(n)
            hud.show(L("Couldn't save workspace \(n)"), busy: false, hideAfter: 4, tone: .failure)
            Log.app.error("saving workspaces failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        slotWindowCache[n] = nil
        onChanged?()
        return SwitcherCoordinator.uniqueNames(workspace.slots.map(\.appName)).joined(separator: localizedNameSeparator)
    }

    /// Records the "Saved as N · Apps" pill while immediately restoring a composed workspace
    /// (already marked most recent at save time, so no second disk write is needed).
    func restoreJustSaved(_ workspace: Workspace, on screen: NSScreen, pillText: String, hud: StatusHUD) {
        savedPill = (pillText, CACurrentMediaTime() + 3)
        hud.show(pillText, busy: false, hideAfter: 3, tone: .success)
        start(workspace, on: screen)
    }

    /// Deletes workspace `n`, restoring it in memory if saving fails.
    func delete(_ n: Int, hud: StatusHUD) {
        guard let removed = store.remove(n) else { return }
        let apps = SwitcherCoordinator.uniqueNames(removed.slots.map(\.appName)).joined(separator: localizedNameSeparator)
        do {
            try store.save()
            hud.show(L("Workspace \(n) deleted") + (apps.isEmpty ? "" : " · \(apps)"), busy: false, hideAfter: 3, tone: .success)
            Log.app.notice("deleted workspace \(n, privacy: .public): \(apps, privacy: .public)")
        } catch {
            store.set(removed)
            hud.show(L("Couldn't delete workspace \(n)"), busy: false, hideAfter: 4, tone: .failure)
            Log.app.error("deleting workspace \(n, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        slotWindowCache[n] = nil
        onChanged?()
    }

    /// Gives workspace `from` the number `to` (swapping if `to` exists), from Settings › Workspaces.
    func renumber(_ from: Int, to: Int, hud: StatusHUD) {
        let swapped = store.workspaces[to] != nil
        guard store.renumber(from, to: to) else { return }
        do {
            try store.save()
            hud.show(swapped ? L("Workspaces \(from) and \(to) swapped") : L("Workspace \(from) is now \(to)"), busy: false, hideAfter: 2, tone: .success)
            Log.app.notice("renumbered workspace \(from, privacy: .public) to \(to, privacy: .public)\(swapped ? " (swapped)" : "", privacy: .public)")
        } catch {
            store.renumber(to, to: from)
            hud.show(L("Couldn't renumber workspace \(from)"), busy: false, hideAfter: 4, tone: .failure)
            Log.app.error("renumbering workspace \(from, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        slotWindowCache = [:]
        onChanged?()
    }

    private func saveQuietly() {
        do {
            try store.save()
        } catch {
            Log.app.error("saving workspaces failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Asks which window goes into a workspace's space when several could: outlines the space with
/// the selected window's image in it, and lists the windows. The rest of the workspace is
/// already back.
@MainActor
final class WindowChooserCoordinator {
    private var state: WindowChooserState?
    private var run: RestoreRun?
    private var screen: NSScreen?
    private var shownAt: CFTimeInterval = 0
    private var retry: DispatchWorkItem?
    private let overlay = AssistOverlayController()

    private let inventory: WindowInventory
    private let cache: IconAndPreviewCache
    private let workspaces: WorkspaceRepository

    var isOtherOverlayActive: () -> Bool = { false }
    var onWillShow: (() -> Void)?
    /// Leaving the questions can still bring windows to the front.
    var onFocusWillChange: (() -> Void)?

    init(inventory: WindowInventory, cache: IconAndPreviewCache, workspaces: WorkspaceRepository) {
        self.inventory = inventory
        self.cache = cache
        self.workspaces = workspaces
        overlay.onSearchTextChange = { [weak self] text in
            self?.state?.queryChanged(text)
            self?.redraw()
        }
        overlay.onSearchCommand = { [weak self] input in
            guard let self else { return }
            if let answer = state?.handle(input) { return finish(answer) }
            if state?.query.isEmpty == true { overlay.clearSearchText() }
            redraw()
        }
        overlay.onChooseRow = { [weak self] index in
            guard let self, let items = state?.items, items.indices.contains(index) else { return }
            finish(.choose(items[index]))
        }
        overlay.onClickOutside = { [weak self] in self?.dismiss() }
    }

    var isActive: Bool { state != nil }

    /// Leaves the rest of the workspace's questions unanswered.
    func dismiss() {
        guard isActive else { return }
        hide()
        onFocusWillChange?()
        workspaces.service.skipAll()
    }

    /// Whether an app coming forward is one of the windows just brought back: the chooser stays
    /// and takes the keyboard again.
    func handlesActivation(of bundleID: String?) -> Bool {
        guard isActive, let bundleID, CACurrentMediaTime() - shownAt < 1,
              run?.workspace.slots.contains(where: { $0.bundleID == bundleID }) == true else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            if self?.isActive == true { self?.overlay.refocus() }
        }
        return true
    }

    func previewArrived(for id: WindowID) {
        if state?.selectedID == id { redraw() }
    }

    /// Shows the question, or an open one's windows now; nil when there's none any more.
    func ask(_ run: RestoreRun?, on screen: NSScreen) {
        retry?.cancel()
        guard let run, let question = run.question else { return hide() }
        let byID = Dictionary(inventory.snapshot.windows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let candidates = question.candidates.compactMap { byID[$0] }
        if isActive {
            self.run = run
            state?.refresh(candidates)
            return redraw()
        }
        guard !isOtherOverlayActive() else {
            // Not over the switcher or launcher opened meanwhile: once it's closed.
            let work = DispatchWorkItem { [weak self] in self?.workspaces.service.refreshQuestion() }
            retry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            return
        }
        self.run = run
        self.screen = screen
        state = WindowChooserState(candidates)
        shownAt = CACurrentMediaTime()
        workspaces.hideProgress()
        cache.resetHoldSharpCache()
        cache.refreshCardPreviews(visible: question.candidates, selected: question.candidates.first, windows: candidates)
        onWillShow?()
        if let model = model() { overlay.show(model, on: screen, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
        requestSharpImage()
    }

    private func finish(_ answer: WindowChooserState.Answer) {
        hide()
        switch answer {
        case .choose(let id): workspaces.service.choose(id)
        case .skip: workspaces.service.skip()
        }
    }

    private func hide() {
        state = nil
        run = nil
        overlay.hide()
    }

    private func redraw() {
        guard let model = model() else { return }
        overlay.update(model)
        requestSharpImage()
    }

    private func requestSharpImage() {
        guard let run, let slot = run.question?.slot, let id = state?.selectedID, let screen else { return }
        cache.requestSharpPreviews(workspace: run.workspace, slotMatches: [slot: id],
                                   drawnWidth: screen.visibleFrame.width * screen.backingScaleFactor, windows: inventory.snapshot.windows)
    }

    private func model() -> AssistOverlayModel? {
        guard let state, let run else { return nil }
        return Self.model(state, run, windows: inventory.snapshot.windows, icon: cache.icon(for:),
                          image: state.selectedID.flatMap(cache.sharpOrCardPreview(for:)))
    }

    static func model(_ state: WindowChooserState, _ run: RestoreRun, windows: [WindowInfo], icon: (Int32) -> NSImage?,
                      image: CGImage?) -> AssistOverlayModel? {
        guard let question = run.question else { return nil }
        let slot = run.workspace.slots[question.slot]
        var model = AssistOverlayModel()
        model.regions = ([question.slot] + run.laterSlots).map { run.workspace.slots[$0].unitFrame }
        model.selectedRegion = 0
        model.image = image
        model.search.mode = .choose
        // Every window here is the app's, which the question names.
        let savedTitle = WindowTitle.withoutAppName(slot.title, appName: slot.appName)
        model.search.composerTitle = L("Workspace \(run.workspace.number): which \(slot.appName) window goes here? It was “\(savedTitle)”")
        let byID = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        model.search.cards = state.items.compactMap { id in
            guard let w = byID[id] else { return nil }
            let place: String? = switch w.kind {
            case .onScreen: nil
            case .otherSpace: L("Other desktop")
            case .minimized: L("Minimized")
            case .appHidden: L("Hidden")
            }
            let title = WindowTitle.withoutAppName(w.title, appName: w.appName)
            return .init(id: id, title: title.isEmpty ? w.appName : title, appName: w.appName, icon: icon(w.pid), image: nil,
                         kind: w.kind, accessory: place)
        }
        model.search.selectedIndex = state.selectedID.flatMap { id in model.search.cards.firstIndex { $0.id == id } }
        model.search.query = state.query
        model.search.isSearching = !state.query.isEmpty
        model.search.showsSearchBar = true
        if state.selectedID != nil { model.search.hints.append(.init("↩", L("place"))) }
        model.search.hints += [.init("▲▼", L("select")), .init("esc", state.query.isEmpty ? L("leave it out") : L("clear"))]
        return model
    }
}
