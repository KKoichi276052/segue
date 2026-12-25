import Testing
@testable import SegueCore

@Suite struct DefaultHotkeysTests {
    let snap = Dictionary(uniqueKeysWithValues: SnapAction.allCases.map { ($0, HotkeySpec.parse($0.defaultHotkey)) })
    var others: [HotkeySpec?] {
        StashEdge.allCases.map { HotkeySpec.parse($0.defaultHotkey) }
            + [DefaultHotkeys.launcher, DefaultHotkeys.nextDisplay, DefaultHotkeys.previousDisplay].map(HotkeySpec.parse)
    }

    @Test func everyDefaultKeyParsesAndNoTwoAreTheSame() throws {
        var seen: [HotkeySpec] = []
        for spec in try Array(snap.values).map({ try #require($0) }) + others.map({ try #require($0) }) {
            #expect(!seen.contains(spec), "\(spec) is used twice")
            seen.append(spec)
        }
    }

    /// ⇧ with a snap key fills the space beside it, so ⇧ has to be free on each one.
    @Test func everySnapKeyThatLeavesRoomKeepsItsShiftKey() {
        let keys = SnapFillKeys.keys(snap: snap.compactMapValues(\.self), taken: others.compactMap(\.self))
        #expect(Set(keys.keys) == Set(SnapAction.allCases.filter(\.leavesRoom)))
    }

    /// ⌥⌘ takes Hide Others, the browsers' developer tools and the Dock; plain ⌘ is every app's.
    @Test func globalKeysStayOffTheModifiersMacAppsUse() {
        for spec in Array(snap.values) + others {
            guard let modifiers = spec?.modifiers else { continue }
            #expect(modifiers != [.command] && modifiers != [.command, .shift] && modifiers != [.command, .option])
        }
    }
}

/// Rules about every key someone can type during a hold, so a new key can't slip past them.
@Suite struct HoldKeyTests {
    static let typed = (0x21...0x7E).map { Character(UnicodeScalar($0)) }.filter { !$0.isUppercase }

    func workspaces() -> WorkspaceSwitcherState {
        var state = WorkspaceSwitcherState(showDelayMs: 0)
        state.navigationKeys = nil
        state.order = Array(1...9)
        _ = state.handle(.tab(backward: false), holdKeyDown: true)
        return state
    }

    /// Every key that does something during ⌘ Tab or ⌥ Tab is refused as a navigation key.
    @Test func aKeyAHoldUsesCantBeANavigationKey() {
        var used: Set<Character> = []
        for key in Self.typed {
            var windows = SwitcherState(showDelayMs: 0)
            windows.navigationKeys = nil
            _ = windows.updateWindows([1, 2, 3], focusedID: 1)
            _ = windows.handle(.tab(backward: false), holdKeyDown: true, from: .eventTap)
            if !windows.handle(.character(String(key)), holdKeyDown: true, from: .eventTap).effects.isEmpty { used.insert(key) }
            var workspaces = workspaces()
            if !workspaces.handle(.character(String(key)), holdKeyDown: true).effects.isEmpty { used.insert(key) }
        }
        #expect(used == NavigationKeys.reserved)
    }

    /// Only delete again deletes: any other key takes "Delete N?" back, also one that does nothing else.
    @Test func everyOtherKeyTakesBackTheDeleteQuestion() {
        for key in Self.typed {
            var state = workspaces()
            state.order = [2, 1, 4]
            _ = state.dismiss()
            _ = state.handle(.tab(backward: false), holdKeyDown: true)
            _ = state.handle(.delete, holdKeyDown: true)
            #expect(state.askingDelete == 1)
            _ = state.handle(.character(String(key)), holdKeyDown: true)
            #expect(state.askingDelete == nil, "\(key)")
        }
    }
}
