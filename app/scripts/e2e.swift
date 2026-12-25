// The windows and the checks of e2e.sh, which builds and runs this. It owns the windows Segue
// moves, so it can rename them and read where they are; Segue itself is only driven by keys.
import AppKit

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

@MainActor
final class Tests {
    let segue: URL, data: URL
    let screen = NSScreen.screens[0]
    var area: CGRect { screen.visibleFrame }
    let source = CGEventSource(stateID: .hidSystemState)
    var flags: CGEventFlags = []
    /// Workspace numbers as ⌥ Tab lists them, most recently used first.
    var order: [Int] = []

    // Two projects in the same app. No title shares a word with what it's renamed to.
    let saved = ["Storefront staging", "Storefront notes", "Billing dashboard", "Billing invoices"]
    let renamed = ["Pull request", "Weekly retro", "API reference", "March summary"]
    let windows: [NSWindow]
    var storefront: [NSWindow] { Array(windows[0...1]) }
    var billing: [NSWindow] { Array(windows[2...3]) }

    init(segue: URL, data: URL) {
        self.segue = segue
        self.data = data
        windows = [NSColor.systemBlue, .systemTeal, .systemRed, .systemPink].map { color in
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.animationBehavior = .none
            window.collectionBehavior = .fullScreenPrimary
            window.backgroundColor = color
            return window
        }
        rename(saved)
    }

    // MARK: Checks

    func run() async throws {
        try await launch()
        NSApp.activate(ignoringOtherApps: true)
        // Billing goes behind and stays out of the first workspace.
        for window in billing + storefront { window.makeKeyAndOrderFront(nil) }
        try await wait("the test windows to come to the front") { NSApp.isActive }
        try await openOnce()

        try await step("Save two workspaces from the same app") {
            try await self.save(self.storefront, columns: [0.5, 0.5])
            try await self.save(self.billing, columns: [0.5, 0.5])
        }
        try await step("Bring back the right windows after their titles changed") {
            self.rename(self.renamed)
            try await self.bringBackBoth()
        }
        try await step("Undo a switch, leaving a window moved since where it is") {
            try await self.undoSwitch()
        }
        try await step("Still know a window that was in full screen") {
            try await self.fullScreen(self.storefront[0], true)
            try await self.fullScreen(self.storefront[0], false)
            try await self.bringBackBoth()
        }
        try await step("After a restart, recognize exact titles and remember those windows") {
            self.rename(self.saved)
            try await self.launch()
            try await self.bringBackBoth()
            self.rename(self.renamed)
            try await self.bringBackBoth()
        }
        try await step("Hide another app around a workspace, and show it again on undo and on quitting") {
            try await self.hideOtherApps()
        }
        try await step("After a restart with other titles, ask which windows go back") {
            try await self.launch()
            try await self.answerForStorefront()
        }
        try await step("Fit windows that won't shrink, without overlaps") {
            try await self.fitNarrowColumns()
        }
        try await step("Snap to halves, thirds, quarters and the whole display") {
            try await self.snapEverywhere()
        }
        try await step("Put a window in a drawer, slide it in and out") {
            try await self.useDrawer()
        }
        try await step("Quitting brings a drawer's window back on screen, starting puts it away again") {
            try await self.restartWithDrawer()
        }
        try await step("Hide the app when its only window is in a drawer, and show it again on quitting") {
            try await self.useDrawerWithOnlyWindow()
        }
    }

    /// Opens ⌥ Tab and closes it. The first window previews of a new copy of Segue make macOS ask
    /// about screen recording, and a question in front closes Segue's switcher.
    func openOnce() async throws {
        try await hold(.option, true)
        try await press(.tab)
        try await pause(1.5)
        try await press(.escape)
        try await hold(.option, false)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else {
            throw Failure("something else came to the front. If macOS asks about Segue recording the screen, answer it, then run this again")
        }
    }

    /// Scatters every window, brings back each workspace, and checks nothing else moved.
    func bringBackBoth() async throws {
        for (number, own, others) in [(1, storefront, billing), (2, billing, storefront)] {
            scatter()
            let before = others.map(\.frame)
            try await bringBack(number)
            try await expect(own, at: halves)
            guard others.map(\.frame) == before else { throw Failure("workspace \(number) moved the other project's windows") }
            try await wait("workspace \(number)'s windows to be in front", now: { "\(NSApp.orderedWindows.map(\.title))" }) {
                Set(NSApp.orderedWindows.prefix(2)) == Set(own)
            }
        }
    }

