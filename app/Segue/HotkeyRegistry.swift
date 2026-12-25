import SegueCore
import SegueSystem

/// Owns Segue's global Carbon hotkeys: launcher, snap, snap-and-fill, move-to-display,
/// and stash edges. Centralizes registration, teardown, lookup, and status
/// reporting for Settings, the menu bar, and the tour.
@MainActor
final class HotkeyRegistry {
    let tap = HotkeyService()
    /// The global snap hotkeys, one per action.
    let snap: [(action: SnapAction, service: HotkeyService)] = SnapAction.allCases.map { ($0, HotkeyService()) }
    /// The move-to-display hotkeys: to the next display, then to the previous one.
    let display: [(backward: Bool, service: HotkeyService)] = [false, true].map { ($0, HotkeyService()) }
    /// ⇧ with a snap key: snap, then fill the room beside. One per part that leaves room.
    let snapFill: [(action: SnapAction, service: HotkeyService)] = SnapAction.allCases.filter(\.leavesRoom).map { ($0, HotkeyService()) }
    /// The stash hotkeys, one per edge.
    let stash: [(edge: StashEdge, service: HotkeyService)] = StashEdge.allCases.map { ($0, HotkeyService()) }
    /// Cached shared-key labels for launcher hints, updated whenever hotkeys are registered or cleared.
    private(set) var snapSharedKeys: String?
    private(set) var stashSharedKeys: String?

    struct Summary {
        var tap: HotkeySpec?
        var fill: HotkeySpec?
        var snap: [SnapAction: HotkeySpec] = [:]
        var display: [Bool: HotkeySpec] = [:]
        var stash: [StashEdge: HotkeySpec] = [:]
        var warnings: [String] = []
    }

    func registerAll(shiftSnapFills: Bool) {
        for (action, service) in snap {
            register(service, text: Settings.snapHotkeyText(action), keyName: Settings.snapHotkeyKey(action))
        }
        for (backward, service) in display {
            register(service, text: Settings.displayHotkeyText(backward: backward), keyName: Settings.displayHotkeyKey(backward: backward))
        }
        for (edge, service) in stash {
            register(service, text: Settings.stashHotkeyText(edge), keyName: Settings.stashHotkeyKey(edge))
        }
        registerSnapFillKeys(enabled: shiftSnapFills)
        if let spec = Settings.tapHotkey {
            tap.register(spec)
        } else if !Settings.tapHotkeyText.isEmpty {
            Log.keys.error("\(Settings.tapHotkeyKey, privacy: .public) “\(Settings.tapHotkeyText, privacy: .public)” isn't a valid hotkey")
        }
        updateSharedKeys()
    }

    func unregisterAll() {
        tap.unregister()
        for (_, service) in snap { service.unregister() }
        for (_, service) in snapFill { service.unregister() }
        for (_, service) in display { service.unregister() }
        for (_, service) in stash { service.unregister() }
        updateSharedKeys()
    }

    private func updateSharedKeys() {
        snapSharedKeys = Self.sharedKeys(snap.filter { $0.action == .left || $0.action == .right }.map(\.service))
        stashSharedKeys = Self.sharedKeys(stash.map(\.service))
    }

    /// The hotkey service behind a `defaults` key, for Settings › Keys.
    func service(forKey key: String) -> HotkeyService? {
        if key == Settings.tapHotkeyKey { return tap }
        if let match = snap.first(where: { Settings.snapHotkeyKey($0.action) == key }) { return match.service }
        if let match = display.first(where: { Settings.displayHotkeyKey(backward: $0.backward) == key }) { return match.service }
        return stash.first { Settings.stashHotkeyKey($0.edge) == key }?.service
    }

    /// Summarizes registered shortcuts and user-facing conflicts/invalid keys for the menu bar.
    /// Suppresses `.notRegistered` invalid-key warnings while keys are suspended for recording.
    func summary(inputEnabled: Bool, suspended: Bool) -> Summary {
        var result = Summary()
        let reportInvalid = inputEnabled && !suspended

        func inspect(_ service: HotkeyService, keyName: String, text: String) -> HotkeySpec? {
            switch service.status {
            case .registered(let spec):
                return spec
            case .failed(let spec, _):
                result.warnings.append(L("\(spec.description) is taken by another app. Choose another in Settings."))
                return nil
            case .notRegistered:
                if reportInvalid && !text.isEmpty {
                    result.warnings.append(L("\(keyName) “\(text)” isn't a valid hotkey"))
                }
                return nil
            }
        }

        result.tap = inspect(tap, keyName: Settings.tapHotkeyKey, text: Settings.tapHotkeyText)

        var fillTaken: [String] = []
        for (_, service) in snapFill {
            switch service.status {
            case .registered(let spec): if result.fill == nil { result.fill = spec }
            case .failed(let spec, _): fillTaken.append(spec.description)
            case .notRegistered: break
            }
        }
        if !fillTaken.isEmpty {
            let taken = fillTaken.joined(separator: localizedNameSeparator)
            result.warnings.append(L("\(taken) taken by another app. In Settings › Windows, change the snap shortcuts or turn off “Choose the next window after snapping”."))
        }
        for (action, service) in snap {
            if let spec = inspect(service, keyName: Settings.snapHotkeyKey(action), text: Settings.snapHotkeyText(action)) {
                result.snap[action] = spec
            }
        }
        for (backward, service) in display {
            if let spec = inspect(service, keyName: Settings.displayHotkeyKey(backward: backward),
                                  text: Settings.displayHotkeyText(backward: backward)) {
                result.display[backward] = spec
            }
        }
        for (edge, service) in stash {
            if let spec = inspect(service, keyName: Settings.stashHotkeyKey(edge), text: Settings.stashHotkeyText(edge)) {
                result.stash[edge] = spec
            }
        }
        return result
    }

    /// Registered keys that share their modifiers, as one keycap: "⌃⌘ HL". Nil when none are
    /// registered or their modifiers differ.
    static func sharedKeys(_ services: [HotkeyService]) -> String? {
        let specs = services.compactMap { service -> HotkeySpec? in
            if case .registered(let spec) = service.status { return spec }
            return nil
        }
        guard let first = specs.first, specs.allSatisfy({ $0.modifiers == first.modifiers }) else { return nil }
        let keys = specs.map { String($0.description.drop(while: { $0 != " " }).dropFirst()) }.joined()
        return HotkeySpec.symbols(first.modifiers) + " " + keys
    }

    private func register(_ service: HotkeyService, text: String, keyName: String) {
        if let spec = HotkeySpec.parse(text) {
            service.register(spec)
        } else if !text.isEmpty {
            Log.keys.error("\(keyName, privacy: .public) “\(text, privacy: .public)” isn't a valid hotkey")
        }
    }

    /// ⇧ with each snap key, unless that's one of Segue's other keys or turned off.
    private func registerSnapFillKeys(enabled: Bool) {
        guard enabled else { return }
        var snapSpecs: [SnapAction: HotkeySpec] = [:]
        for (action, _) in snap { snapSpecs[action] = HotkeySpec.parse(Settings.snapHotkeyText(action)) }
        let others = [Settings.tapHotkeyText]
            + [false, true].map { Settings.displayHotkeyText(backward: $0) }
            + StashEdge.allCases.map { Settings.stashHotkeyText($0) }
        let keys = SnapFillKeys.keys(snap: snapSpecs, taken: others.compactMap(HotkeySpec.parse))
        for (action, service) in snapFill {
            if let spec = keys[action] { service.register(spec) }
        }
    }
}
