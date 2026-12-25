import AppKit
import ApplicationServices
import CoreGraphics
import SegueCore

/// Moves and resizes the window under the pointer while the modifiers are held, with no click.
/// `PointerDrag.Tracker` decides when to grab, drag and let go;
/// this class watches the events and does the Accessibility work. Letting go of a move with
/// the pointer at the left or right edge of the screen snaps the window to that half.
///
/// Its event tap is listen-only and exists only while the feature is on: it never holds up the
/// pointer or a key, and costs nothing when off. Moves go through `AX.move` and `AX.setFrame`,
/// as snapping does, on the inventory's thread. Pointer events arrive faster than an app can
/// move its window, so only the latest one waits while a move is under way.
@MainActor
public final class WindowMover {
    /// A grabbed window. Created on the Accessibility thread and only read after.
    private final class Grab: @unchecked Sendable {
        let window: AXUIElement
        let start: CGRect
        let mode: PointerDrag.Mode
        let corner: PointerDrag.Corner
        /// Non-nil when the app had `AXEnhancedUserInterface` enabled and we turned it off for the drag.
        let enhancedPID: pid_t?

        init(window: AXUIElement, start: CGRect, mode: PointerDrag.Mode, corner: PointerDrag.Corner, enhancedPID: pid_t?) {
            self.window = window
            self.start = start
            self.mode = mode
            self.corner = corner
            self.enhancedPID = enhancedPID
        }
    }

    private let inventory: WindowInventory
    private let focuser: WindowFocuser
    private var tracker = PointerDrag.Tracker(move: nil, resize: nil)
    private let eventTap = EventTap()

    /// Bumped on every grab and release, so late Accessibility results for an old grab are dropped.
    private var generation = 0
    private var grab: Grab?
    private var pendingDelta: CGPoint?
    /// An edge drop that happened while the grab was still reading the window on the Accessibility thread.
    private var pendingDrop: (action: SnapAction, area: CGRect, target: CGRect)?
    private var moving = false
    /// The window being moved, and the displays as they were when it was grabbed.
    private var grabbedID: WindowID?
    private var displays: [DisplayArea] = []
    /// Where the window would snap if let go now, as last shown.
    private var outline: CGRect?

    public var isInstalled: Bool { eventTap.isInstalled }
    /// Shows where a moved window will snap if let go now, behind the window being moved, or
    /// hides it with nil. Accessibility coordinates.
    public var onOutline: ((_ target: CGRect?, _ behind: WindowID?) -> Void)?

    public init(inventory: WindowInventory, focuser: WindowFocuser? = nil) {
        self.inventory = inventory
        self.focuser = focuser ?? WindowFocuser(inventory: inventory)
    }

    /// The modifiers that move and resize; nil turns that one off.
    public func configure(move: Set<HotkeySpec.Modifier>?, resize: Set<HotkeySpec.Modifier>?) {
        letGo()
        tracker = PointerDrag.Tracker(move: move, resize: resize)
    }

    /// Creates the tap while on, removes it while off (the menu toggle).
    public var isEnabled = false {
        didSet {
            if isEnabled { install() } else if oldValue || isInstalled { uninstall() }
        }
    }

    // MARK: Event tap