    /// Z puts back the windows the last switch moved, once, and the one that had the keyboard.
    func undoSwitch() async throws {
        scatter()
        let before = windows.map(\.frame)
        storefront[1].miniaturize(nil)
        try await wait("a window to be minimized") { self.storefront[1].isMiniaturized }
        billing[1].makeKeyAndOrderFront(nil)
        try await pause(1)
        try await bringBack(1)
        try await expect(storefront, at: halves)
        try await pause(1)
        try await undo()
        try await expect([storefront[0]], at: [before[0]])
        try await wait("the minimized window to be minimized again") { self.storefront[1].isMiniaturized }
        try await wait("the window used before to have the keyboard") { self.billing[1].isKeyWindow }

        storefront[1].deminiaturize(nil)
        try await wait("the window to be back") { !self.storefront[1].isMiniaturized }
        scatter()
        try await bringBack(1)
        try await expect(storefront, at: halves)
        try await pause(1)
        let byHand = CGRect(x: area.minX + 300, y: area.minY + 200, width: 600, height: 400)
        storefront[0].setFrame(byHand, display: true)
        try await undo()
        try await expect([storefront[1]], at: [before[1]])
        guard storefront[0].frame == byHand else { throw Failure("undo moved a window that was moved by hand") }
        guard billing.map(\.frame) == Array(before[2...3]) else { throw Failure("undo moved another project's window") }

        // Only once: with nothing left to undo, Z leaves the windows alone.
        try await undo()
        try await pause(0.5)
        guard storefront.map(\.frame) == [byHand, before[1]] else { throw Failure("a second undo moved windows") }

        // An app that was hidden is hidden again.
        scatter()
        NSApp.hide(nil)
        try await wait("the test app to hide") { NSApp.isHidden }
        try await pause(0.7)
        try await bringBack(1)
        try await wait("the test app to show again") { !NSApp.isHidden }
        try await expect(storefront, at: halves)
        try await pause(1)
        try await undo()
        try await expect(storefront, at: Array(before[0...1]))
        try await wait("the test app to be hidden again") { NSApp.isHidden }
        NSApp.unhide(nil)
        try await wait("the test app to show") { !NSApp.isHidden }

        // Straight after letting go of ⌥, while the switch can still be under way.
        try await pause(0.7)
        try await bringBack(1)
        try await undo(shown: false)
        try await pause(1)
        try await expect(windows, at: before)
    }

    /// Workspace 1 made to leave the right 40% of the display free. Its file is edited, since
    /// saving a layout that leaves space would save your windows showing there too.
    func hideOtherApps() async throws {
        try await quit()
        let file = data.appendingPathComponent("workspaces.json"), original = try Data(contentsOf: file), usedOrder = order
        var all = try JSONSerialization.jsonObject(with: original) as! [[String: Any]]
        let index = all.firstIndex { $0["number"] as? Int == 1 }!
        all[index]["layouts"] = (all[index]["layouts"] as! [[String: Any]]).map { layout in
            var layout = layout
            layout["slots"] = (layout["slots"] as! [[String: Any]]).map { slot in
                var slot = slot, frame = slot["unitFrame"] as! [[Double]]
                frame[0][0] *= 0.6
                frame[1][0] *= 0.6
                slot["unitFrame"] = frame
                return slot
            }
            return layout
        }
        try JSONSerialization.data(withJSONObject: all).write(to: file)
        rename(saved)
        scatter()

        let free = CGRect(x: area.minX + area.width * 0.65, y: area.minY + 100, width: area.width * 0.3, height: 300)
        let beside = try await openOther(at: free), asking = try await openOther(at: free, dialog: true)
        let covered = try await openOther(at: CGRect(x: area.minX + 100, y: area.minY + 100, width: 400, height: 300))
        let others = [beside, asking, covered]
        defer { others.forEach { $0.forceTerminate() } }
        func yours() -> Set<pid_t> {
            Set(NSWorkspace.shared.runningApplications.filter { $0.isHidden && !others.contains($0) }.map(\.processIdentifier))
        }
        let hiddenBefore = yours()

        try await launch()
        let thirds = Array(columns([0.3, 0.3, 0.4])[0...1])
        let before = billing.map(\.frame)
        for ending in ["undo", "quitting"] {
            try await bringBack(1)
            try await expect(storefront, at: thirds)
            try await wait("the app beside the workspace to hide") { beside.isHidden }
            try await pause(0.5)
            guard !covered.isHidden else { throw Failure("an app the workspace covers was hidden") }
            guard !asking.isHidden else { throw Failure("an app with a dialog open was hidden") }
            guard !NSApp.isHidden, billing.map(\.frame) == before else { throw Failure("the workspace's app didn't keep its other windows") }
            guard yours() == hiddenBefore else { throw Failure("one of your apps was hidden or shown") }
            if ending == "undo" { try await undo() } else { try await quit() }
            try await wait("the app to show again after \(ending)") { !beside.isHidden }
        }

        try original.write(to: file)
        order = usedOrder
        rename(renamed)
    }

