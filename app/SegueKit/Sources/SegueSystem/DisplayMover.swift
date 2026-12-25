import AppKit
import ApplicationServices
import SegueCore

/// Moves a window to another display at the same place and size, as fractions of the visible
/// area: D in a switcher chose the display, or a move-to-display key sends
/// the focused window to the next one. The Accessibility calls run on the inventory's thread.
public final class DisplayMover: Sendable {
    public enum Result: Sendable {
        case moved
        case alreadyThere
        /// No Accessibility element yet: the window is on another desktop, or just appeared.
        case unreachable
    }

    /// What a move-to-display key did with the focused window.
    public enum Step: Sendable, Equatable {
        /// To the display with this name.
        case moved(String)
        case onlyOneDisplay
        case noWindow
        /// A full-screen window has a desktop of its own; Accessibility can't move it.
        case fullScreen
    }

    private let inventory: WindowInventory

    public init(inventory: WindowInventory) {
        self.inventory = inventory
    }

    /// Calls `completion` on the main thread.
    @MainActor
    public func move(_ id: WindowID, to target: DisplayArea, completion: @escaping @MainActor @Sendable (Result) -> Void) {
        let displays = DisplayArea.all
        inventory.withElement(id) { element in
            let result: Result
            if let element, let info = AX.frameAndFullScreen(element), !info.isFullScreen {
                let current = info.frame
                let from = DisplayPick.display(of: current, among: displays.map(\.frame)).map { displays[$0].visible }
                if from == target.visible {
                    result = .alreadyThere
                } else {
                    // Off every display (parked, say): fit it in as if it came from the target.
                    Self.place(element, at: DisplayMove.frame(current, from: from ?? target.visible, to: target.visible),
                               in: target.visible, currentFrame: current)
                    result = .moved
                }
            } else {
                result = .unreachable
            }
            Log.app.info("move \(id) to \(target.name, privacy: .public): \(String(describing: result), privacy: .public)")
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    /// Sends the frontmost app's focused window to the next display, or the previous one, in
    /// the order D steps through them. Calls `completion` on the main thread.
    @MainActor
    public func moveFocused(backward: Bool, completion: @escaping @MainActor @Sendable (Step) -> Void) {
        let displays = DisplayArea.all
        guard displays.count > 1 else { return completion(.onlyOneDisplay) }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return completion(.noWindow) }
        inventory.onAccessibilityThread {
            let step: Step
            if let window: AXUIElement = AX.attribute(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute),
               let info = AX.frameAndFullScreen(window) {
                if info.isFullScreen {
                    step = .fullScreen
                } else if let next = DisplayMove.next(info.frame, among: displays.map { ($0.frame, $0.visible) }, backward: backward) {
                    Self.place(window, at: next.frame, in: displays[next.index].visible, currentFrame: info.frame)
                    step = .moved(displays[next.index].name)
                } else {
                    step = .onlyOneDisplay
                }
            } else {
                step = .noWindow
            }
            Log.app.info("move focused window \(backward ? "back" : "on", privacy: .public): \(String(describing: step), privacy: .public)")
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(step) } }
        }
    }

    /// Puts `window` at `target`, then reads it back: an app that kept it bigger than asked
    /// (a minimum size) can push it past an edge of `area`, so it's moved back inside. Runs on
    /// the Accessibility thread.
    private static func place(_ window: AXUIElement, at target: CGRect, in area: CGRect, currentFrame: CGRect? = nil) {
        AX.setFrame(window, target, currentFrame: currentFrame)
        guard let landed = AX.frame(window), let inside = DisplayMove.keptInside(landed, in: area) else { return }
        AX.move(window, to: inside)
        Log.app.info("kept \(Int(landed.width))×\(Int(landed.height)) inside the display, asked \(Int(target.width))×\(Int(target.height))")
    }
}
