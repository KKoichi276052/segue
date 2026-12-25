import CoreGraphics
import Testing
@testable import SegueCore

private let display = CGRect(x: 0, y: 0, width: 1500, height: 1000)
private let external = CGRect(x: 1500, y: 0, width: 1500, height: 1000)
/// The workspace's one window, over the left 60% of the display.
private let editor = window(1, pid: 10, "editor", CGRect(x: 0, y: 0, width: 900, height: 1000))
private let beside = CGRect(x: 1000, y: 100, width: 400, height: 400)

private func window(_ id: WindowID, pid: Int32, _ bundleID: String?, _ frame: CGRect, _ kind: WindowInfo.Kind = .onScreen) -> WindowInfo {
    WindowInfo(id: id, pid: pid, appName: "App \(pid)", bundleID: bundleID, title: "", frame: frame, isMinimized: kind == .minimized,
               isAppHidden: kind == .appHidden, isOnScreen: kind == .onScreen, hasAccessibilityElement: true)
}

private func hidden(_ others: [WindowInfo], panels: [ServerWindow] = [], placed: Set<WindowID> = [1], inDrawers: Set<Int32> = [],
                    only: String? = nil) -> Set<Int32> {
    let slot = Workspace.Slot(bundleID: "editor", appPath: "", appName: "Editor", title: "", unitFrame: .zero, display: "")
    let windows = [editor] + others
    let onScreen = windows.filter(\.isOnScreen).map {
        ServerWindow(id: $0.id, pid: $0.pid, ownerName: $0.appName, title: nil, bounds: $0.frame, isOnScreen: true)
    }
    return OtherApps.toHide(around: Workspace(number: 1, slots: [slot], savedAt: .distantPast), placed: placed, windows: windows,
                            onScreen: panels + onScreen, inDrawers: inDrawers, display: display, among: [display, external], only: only)
}

private func panel(_ id: WindowID, pid: Int32, _ frame: CGRect, layer: Int = 0) -> ServerWindow {
    ServerWindow(id: id, pid: pid, ownerName: "", title: nil, bounds: frame, isOnScreen: true, layer: layer)
}

/// Which apps are hidden around a workspace.
@Suite struct OtherAppsTests {
    @Test func anAppBesideTheWorkspaceIsHidden() {
        #expect(hidden([window(2, pid: 20, "chat", beside)]) == [20])
        #expect(hidden([window(2, pid: 20, "chat", beside), window(3, pid: 20, "chat", beside, .minimized)]) == [20])
    }

    @Test func anAppTheWorkspaceCoversStays() {
        #expect(hidden([window(2, pid: 20, "chat", CGRect(x: 100, y: 100, width: 600, height: 400))]) == [])
        #expect(hidden([window(2, pid: 20, "chat", CGRect(x: 510, y: 100, width: 400, height: 400))]) == [], "a 10-point strip of 400 shows")
        #expect(hidden([window(2, pid: 20, "chat", CGRect(x: 600, y: 100, width: 400, height: 400))]) == [20], "a quarter shows")
    }

    /// Both are leftovers: the one in front doesn't make the other one belong.
    @Test func anAppBehindAnotherLeftoverIsHiddenToo() {
        #expect(hidden([window(2, pid: 20, "chat", beside), window(3, pid: 30, "mail", beside)]) == [20, 30])
    }

    @Test func anotherWindowOfAnAppInTheWorkspaceStays() {
        #expect(hidden([window(2, pid: 10, "editor", beside)]) == [])
        #expect(hidden([window(2, pid: 11, "editor", beside)]) == [], "a second copy of the app")
    }

    @Test func anAppWithAWindowHidingShouldntTakeStays() {
        let chat = window(2, pid: 20, "chat", beside)
        #expect(hidden([chat, window(3, pid: 20, "chat", beside.offsetBy(dx: 1500, dy: 0))]) == [], "on another display")
        #expect(hidden([chat, window(3, pid: 20, "chat", beside, .otherSpace)]) == [], "on another desktop")
        #expect(hidden([chat], inDrawers: [20]) == [], "in a drawer")
        #expect(hidden([chat], panels: [panel(3, pid: 20, CGRect(x: 0, y: 0, width: 200, height: 100), layer: 3)]) == [], "a floating panel")
        #expect(hidden([chat], panels: [panel(3, pid: 20, CGRect(x: 1100, y: 100, width: 200, height: 100))]) == [], "a dialog on its window")
        #expect(hidden([chat], panels: [panel(3, pid: 20, CGRect(x: 0, y: 0, width: 30, height: 24), layer: 25)]) == [20], "a menu bar item")
    }

    @Test func nothingIsHiddenWhenNoWindowCameBack() {
        #expect(hidden([window(2, pid: 20, "chat", beside)], placed: []) == [])
    }

    @Test func aTestHidesOnlyItsOwnApp() {
        #expect(hidden([window(2, pid: 20, "chat", beside), window(3, pid: 30, "test", beside)], only: "test") == [30])
    }
}
