// How fast and how reliably Segue switches windows: `e2e.sh --speed` builds and runs this.
// Real ⌘ Tab presses go through the real app, and the windows switched between belong to helper
// apps (this same program, started with --helper), which report when each of their windows really
// gets the keyboard and every key they receive. All times come from the one system clock.
import AppKit
import Darwin

func now() -> Double { CACurrentMediaTime() }

struct WindowRef: Hashable, CustomStringConvertible {
    let app: Int, window: Int
    var description: String { "\(app + 1).\(window + 1)" }
}

// MARK: Helper apps

/// Opens windows, then prints "key <window> <time>" when one gets the keyboard, and
/// "down <window> <⌘ held> <time>" or "command <held> <time>" for the keys that reach it.
/// A line on its input brings that window forward; the end of its input quits it.
@MainActor
func runHelper(app: Int, windows count: Int) {
    @Sendable func say(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
    let application = NSApplication.shared
    application.setActivationPolicy(.regular)
    let area = NSScreen.screens[0].visibleFrame
    let windows = (0..<count).map { i in
        let origin = CGPoint(x: area.minX + 40 + CGFloat(app * 150 + i * 30), y: area.minY + 40 + CGFloat(app * 40 + i * 35))
        let window = NSWindow(contentRect: CGRect(origin: origin, size: CGSize(width: 520, height: 320)),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.title = "Speed \(WindowRef(app: app, window: i))"
        window.isRestorable = false
        window.animationBehavior = .none
        window.backgroundColor = NSColor(hue: CGFloat(app) / 8, saturation: 0.6, brightness: 0.8, alpha: 1)
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: nil) { _ in
            say("key \(i) \(now())")
        }
        window.orderFront(nil)
        return window
    }
    NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
        let command = event.modifierFlags.contains(.command)
        if event.type == .flagsChanged {
            say("command \(command) \(now())")
            return event
        }
        say("down \(windows.firstIndex { $0.isKeyWindow } ?? -1) \(command) \(now())")
        return nil   // handled: no beep
    }
    Thread.detachNewThread {
        while let line = readLine() {
            guard let i = Int(line) else { continue }
            DispatchQueue.main.async {
                windows[i].makeKeyAndOrderFront(nil)
            }
        }
        exit(0)
    }
    application.finishLaunching()
    application.run()
}

enum HelperEvent {
    case key(WindowRef)
    case down(WindowRef, command: Bool)
    case command(app: Int, held: Bool)
}

final class Helpers: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [(at: Double, event: HelperEvent)] = []
    private var inputs: [FileHandle] = []
    private(set) var pids: [pid_t] = []

    init(apps: Int, windowsEach: Int) throws {
        for app in 0..<apps {
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = Bundle.main.executableURL
            process.arguments = ["--helper", "\(app)", "\(windowsEach)"]
            process.standardInput = input
            process.standardOutput = output
            try process.run()
            inputs.append(input.fileHandleForWriting)
            pids.append(process.processIdentifier)
            Thread.detachNewThread { [self] in
                var buffer = Data()
                while case let data = output.fileHandleForReading.availableData, !data.isEmpty {
                    buffer.append(data)
                    while let end = buffer.firstIndex(of: 10) {
                        receive(String(decoding: buffer[..<end], as: UTF8.self).split(separator: " "), app: app)
                        buffer = Data(buffer[(end + 1)...])
                    }
                }
            }
        }
    }

    private func receive(_ words: [Substring], app: Int) {
        guard let kind = words.first, let at = words.last.flatMap({ Double($0) }) else { return }
        let event: HelperEvent
        switch kind {
        case "key": event = .key(WindowRef(app: app, window: Int(words[1])!))
        case "down": event = .down(WindowRef(app: app, window: Int(words[1])!), command: words[2] == "true")
        case "command": event = .command(app: app, held: words[1] == "true")
        default: return
        }
        lock.withLock { events.append((at, event)) }
    }

    func since(_ time: Double) -> [(at: Double, event: HelperEvent)] {
        lock.withLock { events.filter { $0.at >= time } }.sorted { $0.at < $1.at }
    }

    /// The windows that got the keyboard since `time`, in order.
    func focused(since time: Double) -> [(at: Double, window: WindowRef)] {
        since(time).compactMap { item in if case .key(let window) = item.event { (item.at, window) } else { nil } }
    }

    /// The last the app saw of ⌘ since `time`. Held means it missed ⌘ going up, and thinks it's still down.
    func command(in app: Int, since time: Double) -> (at: Double, held: Bool)? {
        since(time).compactMap { item in if case .command(app, let held) = item.event { (item.at, held) } else { nil } }.last
    }

    func bringForward(_ window: WindowRef) {
        inputs[window.app].write(Data("\(window.window)\n".utf8))
        // An app can't always bring itself forward, but Accessibility can.
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pids[window.app]), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    func quit() { inputs.forEach { try? $0.close() } }
}

