import CoreGraphics

/// What became of a workspace's windows when it was brought back, and the pill that says so.
public struct RestoreOutcome: Equatable, Sendable {
    public enum Result: Equatable, Sendable {
        case placed
        /// Its window is on another desktop, and was left there.
        case elsewhere
        /// Its app has no window for it.
        case missing
        /// Its window is in full screen, where it can't be moved.
        case fullScreen
        /// Its window didn't answer.
        case inaccessible
        /// Its window didn't take the place or size it was asked to.
        case failed
        /// Several windows could be it, and none was chosen.
        case notChosen

        /// What a window at `frame` (nil when it can't be read) makes of being sent to `target`,
        /// the frame after `LayoutFit`, which already allows for a minimum size. A terminal
        /// rounds its size to whole character cells, so that can be a line off.
        public static func landing(_ frame: CGRect?, at target: CGRect) -> Result {
            guard let frame else { return .inaccessible }
            let place: CGFloat = 12, size: CGFloat = 32
            return abs(frame.minX - target.minX) <= place && abs(frame.minY - target.minY) <= place
                && abs(frame.width - target.width) <= size && abs(frame.height - target.height) <= size ? .placed : .failed
        }
    }

    public struct Slot: Equatable, Sendable {
        public var appName: String
        public var result: Result

        public init(appName: String, result: Result) {
            self.appName = appName
            self.result = result
        }
    }

    public var number: Int
    public var slots: [Slot]
    /// The display the layout was saved on (empty when unknown), when it was fitted to another.
    public var fittedFrom: String?

    /// `results` by slot; a slot without one has no window.
    public init(_ workspace: Workspace, results: [Int: Result], fittedFrom: String? = nil) {
        number = workspace.number
        slots = workspace.slots.enumerated().map { i, slot in Slot(appName: slot.appName, result: results[i] ?? .missing) }
        self.fittedFrom = fittedFrom
    }

    /// Every window is back in its place.
    public var isComplete: Bool { !slots.isEmpty && slots.allSatisfy { $0.result == .placed } }

    /// Something went wrong, rather than a window being left where it is on purpose.
    public var isFailure: Bool { slots.contains { ![.placed, .elsewhere, .notChosen].contains($0.result) } }

    /// The apps of the slots with one of `results`, each once.
    public func apps(_ results: Result...) -> [String] {
        Set(slots.filter { results.contains($0.result) }.map(\.appName)).sorted()
    }

    /// The pill's text: the windows that aren't back and the keys to try again, with `order` the
    /// workspaces most recently used first. Nil when there's nothing to say.
    public func text(order: [Int]) -> String? {
        func note(_ apps: [String], _ text: (String) -> String) -> String? {
            apps.isEmpty ? nil : text(apps.joined(separator: localizedNameSeparator))
        }
        var notes = [
            note(apps(.elsewhere)) { L("\($0) on another desktop") },
            note(apps(.missing)) { L("no window for \($0)") },
            note(apps(.fullScreen)) { L("\($0) in full screen") },
            note(apps(.inaccessible, .failed)) { L("couldn't place \($0)") },
            note(apps(.notChosen)) { L("no window chosen for \($0)") },
        ].compactMap { $0 }
        if isComplete {
            // Arranged on another display: say so, and how to keep an arrangement for this one.
            // Not with windows missing, when S would save the layout without them.
            guard let fittedFrom else { return nil }
            notes.append(L("fitted from \(fittedFrom.isEmpty ? L("another display") : fittedFrom) · S on its card saves this display's layout"))
        } else if let retry = Self.retry(number, order: order) {
            notes.append(retry)
        }
        return L("Workspace \(number): \(notes.joined(separator: L("; ")))")
    }

    /// While workspace `current` is still being brought back and another was asked for.
    public static func busyText(_ current: Int, declined: Int?) -> String {
        guard let declined, declined != current else { return L("Still bringing back workspace \(current)…") }
        return L("Still bringing back workspace \(current)… Choose \(declined) again after that")
    }

    /// Once that's done: the one asked for meanwhile, and the keys for it.
    public static func declinedText(_ number: Int, order: [Int]) -> String? {
        retry(number, order: order).map { L("Workspace \(number): \([L("not brought back"), $0].joined(separator: L("; ")))") }
    }

    /// The keys that bring `number` back again (`WorkspaceSwitcherState`): the first ⌥ Tab goes
    /// to the workspace used before the last one, or to the only one there is.
    static func retry(_ number: Int, order: [Int]) -> String? {
        switch order.firstIndex(of: number) {
        case nil: nil
        case 0 where order.count > 1: L("retry with ⌥ Tab, then ←")
        case 0, 1: L("retry with ⌥ Tab")
        default: L("retry by choosing it with ⌥ Tab")
        }
    }
}
