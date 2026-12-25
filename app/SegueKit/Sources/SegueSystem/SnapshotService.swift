import AppKit
import CoreGraphics
import os
import ScreenCaptureKit
import SegueCore

/// Captures window images with ScreenCaptureKit. A capture costs about 34 ms whatever its size
/// and the system mostly serializes them, so this takes one at a time, in the order
/// asked. Images are handed to the caller and never written anywhere. Needs Screen Recording.
/// Slower when measured: capturing in batches (156–407 ms), and a stream per window (81 ms to the
/// first frame, and none for hidden apps).
public actor SnapshotService {
    public typealias Delivery = @MainActor @Sendable (WindowID, CGImage, Double) -> Void

    private static let allowedCache = OSAllocatedUnfairLock<Bool?>(initialState: nil)
    private static let deviceRGB = CGColorSpaceCreateDeviceRGB()

    private let deliver: Delivery
    private var queue: [(id: WindowID, size: (width: Double, height: Double))] = []
    private var running = false
    private var windows: [WindowID: SCWindow] = [:]
    private var contentFetchedAt: ContinuousClock.Instant?
    private var contentFetchTask: Task<Void, Never>?
    public private(set) var captureMs: [Double] = []
    public private(set) var blankCount = 0

    /// `deliver` gets each image with the capture time in milliseconds.
    public init(deliver: @escaping Delivery) {
        self.deliver = deliver
    }

    /// Cached Screen Recording permission. macOS applies Screen Recording changes only on
    /// relaunch, and `PermissionsCoordinator.current()` refreshes this cache, avoiding repeated
    /// synchronous TCC IPC (~8–12 ms per call) on hot paths.
    public static var isAllowed: Bool {
        if let cached = allowedCache.withLock({ $0 }) { return cached }
        let allowed = CGPreflightScreenCaptureAccess()
        allowedCache.withLock { $0 = allowed }
        return allowed
    }

    public static func setCachedAllowed(_ allowed: Bool) {
        allowedCache.withLock { $0 = allowed }
    }

    /// The newest generation seen. Calls come from separate tasks that can arrive out of
    /// order; anything older than the newest is ignored.
    private var generation = 0

    private func accept(_ generation: Int) -> Bool {
        guard generation >= self.generation else { return false }
        self.generation = generation
        return true
    }

    /// Replaces the queue with these windows, in order. `sizes` are the windows' sizes in points.
    public func request(_ ids: [WindowID], sizes: [WindowID: CGSize], generation: Int) {
        guard accept(generation) else { return }
        queue = ids.compactMap { id in sizes[id].map { (id, (Double($0.width), Double($0.height))) } }
        guard !running, !queue.isEmpty else { return }
        running = true
        Task { await drain() }
    }

    /// Appends one window, for the capture after a switch.
    public func requestOne(_ id: WindowID, size: CGSize, generation: Int) {
        guard accept(generation) else { return }
        queue.removeAll { $0.id == id }
        queue.append((id, (Double(size.width), Double(size.height))))
        guard !running else { return }
        running = true
        Task { await drain() }
    }

    /// Captures one window now, outside the queue, sharper than a card's image (up to as many
    /// pixels a point as its display has, at most two, `maxPixelWidth` wide): for a stashed
    /// window's slide and the large workspace preview. Nil without Screen Recording, or when
    /// the capture fails or comes back blank.
    public func captureNow(_ id: WindowID, size: CGSize, maxPixelWidth: Double = 2400) async -> CGImage? {
        guard Self.isAllowed, let window = await scWindow(id) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        // ScreenCaptureKit scales a window down to fit but not up: asking a 1x display's window
        // for two pixels a point leaves it in the top-left of a transparent image, which then
        // draws at about half size (a stashed window slid in small on a 1x monitor).
        let pixels = PreviewRefresh.pixelSize(windowSize: (Double(size.width), Double(size.height)),
                                              maxPixelWidth: max(200, maxPixelWidth), maxScale: min(2, max(1, Double(filter.pointPixelScale))))
        let config = SCStreamConfiguration()
        config.width = pixels.width
        config.height = pixels.height
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        do {
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            return Self.hasContent(image) ? image : nil
        } catch {
            Log.snapshots.debug("captureNow \(id) failed: \(error.localizedDescription, privacy: .public)")
            windows[id] = nil
            return nil
        }
    }

    public func cancelAll(generation: Int) {
        guard accept(generation) else { return }
        queue.removeAll()
    }

    private func drain() async {
        defer { running = false }
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard Self.isAllowed else { queue.removeAll(); return }
            guard let window = await scWindow(next.id) else { continue }
            let pixels = PreviewRefresh.pixelSize(windowSize: next.size)
            let config = SCStreamConfiguration()
            config.width = pixels.width
            config.height = pixels.height
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            let start = ContinuousClock.now
            let signpost = Log.signposter.beginInterval("capture", id: Log.signposter.makeSignpostID())
            defer { Log.signposter.endInterval("capture", signpost) }
            do {
                let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window),
                                                                       configuration: config)
                let ms = (ContinuousClock.now - start).milliseconds
                captureMs.append(ms)
                if captureMs.count > 500 { captureMs.removeFirst(100) }
                // Failed captures of off-screen windows usually come back all black.
                guard Self.hasContent(image) else {
                    blankCount += 1
                    continue
                }
                await deliver(next.id, image, ms)
            } catch {
                Log.snapshots.debug("capture \(next.id) failed: \(error.localizedDescription, privacy: .public)")
                windows[next.id] = nil
            }
        }
    }

    /// ScreenCaptureKit's window object for an ID, refreshing the shareable content (tens of
    /// milliseconds) at most once a second when a window is unknown. Concurrent callers join
    /// the in-flight refresh rather than returning nil while it runs.
    private func scWindow(_ id: WindowID) async -> SCWindow? {
        if let window = windows[id] { return window }
        if let inFlight = contentFetchTask {
            await inFlight.value
            return windows[id]
        }
        if let fetched = contentFetchedAt, ContinuousClock.now - fetched < .seconds(1) { return nil }
        let task = Task {
            if let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) {
                windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
            }
            contentFetchedAt = .now
        }
        contentFetchTask = task
        await task.value
        contentFetchTask = nil
        return windows[id]
    }

    /// Whether the image has any visible, non-black content, from a 16 × 16 thumbnail.
    static func hasContent(_ image: CGImage) -> Bool {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: Self.deviceRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return stride(from: 0, to: pixels.count, by: 4).contains { pixels[$0] > 8 || pixels[$0 + 1] > 8 || pixels[$0 + 2] > 8 }
    }
}