// MARK: Measuring

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

final class Speed {
    let segue: URL, data: URL, helpers: Helpers
    let source = CGEventSource(stateID: .hidSystemState)
    var flags: CGEventFlags = []
    /// The first windows of ⌘ Tab's list, most recently used first.
    var order: [WindowRef] = []
    var pid: pid_t = 0

    init(segue: URL, data: URL, helpers: Helpers) {
        self.segue = segue
        self.data = data
        self.helpers = helpers
    }

    func run() throws {
        try launch()
        defer { try? hold(.command, false) }
        let log = SegueLog()
        defer { log.stop() }
        pause(1)
        try taps()
        try panel()
        try rapid()
        try typing()
        try launcher()
        log.stop()
        report("  focus call (signpost “focus”)", log.intervals("focus"))
        report("  drawing the panel (signpost “show”)", log.intervals("show"))
        report("  one thumbnail (signpost “capture”)", log.intervals("capture"))
        report("  one browser's tabs", log.tabReads)
        try idle()
    }

    /// Quick ⌘ Tab taps, shorter than the show delay: no panel opens.
    func taps() throws {
        for (name, pair) in [("another app", [WindowRef(app: 0, window: 0), WindowRef(app: 1, window: 0)]),
                             ("the same app", [WindowRef(app: 0, window: 0), WindowRef(app: 0, window: 1)])] {
            try use(pair)
            var results = Results()
            for i in 0..<(pair[0].app == pair[1].app ? 20 : 40) {
                let (left, target) = (order[0], order[1])
                let start = now()
                let released = try tap()
                let landed = landing(on: target, since: start)
                results.add(try settle(on: target, 0.2 + Double(i % 5) * 0.03) ? landed : nil, from: start, released: released)
                results.addRelease(helpers.command(in: left.app, since: start), released: released)
            }
            report("Quick tap to \(name), ⌘ up to focus", results.fromRelease, results)
            report("  from Tab down", results.fromPress)
            report("  ⌘ up to the app left", results.releaseArrival)
        }
    }

    /// ⌘ held until the panel is up, then a choice one to three windows down the list.
    func panel() throws {
        try use([WindowRef(app: 1, window: 1), WindowRef(app: 0, window: 1), WindowRef(app: 1, window: 0), WindowRef(app: 0, window: 0)])
        var results = Results()
        for i in 0..<12 {
            let steps = i % 3 + 1
            let (left, target) = (order[0], order[steps])
            let start = now()
            try hold(.command, true)
            for _ in 0..<steps { try press(.tab); pause(0.05) }
            pause(0.3)
            try hold(.command, false)
            let released = lastPost
            let landed = landing(on: target, since: start)
            results.add(try settle(on: target, 0.25) ? landed : nil, from: start, released: released)
            results.addRelease(helpers.command(in: left.app, since: start), released: released)
        }
        report("Choice in the panel, ⌘ up to focus", results.fromRelease, results)
    }

