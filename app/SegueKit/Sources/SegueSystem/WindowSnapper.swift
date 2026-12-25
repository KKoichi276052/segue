import AppKit
import ApplicationServices
import SegueCore

/// Snaps the focused window, or the launcher's selected one, with a global hotkey: to the left or right
/// part of the display it's on, cycling ½ → ⅔ → ⅓ on repeated presses, or to the whole
/// visible area. Needs Device Control and Data Access (Accessibility). The Accessibility calls
/// run on the inventory's thread, so a frozen app can't stall Segue.
@MainActor
public final class WindowSnapper {
    /// Remembered last snap; touched only on the Accessibility thread so rapid presses never read stale memory.
    private final class MemoryBox: @unchecked Sendable {
        var value: Snap.Memory?
    }

    private let inventory: WindowInventory
    private let memory = MemoryBox()
    /// Something to tell the owner, such as no window to snap.
    public var onNote: ((String) -> Void)?
    /// A window was snapped: where it landed, for snap assist.
    public var onSnapped: ((Snap.Memory) -> Void)?

    public init(inventory: WindowInventory) {
        self.inventory = inventory
    }

    /// "Snapping needs Accessibility", naming the pane as this macOS version does.
    private static var needsPermission: String {
        let pane = PermissionKind.control.paneName(macOSMajor: PermissionsCoordinator.macOSMajor)
        return L("Snapping needs \(pane)")
    }

