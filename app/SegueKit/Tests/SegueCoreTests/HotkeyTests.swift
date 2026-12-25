import Testing
@testable import SegueCore

@Suite struct HotkeyTests {
    @Test func parses() {
        #expect(HotkeySpec.parse("option+space") == .defaultTap)
        #expect(HotkeySpec.parse("ctrl+opt+S") == HotkeySpec(keyCode: 1, modifiers: [.control, .option]))
        #expect(HotkeySpec.parse("cmd + shift + f5") == HotkeySpec(keyCode: 96, modifiers: [.command, .shift]))
    }

    @Test func rejects() {
        #expect(HotkeySpec.parse("space") == nil, "needs a modifier")
        #expect(HotkeySpec.parse("hyper+space") == nil)
        #expect(HotkeySpec.parse("option+nope") == nil)
    }

    @Test func describes() {
        #expect(HotkeySpec.defaultTap.description == "⌥ Space")
        #expect(HotkeySpec.parse("ctrl+option+left")?.description == "⌃⌥ ←")
        #expect(HotkeySpec.parse("ctrl+option+enter")?.description == "⌃⌥ Return")
        #expect(HotkeySpec.parse("ctrl+option+[")?.description == "⌃⌥ [")
        #expect(HotkeySpec.parse("ctrl+option+]")?.description == "⌃⌥ ]")
        #expect(HotkeySpec.parse("ctrl+option+\\")?.description == "⌃⌥ \\")
    }

    @Test func parsesArrows() {
        #expect(HotkeySpec.parse("ctrl+option+right") == HotkeySpec(keyCode: 124, modifiers: [.control, .option]))
        #expect(HotkeySpec.parse("ctrl+option+return") == HotkeySpec.parse("ctrl+option+enter"))
    }
}

@Suite struct ShowTimingsTests {
    @Test func summary() {
        var t = ShowTimings()
        t.record(.tap, ms: 50, first: true)
        t.record(.tap, ms: 12, first: false)
        t.record(.tap, ms: 13, first: false)
        let text = t.summary()
        #expect(text.contains("⌥ Space: n=3"))
        #expect(text.contains("PASS"))
        #expect(text.contains("first shows (launch or display change): 50.0 ms"))
        #expect(text.contains("hold: no samples"))
    }
}

@Suite struct HotkeyTextTests {
    @Test func textRoundTrips() {
        for text in ["ctrl+option+left", "option+space", "ctrl+option+command+up", "ctrl+option+return", "command+shift+grave", "ctrl+f5", "option+s"] {
            let spec = HotkeySpec.parse(text)
            #expect(spec?.text.flatMap(HotkeySpec.parse) == spec, "\(text)")
        }
        #expect(HotkeySpec.parse("opt+enter")?.text == "option+return")
        #expect(HotkeySpec(keyCode: 999, modifiers: [.control]).text == nil)
    }

    @Test func modifiersText() {
        #expect(HotkeySpec.modifiersText([.option, .control]) == "ctrl+option")
        #expect(HotkeySpec.modifiersText([.shift, .command, .control, .option]) == "ctrl+option+shift+command")
        #expect(HotkeySpec.modifiersText([]) == nil)
        #expect(HotkeySpec.parseModifiers(HotkeySpec.modifiersText([.control, .option, .shift])!) == [.control, .option, .shift])
    }
}