    /// Bursts of quick taps. Each should go back to the window before, so where a burst ends
    /// says whether every tap counted.
    func rapid() throws {
        for interval in [0.15, 0.1, 0.075] {
            var wrong: [String] = []
            order = []
            let bursts = 12
            for i in 0..<bursts {
                if order.isEmpty { try use([WindowRef(app: 0, window: 0), WindowRef(app: 1, window: 0)]) }
                try checkFront()
                let count = i % 4 + 2
                let target = order[count % 2]
                let start = now()
                for n in 0..<count {
                    waitUntil(start + Double(n) * interval)
                    try tap(held: min(0.045, interval * 0.6))
                }
                pause(0.35)
                let landed = helpers.focused(since: start).map(\.window)
                if landed.last == target {
                    if count % 2 == 1 { order.swapAt(0, 1) }
                } else {
                    wrong.append("\(count) taps from \(order[0]) focused \(landed)")
                    order = []
                }
            }
            print(line("Rapid taps \(Int(interval * 1000)) ms apart", "\(bursts - wrong.count) of \(bursts) bursts ended on the right window"))
            if let first = wrong.first { print("      for example \(first)") }
        }
    }

    /// Types a letter straight after a quick tap: where it lands, and whether anyone still thinks ⌘ is down.
    func typing() throws {
        for gap in [0, 0.01, 0.03, 0.06] {
            var right = 0, withCommand = 0, releaseSeen = 0
            let tries = 8
            for _ in 0..<tries {
                if order.isEmpty { try use([WindowRef(app: 0, window: 0), WindowRef(app: 1, window: 0)]) }
                let (left, target) = (order[0], order[1])
                let start = now()
                let released = try tap()
                waitUntil(released + gap)
                try press(.letter)
                pause(0.25)
                for item in helpers.since(start) {
                    switch item.event {
                    case .down(let window, let command):
                        if window == target { right += 1 }
                        if command { withCommand += 1 }
                    default: break
                    }
                }
                if helpers.command(in: left.app, since: start)?.held == false { releaseSeen += 1 }
                if try settle(on: target, 0) { order = [target, left] } else { order = [] }
            }
            print(line("Letter \(Int(gap * 1000)) ms after ⌘ up",
                       "\(right) of \(tries) in the new window, \(withCommand) as ⌘ shortcuts; the app left saw ⌘ up \(releaseSeen) of \(tries) times"))
        }
    }

    /// Opening the launcher reads the browsers' tabs.
    func launcher() throws {
        for _ in 0..<3 {
            try hold(.option, true)
            try press(.space)
            try hold(.option, false)
            pause(1.2)
            try press(.escape)
            pause(0.3)
        }
    }

    func idle() throws {
        func usage() -> rusage_info_v4 {
            var info = rusage_info_v4()
            withUnsafeMutablePointer(to: &info) {
                _ = $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            return info
        }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        pause(3)
        let seconds = 10.0
        let before = usage()
        pause(seconds)
        let after = usage()
        let ticks = after.ri_user_time + after.ri_system_time - before.ri_user_time - before.ri_system_time
        let cpu = Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1e9 / seconds * 100
        let wakeups = Double(after.ri_pkg_idle_wkups + after.ri_interrupt_wkups - before.ri_pkg_idle_wkups - before.ri_interrupt_wkups) / seconds
        print(line("Idle for \(Int(seconds)) s", "\(fmt(cpu, 2))% CPU, \(fmt(wakeups)) wakeups a second, \(fmt(Double(after.ri_phys_footprint) / 1_048_576)) MB"))
    }

    // MARK: Results

    struct Results {
        var fromRelease: [Double] = [], fromPress: [Double] = []
        var wrong = 0
        /// Switches after which the app left still thought ⌘ was down.
        var missedRelease = 0
        /// How long ⌘ going up took to reach the app left.
        var releaseArrival: [Double] = []

        mutating func addRelease(_ seen: (at: Double, held: Bool)?, released: Double) {
            guard let seen, !seen.held else { missedRelease += 1; return }
            releaseArrival.append((seen.at - released) * 1000)
        }

        mutating func add(_ landed: Double?, from press: Double, released: Double) {
            guard let landed else { wrong += 1; return }
            fromRelease.append((landed - released) * 1000)
            fromPress.append((landed - press) * 1000)
        }
    }

    func line(_ name: String, _ text: String) -> String {
        name.padding(toLength: max(name.count, 46), withPad: " ", startingAt: 0) + " " + text
    }

    func report(_ name: String, _ samples: [Double], _ results: Results? = nil) {
        print(line(name, (Stats(samples)?.summary ?? "nothing measured") + (results.map { "; \($0.wrong) wrong, ⌘ up missed \($0.missedRelease)×" } ?? "")))
    }

    // MARK: Windows

    /// Makes `windows` the most recently used, the first one in front.
    func use(_ windows: [WindowRef]) throws {
        if Array(order.prefix(windows.count)) == windows { return }
        for window in windows.reversed() {
            var asked = 0.0
            try waitFor("window \(window) to come forward") {
                if now() - asked > 0.5 {
                    asked = now()
                    self.helpers.bringForward(window)
                }
                return self.front?.processIdentifier == self.helpers.pids[window.app]
                    && self.helpers.focused(since: 0).last?.window == window
            }
            pause(0.12)
        }
        order = windows
        pause(0.15)
        try checkFront()
    }

    /// When `target` got the keyboard, or nil if it wasn't the last to get it within a second.
    func landing(on target: WindowRef, since start: Double) -> Double? {
        let end = now() + 1
        while now() < end {
            if let last = helpers.focused(since: start).last, last.window == target { return last.at }
            pause(0.005)
        }
        return nil
    }

    /// Waits, then says whether `target` still has the keyboard, and puts the windows back if not.
    func settle(on target: WindowRef, _ seconds: Double) throws -> Bool {
        pause(seconds)
        let stayed = helpers.focused(since: 0).last?.window == target
        if stayed {
            order.removeAll { $0 == target }
            order.insert(target, at: 0)
        } else {
            let windows = order
            order = []
            try use(windows)
        }
        try checkFront()
        return stayed
    }

    /// Read on the main thread, where AppKit keeps it current.
    var front: NSRunningApplication? { DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication } }

