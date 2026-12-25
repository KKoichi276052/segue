import CoreGraphics

/// Which apps a workspace switch hides: those that aren't in the workspace
/// and still show around it. Hiding takes all of an app's windows, so an app stays when that would
/// take one it shouldn't, and an app the workspace's windows cover stays because it isn't seen.
public enum OtherApps {
    /// How much of a window has to show: less is a sliver left by a terminal's whole character
    /// cells or by rounded corners.
    static let leastShowing = 0.05

    /// - Parameters:
    ///   - workspace: the workspace with the layout that was brought back.
    ///   - placed: the windows now in their places.
    ///   - windows: the open windows.
    ///   - onScreen: the Window Server's on-screen list, read now. It has panels and dialogs too,
    ///     which `windows` leaves out.
    ///   - inDrawers: apps with a window in a drawer.
    ///   - displays: every display's frame; `display` is the one the workspace is on.
    ///   - only: the one app that may be hidden, for tests.
    public static func toHide(around workspace: Workspace, placed: Set<WindowID>, windows: [WindowInfo], onScreen: [ServerWindow],
                              inDrawers: Set<Int32>, display: CGRect, among displays: [CGRect], only: String? = nil) -> Set<Int32> {
        let layout = onScreen.filter { placed.contains($0.id) }.map(\.bounds)
        guard !layout.isEmpty, let here = displays.firstIndex(of: display) else { return [] }
        let apps = Set(workspace.slots.map(\.bundleID))
        return Set(Dictionary(grouping: windows, by: \.pid).filter { pid, open in
            guard let bundleID = open[0].bundleID, !apps.contains(bundleID), only == nil || bundleID == only, !inDrawers.contains(pid),
                  !open.contains(where: { $0.kind == .otherSpace }) else { return false }
            let known = Set(open.map(\.id))
            let showing = onScreen.filter { StashBoard.counts($0, of: pid) }
            return showing.allSatisfy { known.contains($0.id) && DisplayPick.display(of: $0.bounds, among: displays) == here }
                && showing.contains { share(of: $0.bounds, on: display, around: layout) > leastShowing }
        }.keys)
    }

    /// The fraction of `frame` that shows on `display` with `layout` in front of it.
    private static func share(of frame: CGRect, on display: CGRect, around layout: [CGRect]) -> Double {
        let onDisplay = frame.intersection(display)
        let area = frame.width * frame.height
        guard area > 0, !onDisplay.isNull, let uncovered = Visibility.uncoveredFractions(layout + [onDisplay]).last else { return 0 }
        return uncovered * Double(onDisplay.width * onDisplay.height / area)
    }
}
