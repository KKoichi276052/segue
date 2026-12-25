import ApplicationServices
import CoreGraphics
import SegueCore

// Accessibility helpers.
public enum AX {
    public static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    nonisolated(unsafe) private static let frameAttributes = [kAXPositionAttribute, kAXSizeAttribute] as [CFString]
    nonisolated(unsafe) private static let frameAndFullScreenAttributes = [kAXPositionAttribute, kAXSizeAttribute, "AXFullScreen"] as [CFString]

    /// The element's frame in Accessibility coordinates (origin at the top left of the
    /// primary display, y pointing down), the same space as the Window Server's bounds.
    /// Reads position and size in one Accessibility IPC round trip.
    public static func frame(_ element: AXUIElement) -> CGRect? {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, frameAttributes as CFArray, AXCopyMultipleAttributeOptions(), &values) == .success,
              let list = values as? [Any], list.count >= 2
        else { return nil }
        return extractFrame(pos: list[0], size: list[1])
    }

    /// Reads a window's frame and full-screen state in a single Accessibility IPC round trip.
    public static func frameAndFullScreen(_ element: AXUIElement) -> (frame: CGRect, isFullScreen: Bool)? {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, frameAndFullScreenAttributes as CFArray, AXCopyMultipleAttributeOptions(), &values) == .success,
              let list = values as? [Any], list.count >= 2,
              let rect = extractFrame(pos: list[0], size: list[1])
        else { return nil }
        let fullScreen = list.count >= 3 && (list[2] as? Bool) == true
        return (rect, fullScreen)
    }

    private static func extractFrame(pos: Any, size: Any) -> CGRect? {
        let axValueType = AXValueGetTypeID()
        guard CFGetTypeID(pos as CFTypeRef) == axValueType,
              CFGetTypeID(size as CFTypeRef) == axValueType
        else { return nil }
        var origin = CGPoint.zero
        var cgSize = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &cgSize)
        else { return nil }
        return CGRect(origin: origin, size: cgSize)
    }

    /// Whether the window is in macOS full screen, where Accessibility cannot move or resize it.
    public static func isFullScreen(_ window: AXUIElement) -> Bool {
        attribute(window, "AXFullScreen") == true
    }

    /// Looks up a window's element directly on its application when the inventory hasn't
    /// cached it yet (for example, a window that just appeared). Call on the Accessibility thread.
    static func windowElement(id: WindowID, pid: pid_t) -> AXUIElement? {
        let windows: [AXUIElement] = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
        return windows.first { PrivateAPI.windowID(of: $0) == id }
    }

    @discardableResult
    public static func setBool(_ element: AXUIElement, _ name: String, _ value: Bool) -> AXError {
        AXUIElementSetAttributeValue(element, name as CFString, value as CFBoolean)
    }

    @discardableResult
    static func setPosition(_ element: AXUIElement, _ point: CGPoint) -> AXError {
        var p = point
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
    }

    @discardableResult
    static func setSize(_ element: AXUIElement, _ size: CGSize) -> AXError {
        var s = size
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &s)!)
    }

    /// Moves and resizes a window. Size, position, size: the first size lets the window fit
    /// where it's going, the second fixes a size the old position clamped. An app learns that
    /// its window changed display a little after the move (20–60 ms in Chromium and Electron
    /// apps) and until then holds it to the old display's height, so a window sent to another
    /// display that came out smaller than asked is asked again until it fits, for up to 0.2 s.
    public static func setFrame(_ window: AXUIElement, _ frame: CGRect, currentFrame: CGRect? = nil) {
        let from = (currentFrame ?? AX.frame(window)).flatMap { display(at: CGPoint(x: $0.midX, y: $0.midY)) }
        withoutAnimation(window) {
            setSize(window, frame.size)
            setPosition(window, frame.origin)
            setSize(window, frame.size)
            guard from != display(at: CGPoint(x: frame.midX, y: frame.midY)) else { return }
            let deadline = ContinuousClock.now + .milliseconds(200)
            var retries = 0
            while let landed = AX.frame(window), landed.width < frame.width - 1 || landed.height < frame.height - 1,
                  ContinuousClock.now < deadline {
                usleep(10_000)
                setSize(window, frame.size)
                retries += 1
            }
            if retries > 0 { Log.app.info("asked a window on another display for its size \(retries) more time(s)") }
        }
    }

    /// The display holding `point` in Accessibility coordinates, which are Core Graphics'
    /// global display coordinates.
    private static func display(at point: CGPoint) -> CGDirectDisplayID? {
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &id, &count) == .success, count > 0 else { return nil }
        return id
    }

    /// Moves a window without resizing it. Every window move goes through here or `setFrame`.
    public static func move(_ window: AXUIElement, to point: CGPoint) {
        withoutAnimation(window) { setPosition(window, point) }
    }

    /// When an app has AXEnhancedUserInterface on (Zen does), macOS animates its windows'
    /// moves and resizes: a stashed window glides in from where it was parked, and a position
    /// set during a resize is lost. So the flag is off for `body` and back on straight after.
    static func withoutAnimation(_ window: AXUIElement, _ body: () -> Void) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return body() }
        let app = AXUIElementCreateApplication(pid)
        let wasOn = (attribute(app, enhancedUserInterface) as Bool?) == true
        if wasOn { setBool(app, enhancedUserInterface, false) }
        body()
        if wasOn { setBool(app, enhancedUserInterface, true) }
    }

    /// Disables `AXEnhancedUserInterface` on `window`'s app if it was on, returning its PID
    /// to pass to `restoreAnimation(for:)` once a multi-step move/drag finishes.
    static func disableAnimation(for window: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard (attribute(app, enhancedUserInterface) as Bool?) == true else { return nil }
        setBool(app, enhancedUserInterface, false)
        return pid
    }

    static func restoreAnimation(for pid: pid_t) {
        setBool(AXUIElementCreateApplication(pid), enhancedUserInterface, true)
    }

    private static let enhancedUserInterface = "AXEnhancedUserInterface"

    @discardableResult
    public static func perform(_ element: AXUIElement, _ action: String) -> AXError {
        AXUIElementPerformAction(element, action as CFString)
    }

    /// Sets the messaging timeout for every element, so one frozen app can't stall Segue.
    public static func setGlobalTimeout(_ seconds: Float) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), seconds)
    }
}
