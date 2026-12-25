/// What opens by itself when Segue launches. Onboarding is the tour: its setup card asks for
/// control and previews, and a paused tour picks up where it was. The setup window is the
/// keyboard route, and where a single missing permission is asked for once the tour is over.
public enum LaunchScreen: Equatable, Sendable {
    case nothing, tour, setupWindow

    /// How many launches in a row open a paused tour that nobody touches before they stop.
    public static let unattendedTourLaunches = 3

    /// - Parameters:
    ///   - usesTour: false with `--no-input`, VoiceOver, Switch Control or Full Keyboard Access.
    ///   - control: the Accessibility permission is on.
    ///   - setupPending: a permission is still off and hasn't been turned down.
    ///   - setupReady: back from the relaunch Screen Recording needed, so say it's ready.
    public static func choose(usesTour: Bool, control: Bool, setupPending: Bool, setupReady: Bool,
                              tourPaused: Bool, tourSeen: Bool, unattendedLaunches: Int) -> LaunchScreen {
        guard usesTour else { return setupPending || setupReady ? .setupWindow : .nothing }
        if !control { return .tour }
        // Left part way: back where it was, unless it's been ignored a few launches running.
        // A replay of a tour already seen waits in the menu instead.
        if tourPaused && !tourSeen { return unattendedLaunches < unattendedTourLaunches ? .tour : .nothing }
        // Control already on (kept from an earlier install), the tour not yet taken.
        if setupPending { return tourSeen ? .setupWindow : .tour }
        return setupReady ? .setupWindow : .nothing
    }
}
