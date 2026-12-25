import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import SegueCore

/// The hold-mode event tap. It sees key-down and modifier events system-wide,
/// turns them into `KeyInput`, and swallows only what the handler says to: in practice, keys
/// during a hold. There are two holds: ⌥ Tab for workspaces and ⌘ Tab for windows; the tap
/// sees ⌘ Tab before the macOS app switcher does, so swallowing it replaces that switcher
/// (checked 2026-11-02). Needs Device Control and Data Access (Accessibility).
///
/// The tap runs on the main run loop, so the handler must stay fast: macOS disables a tap
/// whose callback is slow, and it's re-enabled here when that happens.
@MainActor
public final class HoldMonitor {
    /// Returns whether to swallow the key.
    public var onKey: ((KeyInput, _ optionDown: Bool, _ commandDown: Bool) -> Bool)?
    public var onOptionReleased: (() -> Void)?
    public var onCommandReleased: (() -> Void)?
    /// When set, logs modifier changes and Tab, arrow, esc and return keys with their raw
    /// fields (keycode, flags, keyboard type, source), to diagnose key remappers such as
    /// kanata. Other keys are logged only as "other" during a hold, never with their code,
    /// so typing is never recorded.
    public var logsRawEvents = false
    /// Passes every event through (while Settings records a key).
    public var paused = false
    /// Whether the switcher currently wants all keys (during a hold), for the raw log.
    public var holding = false
    /// Whether to decode characters (for search). Off while the switcher is hidden, so
    /// ordinary typing costs only a key-code check.
    public var wantsCharacters = false
    /// The tap-mode hotkey, recognized here during a hold (the tap swallows keys before the
    /// hotkey could fire).
    public var tapHotkey: HotkeySpec?
    /// During a ⌘ Tab hold every key comes with ⌘, so ⌘ letters count as letters (W closes,
    /// Q quits, R restarts). The hold swallows them, so no app sees ⌘ W or ⌘ Q.
    public var commandHold = false

    public var isInstalled: Bool { eventTap.isInstalled }
    public private(set) var disabledCount = 0

    private let eventTap = EventTap()
    /// Sees ⌘ go up once it's on its way to the app in front, after every other tap.
    private let releaseTap = EventTap()
    private var afterRelease: DispatchWorkItem?
    private var optionDown = false
    private var commandDown = false
    /// The last key swallowed. Held past the end of a hold (Z closes it with ⌥ still down), its
    /// repeats would type in the app in front.
    private var swallowedKey: Int?

    public init() {}

