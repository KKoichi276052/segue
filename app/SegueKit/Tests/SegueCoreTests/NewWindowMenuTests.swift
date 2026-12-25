import Testing
@testable import SegueCore

/// Finding New Window and New Private Window in an app's menus.
@Suite struct NewWindowMenuTests {
    typealias Item = NewWindowMenu.Item

    let chrome: [Item] = [
        .init(title: "New Tab", commandChar: "T", commandModifiers: 0),
        .init(title: "New Window", commandChar: "N", commandModifiers: 0),
        .init(title: "New Incognito Window", commandChar: "N", commandModifiers: 1),
        .init(title: "Merge All Windows"),
    ]

    @Test func browsersHaveBoth() {
        #expect(NewWindowMenu.pick(chrome, isPrivate: false) == 1)
        #expect(NewWindowMenu.pick(chrome, isPrivate: true) == 2)
        let firefox: [Item] = [.init(title: "New Window", commandChar: "N", commandModifiers: 0),
                               .init(title: "New Private Window", commandChar: "P", commandModifiers: 1)]
        #expect(NewWindowMenu.pick(firefox, isPrivate: true) == 1)
        let edge: [Item] = [.init(title: "New InPrivate window", commandChar: "N", commandModifiers: 1)]
        #expect(NewWindowMenu.pick(edge, isPrivate: true) == 0)
    }

    @Test func japaneseTitles() {
        let safari: [Item] = [.init(title: "新規ウインドウ", commandChar: "N", commandModifiers: 0),
                              .init(title: "新規プライベートウインドウ", commandChar: "N", commandModifiers: 1)]
        #expect(NewWindowMenu.pick(safari, isPrivate: false) == 0)
        #expect(NewWindowMenu.pick(safari, isPrivate: true) == 1)
        let chrome: [Item] = [.init(title: "新しいシークレット ウインドウ", commandChar: "N", commandModifiers: 1)]
        #expect(NewWindowMenu.pick(chrome, isPrivate: true) == 0)
    }

    @Test func notEveryNewIsAWindow() {
        // Zed's ⌘ N makes a file and Finder's ⌘ ⇧ N a folder: no window, so nothing.
        let zed: [Item] = [.init(title: "New", commandChar: "N", commandModifiers: 0)]
        #expect(NewWindowMenu.pick(zed, isPrivate: false) == nil)
        let finder: [Item] = [.init(title: "New Finder Window", commandChar: "N", commandModifiers: 0),
                              .init(title: "New Folder", commandChar: "N", commandModifiers: 1)]
        #expect(NewWindowMenu.pick(finder, isPrivate: false) == 0)
        #expect(NewWindowMenu.pick(finder, isPrivate: true) == nil, "Finder has no private window")
        // VS Code's New Window is ⌘ ⇧ N; ⌘ N is a text file.
        let code: [Item] = [.init(title: "New Text File", commandChar: "N", commandModifiers: 0),
                            .init(title: "New Window", commandChar: "N", commandModifiers: 1)]
        #expect(NewWindowMenu.pick(code, isPrivate: false) == 1)
    }

    @Test func aSubmenusShortcutWinsAndDisabledItemsDont() {
        // Terminal: Shell › New Window › one item per profile, the default with ⌘ N.
        let terminal: [Item] = [.init(title: "Grass", parentTitle: "New Window"),
                                .init(title: "Basic", parentTitle: "New Window", commandChar: "N", commandModifiers: 0)]
        #expect(NewWindowMenu.pick(terminal, isPrivate: false) == 1)
        let off: [Item] = [.init(title: "New Window", commandChar: "N", commandModifiers: 0, isEnabled: false)]
        #expect(NewWindowMenu.pick(off, isPrivate: false) == nil)
    }
}
