import Carbon.HIToolbox
import QuartzCore
import SegueCore

/// One global hotkey through Carbon `RegisterEventHotKey`. Needs no permission. Each instance is one hotkey; one
/// handler serves them all, told apart by their IDs.
///
/// Registration only fails when another app registered the same keys this way; apps that
/// catch keys with event taps can't be detected.
@MainActor
public final class HotkeyService {
    public enum Status: Equatable {
        case notRegistered
        case registered(HotkeySpec)
        /// Another app holds it, or the keys are invalid.
        case failed(HotkeySpec, OSStatus)
    }

    /// Called with the key event's time (`CACurrentMediaTime` base) when the hotkey is pressed.
    public var onPress: ((CFTimeInterval) -> Void)?
    public private(set) var status: Status = .notRegistered

    private final class WeakRef {
        weak var value: HotkeyService?
        init(_ value: HotkeyService) { self.value = value }
    }

    private var ref: EventHotKeyRef?
    private let id: UInt32
    private static let signature: OSType = 0x5347_5545
    private static var services: [UInt32: WeakRef] = [:]
    private static var nextID: UInt32 = 1
    private static var handlerInstalled = false

    public init() {
        id = Self.nextID
        Self.nextID += 1
    }

    isolated deinit {
        unregister()
    }

    @discardableResult
    public func register(_ spec: HotkeySpec) -> Status {
        unregister()
        Self.services[id] = WeakRef(self)
        Self.installHandler()
        var carbon: UInt32 = 0
        if spec.modifiers.contains(.control) { carbon |= UInt32(controlKey) }
        if spec.modifiers.contains(.option) { carbon |= UInt32(optionKey) }
        if spec.modifiers.contains(.shift) { carbon |= UInt32(shiftKey) }
        if spec.modifiers.contains(.command) { carbon |= UInt32(cmdKey) }
        let result = RegisterEventHotKey(spec.keyCode, carbon, EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        if result != noErr { Self.services[id] = nil }
        status = result == noErr ? .registered(spec) : .failed(spec, result)
        if result == noErr {
            Log.keys.info("hotkey \(spec.description, privacy: .public) registered")
        } else {
            Log.keys.error("hotkey \(spec.description, privacy: .public) failed to register (\(result)); another app may own it")
        }
        return status
    }

    public func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        Self.services[id] = nil
        status = .notRegistered
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            let time = GetEventTime(event)
            var hotKeyID = EventHotKeyID()
            let found = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                          MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard found == noErr, hotKeyID.signature == HotkeyService.signature else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { HotkeyService.services[hotKeyID.id]?.value?.onPress?(time) }
            return noErr
        }, 1, &spec, nil, nil)
        if installed == noErr {
            handlerInstalled = true
        } else {
            Log.keys.error("hotkey event handler failed to install (\(installed))")
        }
    }
}
