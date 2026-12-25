import Testing
@testable import SegueCore

@Suite struct SnapFillKeysTests {
    func spec(_ text: String) -> HotkeySpec { HotkeySpec.parse(text)! }

    var defaults: [SnapAction: HotkeySpec] {
        [.left: spec("ctrl+option+left"), .right: spec("ctrl+option+right"), .full: spec("ctrl+option+return"),
         .topLeft: spec("ctrl+option+u"), .topRight: spec("ctrl+option+i"),
         .bottomLeft: spec("ctrl+option+j"), .bottomRight: spec("ctrl+option+k")]
    }

    @Test func shiftOnEveryPartButTheWholeDisplay() {
        let keys = SnapFillKeys.keys(snap: defaults, taken: [])
        #expect(keys.count == 6)
        #expect(keys[.full] == nil, "the whole display leaves no room beside it")
        #expect(keys[.left] == spec("ctrl+option+shift+left"))
        #expect(keys[.bottomRight] == spec("ctrl+option+shift+k"))
    }

    @Test func aSnapKeyThatsOffOrHasShiftGetsNone() {
        var snap = defaults
        snap[.left] = nil
        snap[.right] = spec("ctrl+shift+right")
        let keys = SnapFillKeys.keys(snap: snap, taken: [])
        #expect(keys[.left] == nil)
        #expect(keys[.right] == nil)
        #expect(keys[.topLeft] == spec("ctrl+option+shift+u"))
    }

    @Test func segueKeysAndOtherSnapKeysAreLeftAlone() {
        var snap = defaults
        snap[.topRight] = spec("ctrl+option+d")
        snap[.full] = spec("ctrl+option+shift+u")
        let keys = SnapFillKeys.keys(snap: snap, taken: [spec("ctrl+option+shift+d")])
        #expect(keys[.topRight] == nil, "⌃⌥ ⇧ D moves to the previous display")
        #expect(keys[.topLeft] == nil, "⌃⌥ ⇧ U is a snap key itself")
        #expect(keys.count == 4)
    }

    @Test func twoSnapKeysOnOneKeyGiveOneShiftKey() {
        var snap = defaults
        snap[.right] = spec("ctrl+option+left")
        let keys = SnapFillKeys.keys(snap: snap, taken: [])
        #expect(keys[.left] == spec("ctrl+option+shift+left"))
        #expect(keys[.right] == nil)
    }
}