    private func install() {
        guard !eventTap.isInstalled, AXIsProcessTrusted() else { return }
        let types: [CGEventType] = [.flagsChanged, .mouseMoved, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard eventTap.install(place: .tailAppendEventTap, options: .listenOnly, mask: mask,
                               onEvent: { [weak self] type, event in
                                   self?.handle(type: type, event: event)
                                   return false
                               })
        else {
            Log.keys.error("move tap could not be created")
            return
        }
        Log.keys.info("move tap created")
    }

    private func uninstall() {
        letGo()
        _ = tracker.reset()
        eventTap.uninstall()
    }

    /// Re-enables the tap if macOS turned it off (after sleep, for example).
    public func ensureEnabled() {
        guard eventTap.ensureEnabled() else { return }
        Log.keys.error("move tap was off; re-enabled")
    }

    private func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout:
            letGo()
            _ = tracker.reset()
            eventTap.reenable()
        case .tapDisabledByUserInput:
            letGo()
            _ = tracker.reset()
            if isEnabled && AXIsProcessTrusted() { eventTap.reenable() }
        case .flagsChanged:
            run(tracker.modifiersChanged(EventTap.modifiers(event.flags), at: event.location))
        case .mouseMoved:
            // A pointer move carries the modifiers too: catch up if a change was missed.
            let held = EventTap.modifiers(event.flags)
            if held != tracker.held { run(tracker.modifiersChanged(held, at: event.location)) }
            guard tracker.isArmed else { return }
            run(tracker.pointerMoved(to: event.location))
            if tracker.grabbed, tracker.mode == .move { showOutline(edgeTarget(at: event.location)?.target) }
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown:
            run(tracker.keyOrClick())
        default:
            break
        }
    }

    // MARK: Grabbing and moving

    private func run(_ actions: [PointerDrag.Tracker.Action]) {
        for action in actions {
            switch action {
            case .grab(let mode, let point): start(mode, at: point)
            case .drag(let delta): send(delta)
            case .drop(let point): drop(at: point)
            case .release: letGo()
            }
        }
    }

    private func letGo() {
        generation += 1
        if let pid = grab?.enhancedPID {
            inventory.onAccessibilityThread { AX.restoreAnimation(for: pid) }
        }
        grab = nil
        grabbedID = nil
        pendingDelta = nil
        pendingDrop = nil
        moving = false
        showOutline(nil)
    }

    private func showOutline(_ target: CGRect?) {
        guard target != outline else { return }
        outline = target
        onOutline?(target, grabbedID)
    }

    /// The half a window let go at `point` snaps to, if the pointer is at a screen edge.
    private func edgeTarget(at point: CGPoint) -> (action: SnapAction, area: CGRect, target: CGRect)? {
        guard grabbedID != nil, let (action, index) = PointerDrag.edgeSnap(point, displays: displays.map(\.frame)) else { return nil }
        let area = displays[index].visible
        return (action, area, Snap.frame(action, step: 0, in: area))
    }

    private func start(_ mode: PointerDrag.Mode, at point: CGPoint) {
        letGo()
        guard let server = PointerDrag.windowUnder(point, frontToBack: WindowServer.list(onScreenOnly: true), ownPID: getpid()) else { return }
        let id = server.id, pid = server.pid
        grabbedID = id
        displays = DisplayArea.all
        // The window comes to the front, focused, as it's grabbed. The focuser's work is queued
        // on the Accessibility thread ahead of the grab below.
        focuser.focus(WindowInfo(id: id, pid: pid, appName: server.ownerName, bundleID: nil, title: server.title ?? "",
                                 frame: server.bounds, isMinimized: false, isAppHidden: false, isOnScreen: true,
                                 hasAccessibilityElement: true))
        let generation = self.generation
        let started = ContinuousClock.now
        let inventory = self.inventory
        inventory.withElement(id) { [weak self] known in
            guard let window = known ?? AX.windowElement(id: id, pid: pid),
                  let info = AX.frameAndFullScreen(window), !info.isFullScreen
            else {
                Log.app.info("move: no movable Accessibility element for window \(id)")
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.generation == generation else { return }
                        self.letGo()
                    }
                }
                return
            }
            let frame = info.frame
            let enhancedPID = AX.disableAnimation(for: window)
            let grab = Grab(window: window, start: frame, mode: mode, corner: PointerDrag.nearestCorner(of: frame, to: point),
                            enhancedPID: enhancedPID)
            let ms = (ContinuousClock.now - started).milliseconds
            Log.app.info("\(mode.rawValue, privacy: .public): grabbed window \(id) in \(fmt(ms, 1), privacy: .public) ms")
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == generation else {
                        if let enhancedPID { inventory.onAccessibilityThread { AX.restoreAnimation(for: enhancedPID) } }
                        return
                    }
                    if let edge = self.pendingDrop {
                        if let enhancedPID { self.inventory.onAccessibilityThread { AX.restoreAnimation(for: enhancedPID) } }
                        self.letGo()
                        self.snapDropped(grab, to: edge)
                        return
                    }
                    self.grab = grab
                    if let delta = self.pendingDelta { self.send(delta) }
                }
            }
        }
    }

    /// The move's modifiers were let go with the pointer at `point`. At the left or right edge
    /// of the screen the window snaps to that half, as in macOS. The snap is queued on
    /// the Accessibility thread after the move under way; moves still waiting are dropped.
    private func drop(at point: CGPoint) {
        let edge = edgeTarget(at: point)
        if let grab {
            letGo()
            if let edge { snapDropped(grab, to: edge) }
            return
        }
        if grabbedID != nil, let edge {
            // Grab is still reading the window on the Accessibility thread; snap as soon as it arrives.
            pendingDelta = nil
            pendingDrop = edge
            showOutline(nil)
            return
        }
        letGo()
    }

    private func snapDropped(_ grab: Grab, to edge: (action: SnapAction, area: CGRect, target: CGRect)) {
        let (action, area, target) = edge
        inventory.onAccessibilityThread {
            let landed = WindowSnapper.place(grab.window, at: target, action, in: area)
            Log.app.info("move: dropped at the \(action.rawValue, privacy: .public) edge; asked \(Int(target.width))×\(Int(target.height)), got \(Int(landed.width))×\(Int(landed.height))")
        }
    }

    /// The pointer is `delta` from where the window was grabbed. Moves now, or after the move
    /// under way; only the latest waits.
    private func send(_ delta: CGPoint) {
        pendingDelta = delta
        guard let grab, !moving else { return }
        pendingDelta = nil
        moving = true
        let generation = self.generation
        inventory.onAccessibilityThread { [weak self] in
            Self.apply(grab, delta)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == generation else { return }
                    self.moving = false
                    if let next = self.pendingDelta { self.send(next) }
                }
            }
        }
    }

    /// Runs on the Accessibility thread. `AXEnhancedUserInterface` is already turned off for
    /// the duration of the drag, avoiding repeated IPC checks on every pointer event.
    private nonisolated static func apply(_ grab: Grab, _ delta: CGPoint) {
        switch grab.mode {
        case .move:
            AX.setPosition(grab.window, PointerDrag.moved(grab.start, by: delta).origin)
        case .resize:
            let target = PointerDrag.resized(grab.start, from: grab.corner, by: delta)
            AX.setSize(grab.window, target.size)
            AX.setPosition(grab.window, target.origin)
            AX.setSize(grab.window, target.size)
            // An app that kept the window larger than asked (a minimum size, or Terminal's
            // character cells) would push the far corner away; put it back.
            guard let landed = AX.frame(grab.window), landed.size != target.size else { return }
            let anchored = PointerDrag.anchored(landed.size, start: grab.start, corner: grab.corner)
            if abs(anchored.minX - landed.minX) > 1 || abs(anchored.minY - landed.minY) > 1 {
                AX.setPosition(grab.window, anchored.origin)
            }
        }
    }
}