    /// Creates the tap. Returns false without Device Control and Data Access.
    @discardableResult
    public func install() -> Bool {
        guard !eventTap.isInstalled else { return true }
        let mask = CGEventMask((1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue))
        guard eventTap.install(place: .headInsertEventTap, options: .defaultTap, mask: mask,
                               onEvent: { [weak self] type, event in self?.handle(type: type, event: event) ?? false })
        else {
            Log.keys.error("event tap could not be created (needs Device Control and Data Access)")
            return false
        }
        Log.keys.info("event tap created")
        releaseTap.install(at: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                           mask: CGEventMask(1 << CGEventType.flagsChanged.rawValue)) { [weak self] type, event in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                self?.releaseTap.reenable()
            } else if !event.flags.contains(.maskCommand) {
                self?.runAfterRelease()
            }
            return false
        }
        return true
    }

    /// Runs `body` once ⌘ going up has gone to the app in front, which takes 1–9 ms. Bringing
    /// another app forward sooner can take the event from it, and it would think ⌘ is still down.
    /// Without word of the release, runs it after 30 ms.
    public func afterCommandRelease(_ body: @escaping @MainActor @Sendable () -> Void) {
        runAfterRelease()   // an earlier switch still waiting goes first
        let work = DispatchWorkItem { MainActor.assumeIsolated(body) }
        afterRelease = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, afterRelease === work else { return }
            Log.keys.info("⌘ up not seen on its way to the app in front; switching anyway")
            runAfterRelease()
        }
    }

    private func runAfterRelease() {
        let work = afterRelease
        afterRelease = nil
        work?.perform()
    }

    /// Re-enables the tap if macOS turned it off without telling us (after sleep, for
    /// example). Returns whether it was off.
    @discardableResult
    public func ensureEnabled() -> Bool {
        releaseTap.ensureEnabled()
        guard eventTap.ensureEnabled() else { return false }
        disabledCount += 1
        Log.keys.error("event tap was off; re-enabled")
        resyncOption()
        return true
    }

    /// Whether ⌥ is down right now, from the session's combined state rather than the events
    /// this tap happened to see.
    public static var optionIsDown: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
    }

    /// Whether ⌘ is down right now, as `optionIsDown`.
    public static var commandIsDown: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
    }

    /// While the tap was off it may have missed ⌥ or ⌘ being released; catch up.
    func resyncOption() {
        if optionDown && !Self.optionIsDown {
            optionDown = false
            Log.keys.info("⌥ was released while the tap was off")
            onOptionReleased?()
        }
        if commandDown && !Self.commandIsDown {
            commandDown = false
            Log.keys.info("⌘ was released while the tap was off")
            onCommandReleased?()
        }
    }

    public func uninstall() {
        eventTap.uninstall()
        releaseTap.uninstall()
    }

    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            disabledCount += 1
            let byTimeout = type == .tapDisabledByTimeout
            if byTimeout || (isInstalled && AXIsProcessTrusted()) {
                eventTap.reenable()
                Log.keys.error("event tap disabled (\(byTimeout ? "timeout" : "user input", privacy: .public)); re-enabled")
            } else {
                Log.keys.error("event tap disabled (user input); left off")
            }
            resyncOption()
            return false
        }
        let flags = event.flags
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if logsRawEvents { logRaw(type: type, keyCode: keyCode, event: event) }

        let option = flags.contains(.maskAlternate)
        let command = flags.contains(.maskCommand)
        if paused {
            // Track modifier state silently while recording a key so resuming doesn't see a stale hold.
            if type == .flagsChanged || type == .keyDown {
                optionDown = option
                commandDown = command
            }
            return false
        }

        if type == .flagsChanged {
            let (optionWas, commandWas) = (optionDown, commandDown)
            optionDown = option
            commandDown = command
            if optionWas && !option { onOptionReleased?() }
            if commandWas && !command { onCommandReleased?() }
            return false
        }
        guard type == .keyDown else { return false }
        // A key-down without ⌥ or ⌘ while it was down: the release was missed or a remapper
        // posted a key with its own flags. Treat it as the release, so a hold can never get stuck.
        if optionDown && !option {
            optionDown = false
            onOptionReleased?()
        }
        if commandDown && !command {
            commandDown = false
            onCommandReleased?()
        }
        optionDown = option
        commandDown = command
        // Fast path while no hold is active: only Tab (with ⌘ or ⌥) can start a hold or step
        // an open launcher; ordinary typing doesn't need to enter the switcher coordinator.
        if !holding && !wantsCharacters && keyCode != kVK_Tab {
            if keyCode == swallowedKey, event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return true }
            swallowedKey = nil
            return false
        }
        let input = Self.input(keyCode: keyCode, flags: flags, event: event, tapHotkey: tapHotkey, decodeCharacters: wantsCharacters,
                               commandHold: commandHold)
        let swallow = onKey?(input, option, command) ?? false
        swallowedKey = swallow ? keyCode : nil
        return swallow
    }

    static func input(keyCode: Int, flags: CGEventFlags, event: CGEvent, tapHotkey: HotkeySpec?, decodeCharacters: Bool,
                      commandHold: Bool = false) -> KeyInput {
        // ⌘ is the hold key during a ⌘ Tab hold, so it doesn't make a key a shortcut there.
        let command = flags.contains(.maskCommand) && !commandHold
        if let tapHotkey, UInt32(keyCode) == tapHotkey.keyCode, EventTap.modifiers(flags) == tapHotkey.modifiers { return .tapHotkey }
        switch keyCode {
        case kVK_Tab:
            // ⌥ Tab and ⌘ Tab are the two holds. ⌃ Tab (tabs in apps) and ⌘ ⌥ Tab aren't ours.
            if flags.contains(.maskControl) || (flags.contains(.maskCommand) && flags.contains(.maskAlternate)) { return .other }
            return .tab(backward: flags.contains(.maskShift))
        case kVK_LeftArrow: return .arrow(.left)
        case kVK_RightArrow: return .arrow(.right)
        case kVK_UpArrow: return .arrow(.up)
        case kVK_DownArrow: return .arrow(.down)
        case kVK_Escape: return .escape
        case kVK_Return, kVK_ANSI_KeypadEnter: return .enter
        case kVK_Space: return .other
        case kVK_Delete, kVK_ForwardDelete:
            return command || flags.contains(.maskControl) ? .other : .delete
        default:
            return characterInput(flags: flags, event: event, command: command, decodeCharacters: decodeCharacters)
        }
    }

    private static func characterInput(flags: CGEventFlags, event: CGEvent, command: Bool, decodeCharacters: Bool) -> KeyInput {
        if command || flags.contains(.maskControl) || !decodeCharacters { return .other }
        // charactersIgnoringModifiers drops ⌥'s effect (⌥ A → "a") but keeps Shift.
        guard let text = NSEvent(cgEvent: event)?.charactersIgnoringModifiers, let scalar = text.unicodeScalars.first,
              text.unicodeScalars.count == 1, !CharacterSet.controlCharacters.contains(scalar),
              !(0xF700...0xF8FF).contains(scalar.value) // function keys
        else { return .other }
        return .character(text)
    }

    private func logRaw(type: CGEventType, keyCode: Int, event: CGEvent) {
        let navigation: Set<Int> = [kVK_Tab, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Escape, kVK_Return]
        let fields = "flags 0x\(String(event.flags.rawValue, radix: 16)) kbType \(event.getIntegerValueField(.keyboardEventKeyboardType)) "
            + "sourceState \(event.getIntegerValueField(.eventSourceStateID)) sourcePID \(event.getIntegerValueField(.eventSourceUnixProcessID)) "
            + "repeat \(event.getIntegerValueField(.keyboardEventAutorepeat)) t \(event.timestamp)"
        if type == .flagsChanged {
            Log.keys.info("raw flagsChanged key \(keyCode) \(fields, privacy: .public)")
        } else if navigation.contains(keyCode) {
            Log.keys.info("raw keyDown key \(keyCode) \(fields, privacy: .public)")
        } else if holding {
            Log.keys.info("raw keyDown other (during hold) \(fields, privacy: .public)")
        }
    }
}
