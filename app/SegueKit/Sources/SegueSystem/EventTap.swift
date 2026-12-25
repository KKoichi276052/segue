import CoreGraphics
import Foundation
import SegueCore

/// A `CGEvent` tap on the main run loop, owning its `CFMachPort` and `CFRunLoopSource`
/// without a static retain cycle. Shared by `HoldMonitor` and `WindowMover`.
@MainActor
final class EventTap {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var onEvent: ((CGEventType, CGEvent) -> Bool)?

    var isInstalled: Bool { tap != nil }

    @discardableResult
    func install(at location: CGEventTapLocation = .cgSessionEventTap, place: CGEventTapPlacement,
                 options: CGEventTapOptions, mask: CGEventMask, onEvent: @escaping (CGEventType, CGEvent) -> Bool) -> Bool {
        guard tap == nil else { return true }
        self.onEvent = onEvent
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: location, place: place, options: options, eventsOfInterest: mask,
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                let swallow = MainActor.assumeIsolated {
                    Unmanaged<EventTap>.fromOpaque(info).takeUnretainedValue().dispatch(type: type, event: event)
                }
                return swallow ? nil : Unmanaged.passUnretained(event)
            }, userInfo: refcon)
        else {
            self.onEvent = nil
            return false
        }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Re-enables the tap when it was disabled by macOS.
    func reenable() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// Re-enables the tap if macOS turned it off without notifying us. Returns whether it was off.
    @discardableResult
    func ensureEnabled() -> Bool {
        guard let tap, !CGEvent.tapIsEnabled(tap: tap) else { return false }
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func uninstall() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        onEvent = nil
    }

    isolated deinit {
        uninstall()
    }

    private func dispatch(type: CGEventType, event: CGEvent) -> Bool {
        onEvent?(type, event) ?? false
    }

    static func modifiers(_ flags: CGEventFlags) -> Set<HotkeySpec.Modifier> {
        var set: Set<HotkeySpec.Modifier> = []
        if flags.contains(.maskControl) { set.insert(.control) }
        if flags.contains(.maskAlternate) { set.insert(.option) }
        if flags.contains(.maskShift) { set.insert(.shift) }
        if flags.contains(.maskCommand) { set.insert(.command) }
        return set
    }
}