    /// Opens another copy of the second test app, with one window.
    func openOther(at frame: CGRect, dialog: Bool = false) async throws -> NSRunningApplication {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.createsNewApplicationInstance = true
        options.arguments = ["--other", NSStringFromRect(frame), dialog ? "dialog" : "plain"]
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("SegueE2EOther.app")
        return try await NSWorkspace.shared.openApplication(at: url, configuration: options)
    }

    func answerForStorefront() async throws {
        scatter()
        let before = windows.map(\.frame)
        // It asks in the order the windows were saved in, front to back.
        let titles = try slots(1).map { saved.firstIndex(of: $0)! }
        try await bringBack(1)
        try await pause(1.5)
        guard windows.map(\.frame) == before else { throw Failure("Segue moved a window without asking which") }
        for index in titles {
            try await pause(0.5)   // the window just placed takes the keyboard until Segue takes it back
            try await type(renamed[index])
            try await press(.returnKey)
            try await expect([windows[index]], at: [halves[index]])
        }
        guard billing.map(\.frame) == Array(before[2...3]) else { throw Failure("a window that wasn't chosen moved") }
    }

    /// The first window pushes the second below its own minimum, which only shows then: the
    /// layout has to be corrected once more.
    func fitNarrowColumns() async throws {
        let three = Array(windows[0...2])
        try await save(three, columns: [0.21, 0.35, 0.44])
        let least = (area.width * 0.33).rounded(.down)
        for window in three { window.minSize = CGSize(width: least, height: 200) }
        scatter()
        try await bringBack(3)
        try await wait("three columns of at least \(Int(least)) pt, apart and on the display",
                       now: { three.map { "\($0.frame)" }.joined(separator: " ") }) {
            let frames = three.map(\.frame)
            return frames.allSatisfy { $0.width >= least && $0.height > self.area.height - 3 && self.area.insetBy(dx: -2, dy: -2).contains($0) }
                && zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 2 }
        }
    }

    func snapEverywhere() async throws {
        try await pause(1)   // the last workspace focuses its front window once it's placed
        scatter()
        let others = Array(windows[0...2]), before = others.map(\.frame)
        let left = halves[0], right = halves[1]
        // AppKit's y goes up, so the top half is the one with the larger y.
        func top(_ half: CGRect) -> CGRect { CGRect(x: half.minX, y: half.midY, width: half.width, height: half.height / 2) }
        func bottom(_ half: CGRect) -> CGRect { CGRect(x: half.minX, y: half.minY, width: half.width, height: half.height / 2) }
        let snaps: [(key: Key, name: String, frame: CGRect)] = [
            (.h, "left half", left), (.h, "left ⅔", columns([2 / 3, 1 / 3])[0]), (.h, "left ⅓", columns([1 / 3, 2 / 3])[0]),
            (.l, "right half", right), (.u, "top left quarter", top(left)), (.i, "top right quarter", top(right)),
            (.j, "bottom left quarter", bottom(left)), (.k, "bottom right quarter", bottom(right)),
            (.returnKey, "whole display", area),
        ]
        try await bringToFront(drawerWindow)
        for snap in snaps {
            // Snapping takes whatever window is in front: never press the key over one of yours.
            guard isInFront(drawerWindow) else { throw Failure("the test window isn't in front any more") }
            try await press(snap.key, with: [.maskControl, .maskCommand])
            try await wait("the window at the \(snap.name), \(snap.frame)", now: { "\(self.drawerWindow.frame)" }) {
                self.near(self.drawerWindow.frame, snap.frame)
            }
        }
        guard others.map(\.frame) == before else { throw Failure("snapping moved another window") }
    }

    /// With another window of the app open, a drawer's window waits past the display's edge.
    func useDrawer() async throws {
        scatter()
        let others = Array(windows[0...2]), before = others.map(\.frame)
        try await bringToFront(drawerWindow)
        try await pressDrawerKey()
        try await wait("the window to go off screen", now: { "\(self.drawerWindow.frame)" }) { self.isOffScreen(self.drawerWindow) }
        try await wait("the keyboard to go to another window") { others.contains(where: \.isKeyWindow) }
        guard !NSApp.isHidden, others.map(\.frame) == before else { throw Failure("the app's other windows didn't stay") }
        try await slideIn()
        try await pressDrawerKey()
        try await wait("the window to go off screen again", now: { "\(self.drawerWindow.frame)" }) { self.isOffScreen(self.drawerWindow) }
    }

    func restartWithDrawer() async throws {
        try await quit()
        try await expect([drawerWindow], at: [drawerPlace])
        try await launch()
        try await wait("the window to go back in its drawer", now: { "\(self.drawerWindow.frame)" }) { self.isOffScreen(self.drawerWindow) }
        try await slideIn()
    }

    func useDrawerWithOnlyWindow() async throws {
        for window in windows[0...2] { window.orderOut(nil) }
        try await pause(1)   // Segue's window list
        try await pressDrawerKey()
        try await wait("the app to hide") { NSApp.isHidden }
        try await slideIn()
        let shown = drawerWindow.frame
        try await pressDrawerKey()
        try await wait("the app to hide again") { NSApp.isHidden }
        try await quit()
        try await wait("the app to show again") { !NSApp.isHidden }
        try await expect([drawerWindow], at: [shown])
    }

    // MARK: Drawers

    /// The window snapped and put in the left drawer.
    var drawerWindow: NSWindow { windows[3] }

    /// Where it shows in the left drawer: as `scatter` left it, against the edge.
    var drawerPlace: CGRect { CGRect(x: area.minX, y: area.minY + 180, width: 520, height: 320) }

    /// Presses the drawer's key and waits for the window to show, with the keyboard. It shows on
    /// the display in use, which is another one when one of your windows there got the keyboard.
    func slideIn() async throws {
        let places = NSScreen.screens.map { screen in
            let place = drawerPlace, to = screen.visibleFrame
            let x = to.width / area.width, y = to.height / area.height
            return CGRect(x: to.minX, y: to.minY + (place.minY - area.minY) * y, width: place.width * x, height: place.height * y)
        }
        try await pressDrawerKey()
        try await wait("the window to slide in at \(places)",
                       now: { "\(self.drawerWindow.frame), app \(NSApp.isHidden ? "hidden" : "showing"), key \(self.drawerWindow.isKeyWindow)" }) {
            !NSApp.isHidden && self.isInFront(self.drawerWindow) && places.contains { self.near(self.drawerWindow.frame, $0) }
        }
    }

    /// ⌃⌥ H. An empty drawer takes whatever window is in front: never press it over one of yours.
    func pressDrawerKey() async throws {
        struct Saved: Decodable { let bundleID: String }
        try await pause(0.5)   // a press during a slide is ignored
        let saved = try? JSONDecoder().decode([String: Saved].self, from: Data(contentsOf: data.appendingPathComponent("stash.json")))
        guard saved?["left"]?.bundleID == Bundle.main.bundleIdentifier || isInFront(drawerWindow) else {
            throw Failure("the drawer is empty and the test window isn't in front")
        }
        try await press(.h, with: [.maskControl, .maskAlternate])
    }

    /// Off every display but for the sliver macOS keeps on one.
    func isOffScreen(_ window: NSWindow) -> Bool {
        NSScreen.screens.allSatisfy { $0.frame.intersection(window.frame).width <= 2 }
    }

    // MARK: Windows

    func bringToFront(_ window: NSWindow) async throws {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try await wait("the test window to come to the front") { self.isInFront(window) }
    }

    func isInFront(_ window: NSWindow) -> Bool {
        window.isKeyWindow && NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
    }

    var halves: [CGRect] { columns([0.5, 0.5]) }

    func columns(_ shares: [CGFloat]) -> [CGRect] {
        var x = area.minX
        return shares.map { share in
            defer { x += area.width * share }
            return CGRect(x: x, y: area.minY, width: area.width * share, height: area.height).integral
        }
    }

    func rename(_ titles: [String]) {
        for (window, title) in zip(windows, titles) { window.title = title }
    }

    func scatter() {
        for (i, window) in windows.enumerated() {
            let offset = CGFloat(i) * 40
            window.setFrame(CGRect(x: area.minX + 60 + offset, y: area.minY + 60 + offset, width: 520, height: 320), display: true)
        }
    }

    func fullScreen(_ window: NSWindow, _ on: Bool) async throws {
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)
        try await wait("full screen to turn \(on ? "on" : "off")") { window.styleMask.contains(.fullScreen) == on }
        try await pause(1.5)
    }

    func expect(_ windows: [NSWindow], at frames: [CGRect]) async throws {
        try await wait("\(windows.map(\.title)) at \(frames)", now: { "\(windows.map(\.frame))" }) {
            zip(windows, frames).allSatisfy { self.near($0.frame, $1) }
        }
    }

    func near(_ a: CGRect, _ b: CGRect) -> Bool {
        [a.minX - b.minX, a.minY - b.minY, a.maxX - b.maxX, a.maxY - b.maxY].allSatisfy { abs($0) <= 3 }
    }

    // MARK: Segue

    var running: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: Bundle(url: segue)!.bundleIdentifier!)
    }

    func quit() async throws {
        running.forEach { $0.terminate() }
        try await wait("Segue to quit", seconds: 10) { self.running.isEmpty }
    }

    /// Opens the Segue being tested, quitting it first if it runs.
    func launch() async throws {
        try await quit()
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.createsNewApplicationInstance = true
        // Only for this launch: settings given as arguments aren't saved. Settings aren't in the
        // data folder, so these also put the default keys over yours, keep ⌃⌥ from moving windows
        // with the pointer, and keep Segue from counting the hints it shows in your settings
        // (AssistUsed, PreviewsNoteShows).
        options.arguments = ["--data", data.path, "-ShowDelayMs", "100", "-TourSeen", "YES", "-DebugKeyLog", "YES",
                             "-SUEnableAutomaticChecks", "NO", "-AssistUsed", "YES", "-PreviewsNoteShows", "3", "-MoveWithModifiers", "NO",
                             "-DebugHideOnly", "io.github.kkoichi276052.segue-e2e-other",
                             "-StashLeftHotkey", "ctrl+option+h",
                             "-SnapLeftHotkey", "ctrl+command+h", "-SnapRightHotkey", "ctrl+command+l", "-SnapFullHotkey", "ctrl+command+return",
                             "-SnapTopLeftHotkey", "ctrl+command+u", "-SnapTopRightHotkey", "ctrl+command+i",
                             "-SnapBottomLeftHotkey", "ctrl+command+j", "-SnapBottomRightHotkey", "ctrl+command+k"]
        let opened = try await NSWorkspace.shared.openApplication(at: segue, configuration: options)
        try await pause(4)   // the keys and the window list
        // No key is pressed for any other Segue: it would save to your own workspaces.
        let running = self.running
        guard running.map(\.processIdentifier) == [opened.processIdentifier],
              running[0].bundleURL?.resolvingSymlinksInPath() == segue.resolvingSymlinksInPath()
        else { throw Failure("the Segue running isn't the one being tested: \(running.map { $0.bundleURL?.path ?? "?" })") }
    }

    /// Lays out `windows` over the whole display and saves them from ⌥ Tab's last card.
    func save(_ windows: [NSWindow], columns shares: [CGFloat]) async throws {
        for (window, frame) in zip(windows, columns(shares)) {
            window.setFrame(frame, display: true)
            window.makeKeyAndOrderFront(nil)
        }
        try await pause(0.7)
        try await switcher(to: order.count)
        let number = order.count + 1
        try await wait("workspace \(number) to be saved") { (try? self.slots(number).count) == windows.count }
        guard try Set(slots(number)) == Set(windows.map(\.title)) else { throw Failure("workspace \(number) has \(try slots(number))") }
        order.insert(number, at: 0)
        try await pause(0.5)
    }

    func bringBack(_ number: Int) async throws {
        try await pause(0.5)
        try await switcher(to: order.firstIndex(of: number)!)
        order.removeAll { $0 == number }
        order.insert(number, at: 0)
    }

    /// Presses Z in ⌥ Tab and keeps it down for a moment: none of it may reach the app in front.
    /// esc then closes the switcher if Z didn't.
    func undo(shown: Bool = true) async throws {
        var typed = 0
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == Key.z.rawValue { typed += 1 }
            return event
        }
        defer { monitor.map(NSEvent.removeMonitor) }
        try await hold(.option, true)
        try await press(.tab)
        if shown { try await pause(0.5) }
        try await post(.z, down: true)
        try await post(.z, down: true, repeats: true)
        try await post(.z, down: false)
        try await press(.escape)
        try await hold(.option, false)
        try await pause(0.2)
        guard typed == 0 else { throw Failure("Z typed in the app in front") }
    }

    /// Holds ⌥, moves to a card and lets go. The first Tab lands on the second workspace.
    func switcher(to card: Int) async throws {
        let first = max(0, min(1, order.count - 1))
        try await hold(.option, true)
        try await press(.tab)
        try await pause(0.5)   // letting go sooner doesn't save
        for _ in 0..<abs(card - first) { try await press(card > first ? .tab : .left) }
        try await pause(0.2)
        try await hold(.option, false)
    }

    /// The titles workspace `number` was saved with, from Segue's file.
    func slots(_ number: Int) throws -> [String] {
        struct Saved: Decodable {
            struct Layout: Decodable { let slots: [Slot] }
            struct Slot: Decodable { let title: String }
            let number: Int, layouts: [Layout]
        }
        let all = try JSONDecoder().decode([Saved].self, from: Data(contentsOf: data.appendingPathComponent("workspaces.json")))
        return all.first { $0.number == number }?.layouts.first?.slots.map(\.title) ?? []
    }

    // MARK: Keys

    enum Key: CGKeyCode {
        case tab = 48, returnKey = 36, escape = 53, left = 123, z = 6, option = 58
        case h = 4, i = 34, j = 38, k = 40, l = 37, u = 32
    }

    func post(_ key: Key, down: Bool, repeats: Bool = false) async throws {
        let event = CGEvent(keyboardEventSource: source, virtualKey: key.rawValue, keyDown: down)!
        event.flags = flags
        if repeats { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        event.post(tap: .cghidEventTap)
        try await pause(0.03)
    }

    func press(_ key: Key) async throws {
        try await post(key, down: true)
        try await post(key, down: false)
    }

    /// The modifiers go with the key alone, so none can be left down.
    func press(_ key: Key, with modifiers: CGEventFlags) async throws {
        flags = modifiers
        defer { flags = [] }
        try await press(key)
    }

    func hold(_ key: Key, _ down: Bool) async throws {
        flags = down ? .maskAlternate : []
        try await post(key, down: down)
    }

    func type(_ text: String) async throws {
        for character in text {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)!
                event.keyboardSetUnicodeString(stringLength: character.utf16.count, unicodeString: Array(character.utf16))
                event.post(tap: .cghidEventTap)
                try await pause(0.015)
            }
        }
        try await pause(0.3)
    }

    // MARK: Running

    func step(_ name: String, _ body: () async throws -> Void) async throws {
        do {
            try await body()
            print("✔ \(name)")
        } catch {
            print("✘ \(name): \(error)")
            throw error
        }
    }

    func pause(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

    func wait(_ what: String, seconds: Double = 5, now: () -> String = { "" }, until done: () -> Bool) async throws {
        let end = Date() + seconds
        while !done() {
            guard Date() < end else { throw Failure("waited \(Int(seconds)) s for \(what); \(now())") }
            try await pause(0.1)
        }
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = CommandLine.arguments
if arguments.count == 4, arguments[1] == "--other" {
    // The second test app: one window, with a question on it when asked to. Never outlives the checks.
    NSApplication.shared.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = "Another app"
    window.backgroundColor = .systemOrange
    window.isRestorable = false
    window.setFrame(NSRectFromString(arguments[2]), display: true)
    window.orderFrontRegardless()
    if arguments[3] == "dialog" {
        let alert = NSAlert()
        alert.messageText = "Save changes?"
        alert.beginSheetModal(for: window) { _ in }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 120) { exit(0) }
    NSApplication.shared.run()
}
guard arguments.count == 3 else { print("Run it with e2e.sh."); exit(2) }
guard CGPreflightPostEventAccess() else {
    print("This terminal can't press keys: turn it on in System Settings › Privacy & Security › Accessibility.")
    exit(2)
}
NSApplication.shared.setActivationPolicy(.regular)
Task { @MainActor in
    let tests = Tests(segue: URL(fileURLWithPath: arguments[1]), data: URL(fileURLWithPath: arguments[2]))
    do {
        try await tests.run()
        print("All end-to-end checks passed.")
        exit(0)
    } catch {
        // Never leave ⌥ down.
        try? await tests.hold(.option, false)
        print("Failed: \(error)")
        exit(1)
    }
}
NSApplication.shared.run()
