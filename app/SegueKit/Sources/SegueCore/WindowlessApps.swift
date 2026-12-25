import Foundation

/// The apps the launcher's Quit Apps With No Windows row quits: running
/// apps with no window Segue counts, the same windows the switcher lists, on any desktop,
/// minimized or hidden.
/// The row asks first, because an app with no window may still be working.
public enum WindowlessApps {
    /// Never quit this way: Finder opens again when quit, and is where the desktop lives.
    public static let kept: Set<String> = ["com.apple.finder"]

    /// - Parameters:
    ///   - apps: the running apps that can own windows, as `AppRecord.running()` lists them.
    ///   - windows: the windows Segue lists (`WindowInventory`).
    ///   - onScreen: the Window Server's on-screen windows. A user-sized one keeps its app,
    ///     even when the inventory hasn't listed it yet (a window that just opened).
    ///   - ownPID: Segue's own process, never quit.
    /// - Returns: the apps to quit, by name.
    public static func find(apps: [AppRecord], windows: [WindowInfo], onScreen: [ServerWindow], ownPID: Int32) -> [AppRecord] {
        var withWindows = Set(windows.map(\.pid))
        for s in onScreen where s.isOnScreen && s.layer == 0 && s.alpha > 0
            && s.bounds.width >= WindowMerger.minimumSide && s.bounds.height >= WindowMerger.minimumSide {
            withWindows.insert(s.pid)
        }
        return apps
            .filter { $0.pid != ownPID && !withWindows.contains($0.pid) && !($0.bundleID.map(kept.contains) ?? false) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
