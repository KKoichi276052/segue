import ApplicationServices
import SegueCore

/// Reads an app's menus through Accessibility, for `NewWindowMenu`.
/// Call on the Accessibility thread.
public enum AppMenu {
    nonisolated(unsafe) private static let shortcutAttributes = [
        kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute, kAXEnabledAttribute,
    ] as [CFString]

    /// The app's New Window or New Private Window menu item, or nil when it has none. Looks
    /// in every menu but the Apple menu, and one submenu down.
    static func newWindowItem(pid: pid_t, isPrivate: Bool) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        guard let bar: AXUIElement = AX.attribute(app, kAXMenuBarAttribute),
              let tops: [AXUIElement] = AX.attribute(bar, kAXChildrenAttribute) else { return nil }
        var elements: [AXUIElement] = []
        var items: [NewWindowMenu.Item] = []
        func read(_ menuOwner: AXUIElement, parentTitle: String?, depth: Int) {
            guard let menu = (AX.attribute(menuOwner, kAXChildrenAttribute) as [AXUIElement]?)?.first,
                  let children: [AXUIElement] = AX.attribute(menu, kAXChildrenAttribute) else { return }
            for child in children {
                let title: String = AX.attribute(child, kAXTitleAttribute) ?? ""
                if title.isEmpty { continue } // separators
                if depth == 0 {
                    // An item with a submenu can't be pressed; its items can.
                    if (AX.attribute(child, kAXChildrenAttribute) as [AXUIElement]?)?.isEmpty == false {
                        read(child, parentTitle: title, depth: 1)
                        continue
                    }
                    guard NewWindowMenu.matchesTitle(title, parentTitle: nil, isPrivate: isPrivate) else { continue }
                } else {
                    // Skip shortcut, enabled, and submenu IPC calls for depth-1 items whose title can't match.
                    guard NewWindowMenu.matchesTitle(title, parentTitle: parentTitle, isPrivate: isPrivate),
                          (AX.attribute(child, kAXChildrenAttribute) as [AXUIElement]?)?.isEmpty != false
                    else { continue }
                }
                var values: CFArray?
                _ = AXUIElementCopyMultipleAttributeValues(child, shortcutAttributes as CFArray, AXCopyMultipleAttributeOptions(), &values)
                let list = values as? [Any] ?? []
                elements.append(child)
                items.append(.init(title: title, parentTitle: parentTitle,
                                   commandChar: list.count > 0 ? list[0] as? String : nil,
                                   commandModifiers: list.count > 1 ? list[1] as? Int : nil,
                                   isEnabled: list.count > 2 ? (list[2] as? Bool) ?? false : false))
            }
        }
        for top in tops.dropFirst() { read(top, parentTitle: nil, depth: 0) }
        return NewWindowMenu.pick(items, isPrivate: isPrivate).map { elements[$0] }
    }

    /// Presses the app's New Window or New Private Window item `count` times; false when it has
    /// none or pressing failed.
    @discardableResult
    public static func pressNewWindow(pid: pid_t, isPrivate: Bool, count: Int = 1) -> Bool {
        guard count > 0, let item = newWindowItem(pid: pid, isPrivate: isPrivate) else { return false }
        var pressed = false
        for _ in 0..<count {
            if AX.perform(item, kAXPressAction) == .success { pressed = true }
        }
        return pressed
    }
}
