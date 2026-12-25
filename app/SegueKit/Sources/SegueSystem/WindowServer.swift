import AppKit
import CoreGraphics
import SegueCore

public enum WindowServer {
    /// Every window, including off-screen ones (minimized, hidden apps, other Spaces), or with
    /// `onScreenOnly` just the ones on screen. Only the on-screen list is in stacking order,
    /// front to back; the full list isn't (checked 2026-11-02 on macOS 27). Titles of other
    /// apps' windows need Screen Recording.
    public static func list(onScreenOnly: Bool = false) -> [ServerWindow] {
        let options: CGWindowListOption = [onScreenOnly ? .optionOnScreenOnly : .optionAll, .excludeDesktopElements]
        guard let array = CGWindowListCopyWindowInfo(options, kCGNullWindowID) else { return [] }
        let count = CFArrayGetCount(array)
        var result: [ServerWindow] = []
        result.reserveCapacity(count)

        let keyNumber = Unmanaged.passUnretained(kCGWindowNumber).toOpaque()
        let keyPID = Unmanaged.passUnretained(kCGWindowOwnerPID).toOpaque()
        let keyBounds = Unmanaged.passUnretained(kCGWindowBounds).toOpaque()
        let keyOwner = Unmanaged.passUnretained(kCGWindowOwnerName).toOpaque()
        let keyName = Unmanaged.passUnretained(kCGWindowName).toOpaque()
        let keyOnScreen = Unmanaged.passUnretained(kCGWindowIsOnscreen).toOpaque()
        let keyLayer = Unmanaged.passUnretained(kCGWindowLayer).toOpaque()
        let keyAlpha = Unmanaged.passUnretained(kCGWindowAlpha).toOpaque()
        let numberType = CFNumberGetTypeID()
        let stringType = CFStringGetTypeID()
        let boolType = CFBooleanGetTypeID()
        let dictType = CFDictionaryGetTypeID()

        for i in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(array, i) else { continue }
            let dict = unsafeBitCast(raw, to: CFDictionary.self)

            var id64: Int64 = 0
            guard let idPtr = CFDictionaryGetValue(dict, keyNumber),
                  CFGetTypeID(unsafeBitCast(idPtr, to: CFTypeRef.self)) == numberType,
                  CFNumberGetValue(unsafeBitCast(idPtr, to: CFNumber.self), .sInt64Type, &id64),
                  id64 >= 0, id64 <= Int64(UInt32.max)
            else { continue }

            var pid: pid_t = 0
            guard let pidPtr = CFDictionaryGetValue(dict, keyPID),
                  CFGetTypeID(unsafeBitCast(pidPtr, to: CFTypeRef.self)) == numberType,
                  CFNumberGetValue(unsafeBitCast(pidPtr, to: CFNumber.self), .sInt32Type, &pid)
            else { continue }

            var bounds = CGRect.zero
            guard let boundsPtr = CFDictionaryGetValue(dict, keyBounds),
                  CFGetTypeID(unsafeBitCast(boundsPtr, to: CFTypeRef.self)) == dictType,
                  CGRectMakeWithDictionaryRepresentation(unsafeBitCast(boundsPtr, to: CFDictionary.self), &bounds)
            else { continue }

            let ownerName: String
            if let ownerPtr = CFDictionaryGetValue(dict, keyOwner),
               CFGetTypeID(unsafeBitCast(ownerPtr, to: CFTypeRef.self)) == stringType {
                ownerName = unsafeBitCast(ownerPtr, to: CFString.self) as String
            } else {
                ownerName = "?"
            }

            let title: String?
            if let namePtr = CFDictionaryGetValue(dict, keyName),
               CFGetTypeID(unsafeBitCast(namePtr, to: CFTypeRef.self)) == stringType {
                title = unsafeBitCast(namePtr, to: CFString.self) as String
            } else {
                title = nil
            }

            let isOnScreen: Bool
            if let onPtr = CFDictionaryGetValue(dict, keyOnScreen) {
                let typeID = CFGetTypeID(unsafeBitCast(onPtr, to: CFTypeRef.self))
                if typeID == boolType {
                    isOnScreen = CFBooleanGetValue(unsafeBitCast(onPtr, to: CFBoolean.self))
                } else if typeID == numberType {
                    var n: Int32 = 0
                    isOnScreen = CFNumberGetValue(unsafeBitCast(onPtr, to: CFNumber.self), .sInt32Type, &n) && n != 0
                } else {
                    isOnScreen = false
                }
            } else {
                isOnScreen = false
            }

            var layer: Int32 = 0
            if let layerPtr = CFDictionaryGetValue(dict, keyLayer),
               CFGetTypeID(unsafeBitCast(layerPtr, to: CFTypeRef.self)) == numberType {
                _ = CFNumberGetValue(unsafeBitCast(layerPtr, to: CFNumber.self), .sInt32Type, &layer)
            }

            var alpha = 1.0
            if let alphaPtr = CFDictionaryGetValue(dict, keyAlpha),
               CFGetTypeID(unsafeBitCast(alphaPtr, to: CFTypeRef.self)) == numberType {
                _ = CFNumberGetValue(unsafeBitCast(alphaPtr, to: CFNumber.self), .float64Type, &alpha)
            }

            result.append(ServerWindow(
                id: CGWindowID(id64), pid: pid,
                ownerName: ownerName, title: title, bounds: bounds,
                isOnScreen: isOnScreen, layer: Int(layer), alpha: alpha
            ))
        }
        return result
    }
}

extension AppRecord {
    /// Running apps that can own user windows. Call on the main thread.
    @MainActor
    public static func running() -> [AppRecord] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .map { AppRecord(pid: $0.processIdentifier, name: $0.localizedName ?? $0.bundleIdentifier ?? "?",
                             bundleID: $0.bundleIdentifier, isHidden: $0.isHidden) }
    }
}
