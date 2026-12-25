/// The keys Segue starts with, as `HotkeySpec.parse` reads them. In SegueCore so the tests can
/// hold them to being distinct; the app's `Settings` reads what the user changed over them.
/// ⌥⌘ was turned down for the letters: it takes Hide Others (H), browsers' developer tools
/// (I, J, U) and the Dock (D).
public enum DefaultHotkeys {
    public static let launcher = "option+space"
    public static let nextDisplay = "ctrl+command+period"
    public static let previousDisplay = "ctrl+command+comma"
}

extension SnapAction {
    /// The right hand stays on the home row: H and L for the halves on either side of the
    /// U I / J K quarters (owner 2026-12-08).
    public var defaultHotkey: String {
        switch self {
        case .left: "ctrl+command+h"
        case .right: "ctrl+command+l"
        case .full: "ctrl+command+return"
        case .topLeft: "ctrl+command+u"
        case .topRight: "ctrl+command+i"
        case .bottomLeft: "ctrl+command+j"
        case .bottomRight: "ctrl+command+k"
        }
    }
}

extension StashEdge {
    /// H J K L for ← ↓ ↑ →, as in vim and the switchers, on the home row (owner 2026-12-08).
    public var defaultHotkey: String {
        switch self {
        case .left: "ctrl+option+h"
        case .bottom: "ctrl+option+j"
        case .top: "ctrl+option+k"
        case .right: "ctrl+option+l"
        }
    }
}