    /// Keys only go to the helpers' windows, never to yours.
    func checkFront() throws {
        let front = front
        guard let front, helpers.pids.contains(front.processIdentifier) else {
            throw Failure("another app came to the front: \(front?.localizedName ?? "none")")
        }
    }

    // MARK: Segue

    /// Opens the Segue being tested, quitting the one before it.
    func launch() throws {
        let id = Bundle(url: segue)!.bundleIdentifier!
        func running() -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: id) }
        running().forEach { $0.terminate() }
        try waitFor("Segue to quit", seconds: 10) { running().isEmpty }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.createsNewApplicationInstance = true
        // Only for this launch: settings given as arguments aren't saved.
        options.arguments = ["--data", data.path, "-ShowDelayMs", "100", "-TapHotkey", "option+space", "-TourSeen", "YES",
                             "-SUEnableAutomaticChecks", "NO"]
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var opened: pid_t?
        NSWorkspace.shared.openApplication(at: segue, configuration: options) { app, _ in
            opened = app?.processIdentifier
            done.signal()
        }
        done.wait()
        pause(4)   // the keys and the window list
        // No key is pressed for any other Segue: it would use your own data.
        guard let opened, running().map(\.processIdentifier) == [opened],
              running()[0].bundleURL?.resolvingSymlinksInPath() == segue.resolvingSymlinksInPath()
        else { throw Failure("the Segue running isn't the one being tested") }
        pid = opened
    }

    // MARK: Keys

    enum Key: CGKeyCode { case tab = 48, space = 49, escape = 53, command = 55, option = 58, letter = 40 }
    var lastPost = 0.0

    func post(_ key: Key, down: Bool) throws {
        let event = CGEvent(keyboardEventSource: source, virtualKey: key.rawValue, keyDown: down)!
        event.flags = flags
        lastPost = now()
        event.post(tap: .cghidEventTap)
    }

    func press(_ key: Key) throws {
        try post(key, down: true)
        pause(0.01)
        try post(key, down: false)
    }

    func hold(_ key: Key, _ down: Bool) throws {
        flags = down ? (key == .command ? .maskCommand : .maskAlternate) : []
        try post(key, down: down)
        pause(0.01)
    }

    /// ⌘ down, Tab, ⌘ up. Returns when ⌘ went up.
    @discardableResult
    func tap(held: Double = 0.045) throws -> Double {
        try post(.command, down: true, flags: .maskCommand)
        pause(0.005)
        let start = now()
        try post(.tab, down: true)
        pause(held / 3)
        try post(.tab, down: false)
        waitUntil(start + held)
        try post(.command, down: false, flags: [])
        return lastPost
    }

    private func post(_ key: Key, down: Bool, flags: CGEventFlags) throws {
        self.flags = flags
        try post(key, down: down)
    }

    // MARK: Waiting

    func waitUntil(_ time: Double) {
        while case let left = time - now(), left > 0 { usleep(useconds_t(min(left, 0.001) * 1_000_000)) }
    }

    func pause(_ seconds: Double) { waitUntil(now() + seconds) }

    func waitFor(_ what: String, seconds: Double = 5, until done: () -> Bool) throws {
        let end = now() + seconds
        while !done() {
            guard now() < end else {
                let front = front?.localizedName ?? "nothing"
                throw Failure("waited \(Int(seconds)) s for \(what); \(front) is in front, and the last test window focused was \(helpers.focused(since: 0).last.map { "\($0.window)" } ?? "none")")
            }
            pause(0.01)
        }
    }
}