    /// Snaps the focused window. Calls `completion`, when given, on the main thread with where
    /// it landed, or nil when nothing was snapped. `staysAtStep`: see `Snap.next`.
    public func snap(_ action: SnapAction, staysAtStep: Bool = false,
                     completion: (@MainActor @Sendable (Snap.Memory?) -> Void)? = nil) {
        guard AXIsProcessTrusted() else {
            onNote?(Self.needsPermission)
            completion?(nil)
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication else { return completion?(nil) ?? () }
        let pid = app.processIdentifier
        let noWindow = app.localizedName.map { L("No window to snap in \($0)") } ?? L("No window to snap")
        // Displays in Accessibility coordinates: whole frames, to find the window's display,
        // and visible areas (below the menu bar, beside the Dock), to snap within.
        let displays = DisplayArea.all
        let memory = self.memory
        let start = ContinuousClock.now
        inventory.onAccessibilityThread { [weak self] in
            let element = AXUIElementCreateApplication(pid)
            guard let window: AXUIElement = AX.attribute(element, kAXFocusedWindowAttribute) else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.onNote?(noWindow)
                        completion?(nil)
                    }
                }
                return
            }
            let result = Self.snap(window, action, staysAtStep: staysAtStep, displays: displays, last: memory.value, start: start)
            memory.value = result
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let result { self?.onSnapped?(result) }
                    completion?(result)
                }
            }
        }
    }

    /// Snaps a given window rather than the focused one: the launcher's selected row,
    /// within the display it's on. Calls `completion` on the main thread
    /// with where it landed, or nil when it wasn't snapped.
    public func snap(_ action: SnapAction, window id: WindowID, staysAtStep: Bool = false,
                     completion: @escaping @MainActor @Sendable (Snap.Memory?) -> Void) {
        guard AXIsProcessTrusted() else {
            onNote?(Self.needsPermission)
            completion(nil)
            return
        }
        if let info = inventory.snapshot.windows.first(where: { $0.id == id }), info.isAppHidden {
            inventory.unhideApp(info.pid)
        }
        let displays = DisplayArea.all
        let memory = self.memory
        let start = ContinuousClock.now
        inventory.withElement(id) { [weak self] window in
            guard let window else {
                DispatchQueue.main.async { MainActor.assumeIsolated { completion(nil) } }
                return
            }
            if AX.attribute(window, kAXMinimizedAttribute) == true { AX.setBool(window, kAXMinimizedAttribute, false) }
            let result = Self.snap(window, action, staysAtStep: staysAtStep, displays: displays, last: memory.value, start: start)
            memory.value = result
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let result { self?.onSnapped?(result) }
                    completion(result)
                }
            }
        }
    }

    /// Puts window `id` at `frame` (Accessibility coordinates) in `area`, for snap assist:
    /// unminimized and raised, and kept flush with the right or bottom edge it's
    /// against when the app keeps it bigger. Calls `completion` on the main thread with where
    /// it was and where it landed, or nils when it couldn't be reached.
    public func place(_ id: WindowID, at frame: CGRect, in area: CGRect,
                      completion: @escaping @MainActor @Sendable (_ previous: CGRect?, _ landed: CGRect?) -> Void) {
        guard AXIsProcessTrusted() else {
            onNote?(Self.needsPermission)
            completion(nil, nil)
            return
        }
        inventory.withElement(id) { window in
            guard let window, !AX.isFullScreen(window) else {
                DispatchQueue.main.async { MainActor.assumeIsolated { completion(nil, nil) } }
                return
            }
            if AX.attribute(window, kAXMinimizedAttribute) == true { AX.setBool(window, kAXMinimizedAttribute, false) }
            let previous = AX.frame(window)
            AX.setFrame(window, frame)
            var landed = AX.frame(window) ?? frame
            let pastRight = frame.maxX >= area.maxX - 1 && landed.maxX > area.maxX + 1
            let pastBottom = frame.maxY >= area.maxY - 1 && landed.maxY > area.maxY + 1
            if pastRight || pastBottom {
                AX.move(window, to: CGPoint(x: pastRight ? max(area.minX, area.maxX - landed.width) : landed.minX,
                                            y: pastBottom ? max(area.minY, area.maxY - landed.height) : landed.minY))
                landed = AX.frame(window) ?? landed
            }
            AX.perform(window, kAXRaiseAction)
            let result = landed
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(previous, result) } }
        }
    }

    /// Snaps `window` on the Accessibility thread and hands back what to remember for the
    /// next press, or nil when it couldn't.
    nonisolated private static func snap(_ window: AXUIElement, _ action: SnapAction, staysAtStep: Bool, displays: [DisplayArea],
                                         last: Snap.Memory?, start: ContinuousClock.Instant) -> Snap.Memory? {
        guard let info = AX.frameAndFullScreen(window), !info.isFullScreen else { return nil }
        let current = info.frame
        let id = PrivateAPI.windowID(of: window)
        // Off every display (left there by an unplugged one, say): the first display, so a
        // snap key brings it back.
        let index = DisplayPick.display(of: current, among: displays.map(\.frame))
            ?? displays.indices.max { displays[$0].frame.intersection(current).width < displays[$1].frame.intersection(current).width }
        guard let index else { return nil }
        let area = displays[index].visible
        let (target, step) = Snap.next(action, current: current, windowID: id, in: area, last: last, staysAtStep: staysAtStep)
        let landed = place(window, at: target, action, in: area, currentFrame: current)
        let ms = (ContinuousClock.now - start).milliseconds
        Log.app.info("snap \(action.rawValue, privacy: .public) step \(step) in \(fmt(ms), privacy: .public) ms; asked \(Int(target.width))×\(Int(target.height)), got \(Int(landed.width))×\(Int(landed.height))")
        return Snap.Memory(windowID: id, action: action, step: step, landed: landed)
    }

    /// Puts `window` at `target` for `action` in `area` and returns where it landed. Runs on
    /// the Accessibility thread. An app that kept the window larger than asked (a minimum size)
    /// pushes it past the right or bottom edge, so a part against that edge is kept flush with it.
    nonisolated static func place(_ window: AXUIElement, at target: CGRect, _ action: SnapAction, in area: CGRect,
                                  currentFrame: CGRect? = nil) -> CGRect {
        AX.setFrame(window, target, currentFrame: currentFrame)
        var landed = AX.frame(window) ?? target
        let pastRight = action.isRightSide && landed.maxX > area.maxX + 1
        let pastBottom = action.isBottom && landed.maxY > area.maxY + 1
        if pastRight || pastBottom {
            AX.move(window, to: CGPoint(x: pastRight ? max(area.minX, area.maxX - landed.width) : landed.minX,
                                        y: pastBottom ? max(area.minY, area.maxY - landed.height) : landed.minY))
            landed = AX.frame(window) ?? landed
        }
        return landed
    }
}
