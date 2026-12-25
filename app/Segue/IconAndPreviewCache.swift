import AppKit
import QuartzCore
import SegueCore
import SegueSystem

/// Caches app icons and in-memory window preview bitmaps (card-sized and sharp large-preview
/// bitmaps) and schedules ScreenCaptureKit captures with generation-based cancellation.
@MainActor
final class IconAndPreviewCache {
    /// How many cards to refresh on show; the rest keep their cached image.
    private let refreshLimit = 30
    /// Running-app icons by PID, pruned as windows/apps exit so PID reuse can't serve a stale icon.
    private var icons: [Int32: NSImage] = [:]
    /// App icons for workspace maps and launcher rows, by app path.
    private var appIcons: [String: NSImage] = [:]
    /// App icons looked up by bundle ID (e.g. browser tabs), cleared alongside `appIcons`.
    private var bundleIcons: [String: NSImage?] = [:]
    /// Window images (cache and refresh). In memory only.
    private var previews = ByteLRU<WindowID, CGImage>(capacity: 60 * 1_048_576)
    /// Images for the large workspace preview, captured near the size it draws them.
    private var sharpPreviews = ByteLRU<WindowID, CGImage>(capacity: 120 * 1_048_576)
    /// Windows already captured sharp in the current ⌥ Tab hold.
    private var sharpRequested: Set<WindowID> = []
    /// In-flight sharp capture tasks, cancelled on hide or display change.
    private var sharpTasks: [WindowID: Task<Void, Never>] = [:]
    /// Orders preview requests, which travel in separate tasks.
    private var generation = 0
    private lazy var snapshots = SnapshotService { [weak self] id, image, _ in self?.received(image, for: id) }

    var onPreviewArrived: ((WindowID) -> Void)?
    var onSharpPreviewArrived: ((WindowID) -> Void)?

    // MARK: Lookup

    func preview(for id: WindowID) -> CGImage? {
        previews.value(for: id)
    }

    func sharpOrCardPreview(for id: WindowID) -> CGImage? {
        sharpPreviews.value(for: id) ?? previews.value(for: id)
    }

    func icon(for pid: Int32) -> NSImage? {
        if let icon = icons[pid] { return icon }
        let icon = NSRunningApplication(processIdentifier: pid)?.icon
        icons[pid] = icon
        return icon
    }

    func icon(forApp path: String) -> NSImage {
        if let icon = appIcons[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        appIcons[path] = icon
        return icon
    }

    func icon(forBundleID bundleID: String) -> NSImage? {
        if let cached = bundleIcons[bundleID] { return cached }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { icon(forApp: $0.path) }
        bundleIcons[bundleID] = icon
        return icon
    }

    func appIcon(_ slot: Workspace.Slot) -> NSImage {
        if let icon = appIcons[slot.appPath] { return icon }
        let path = FileManager.default.fileExists(atPath: slot.appPath) ? slot.appPath
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: slot.bundleID)?.path
        let icon = path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .application)
        appIcons[slot.appPath] = icon
        return icon
    }

    // MARK: Pruning & lifecycle

    func prune(windows: [WindowInfo]) {
        let ids = Set(windows.map(\.id))
        let pids = Set(windows.map(\.pid))
        previews.retain(ids)
        sharpPreviews.retain(ids)
        icons = icons.filter { pids.contains($0.key) }
    }

    func resetAppIcons() {
        appIcons.removeAll()
        bundleIcons.removeAll()
    }

    func resetHoldSharpCache() {
        for task in sharpTasks.values { task.cancel() }
        sharpTasks.removeAll()
        sharpRequested.removeAll()
    }

    func cancelPending() {
        for task in sharpTasks.values { task.cancel() }
        sharpTasks.removeAll()
        generation += 1
        let gen = generation
        Task { await snapshots.cancelAll(generation: gen) }
    }

    // MARK: Captures

    func captureNow(_ id: WindowID, size: CGSize) async -> CGImage? {
        await snapshots.captureNow(id, size: size)
    }

    /// Requests card-sized previews for `visible` IDs, prioritizing `selected` and stale entries.
    func refreshCardPreviews(visible: [WindowID], selected: WindowID?, windows: [WindowInfo]) {
        guard SnapshotService.isAllowed else { return }
        let now = CACurrentMediaTime()
        let ids = PreviewRefresh.order(visible: Array(visible.prefix(refreshLimit)), selected: selected,
                                       storedAt: { [previews] in previews.storedAt($0) }, now: now)
        guard !ids.isEmpty else { return }
        let sizes = Dictionary(windows.map { ($0.id, $0.frame.size) }, uniquingKeysWith: { a, _ in a })
        generation += 1
        let gen = generation
        Task { await snapshots.request(ids, sizes: sizes, generation: gen) }
    }

    /// Captures the selected workspace's open windows near the pixel width the large preview draws.
    func requestSharpPreviews(workspace: Workspace, slotMatches: [Int: WindowID], drawnWidth: CGFloat, windows: [WindowInfo]) {
        guard SnapshotService.isAllowed else { return }
        let sizes = Dictionary(windows.map { ($0.id, $0.frame.size) }, uniquingKeysWith: { a, _ in a })
        for (i, id) in slotMatches.sorted(by: { $0.key < $1.key })
        where !sharpRequested.contains(id) && workspace.slots.indices.contains(i) {
            guard let size = sizes[id] else { continue }
            sharpRequested.insert(id)
            let width = Double(drawnWidth * workspace.slots[i].unitFrame.width)
            sharpTasks[id]?.cancel()
            sharpTasks[id] = Task { [weak self, snapshots] in
                let image = await snapshots.captureNow(id, size: size, maxPixelWidth: width)
                guard !Task.isCancelled, let self else { return }
                self.sharpTasks[id] = nil
                guard let image else { return }
                self.receivedSharp(image, for: id)
            }
        }
    }

    /// Captures the window just left once it is behind, unless a switcher re-opened meanwhile.
    func captureAfterSwitch(_ window: WindowInfo, isSwitcherVisible: @escaping @MainActor () -> Bool) {
        guard SnapshotService.isAllowed else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !isSwitcherVisible() else { return }
            self.generation += 1
            let gen = self.generation
            Task { await self.snapshots.requestOne(window.id, size: window.frame.size, generation: gen) }
        }
    }

    func summary() async -> String {
        let ms = await snapshots.captureMs
        let blank = await snapshots.blankCount
        let captures = Stats(ms).map { "captures: \($0.summary)" } ?? "captures: none yet"
        return "\(captures); \(blank) blank\ncache: \(previews.count) images, \(previews.totalCost / 1_048_576) MB of \(previews.capacity / 1_048_576) MB"
            + (SnapshotService.isAllowed ? "" : "\nScreen Recording is off: cards show icons and titles")
    }

    private func received(_ image: CGImage, for id: WindowID) {
        previews.insert(image, for: id, cost: image.bytesPerRow * image.height, at: CACurrentMediaTime())
        onPreviewArrived?(id)
    }

    private func receivedSharp(_ image: CGImage, for id: WindowID) {
        sharpPreviews.insert(image, for: id, cost: image.bytesPerRow * image.height, at: CACurrentMediaTime())
        onSharpPreviewArrived?(id)
    }
}