/// Segue's signposts and log lines while the keys are pressed.
final class SegueLog: @unchecked Sendable {
    private let process = Process(), output = Pipe(), finished = DispatchSemaphore(value: 0)
    private var data = Data()
    private lazy var entries: [[String: Any]] = data.split(separator: 10).compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }

    init() {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = ["stream", "--signpost", "--info", "--style", "ndjson", "--predicate", "subsystem == \"io.github.kkoichi276052.segue\""]
        process.standardOutput = output
        try? process.run()
        Thread.detachNewThread { [self] in
            data = output.fileHandleForReading.readDataToEndOfFile()
            finished.signal()
        }
    }

    func stop() {
        guard process.isRunning else { return }
        process.terminate()
        finished.wait()
    }

    /// How long each interval of a signpost took, in milliseconds.
    func intervals(_ name: String) -> [Double] {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        var begun: [UInt64: UInt64] = [:], samples: [Double] = []
        for entry in entries where entry["signpostName"] as? String == name {
            guard let id = (entry["signpostID"] as? NSNumber)?.uint64Value, let at = (entry["machTimestamp"] as? NSNumber)?.uint64Value else { continue }
            if entry["signpostType"] as? String == "begin" {
                begun[id] = at
            } else if let start = begun.removeValue(forKey: id) {
                samples.append(Double(at - start) * Double(timebase.numer) / Double(timebase.denom) / 1e6)
            }
        }
        return samples
    }

    /// "tabs: 12 from Safari (…) in 85.0 ms"
    var tabReads: [Double] {
        entries.compactMap { entry in
            guard let message = entry["eventMessage"] as? String, message.hasPrefix("tabs: "), message.hasSuffix(" ms") else { return nil }
            return message.split(separator: " ").dropLast().last.flatMap { Double($0) }
        }
    }
}

@main
enum Main {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "--helper" {
            return MainActor.assumeIsolated { runHelper(app: Int(arguments[1])!, windows: Int(arguments[2])!) }
        }
        guard arguments.count >= 3, let windows = Int(arguments[1]), windows >= 4 else {
            print("Run it with e2e.sh --speed <windows, at least 4>.")
            exit(2)
        }
        guard CGPreflightPostEventAccess() else {
            print("This terminal can't press keys: turn it on in System Settings › Privacy & Security › Accessibility.")
            exit(2)
        }
        Thread.detachNewThread {
            do {
                let apps = windows < 12 ? 2 : 6
                let helpers = try Helpers(apps: apps, windowsEach: windows / apps)
                usleep(1_500_000)
                for app in arguments.dropFirst(2) {
                    print("\n\(app), \(windows / apps * apps) test windows and yours:")
                    try Speed(segue: URL(fileURLWithPath: app), data: URL(fileURLWithPath: arguments[0]), helpers: helpers).run()
                }
                helpers.quit()
                exit(0)
            } catch {
                print("Failed: \(error)")
                exit(1)
            }
        }
        // Keeps the list of running apps and the one in front current.
        MainActor.assumeIsolated {
            NSApplication.shared.setActivationPolicy(.accessory)
            NSApplication.shared.run()
        }
    }
}
