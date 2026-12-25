import AppKit
import CoreServices
import Darwin
import SegueCore

/// Reads and switches browser tabs for search through Apple Events, by
/// running `osascript` in the background so a slow browser never holds up Segue. Tabs are
/// kept in memory only.
///
/// Opening the launcher never makes macOS ask whether Segue may control a browser: that
/// question is a system dialog that would cover the launcher and swallow what you type. Only
/// browsers already allowed are read; one macOS hasn't asked about yet waits in
/// `awaitingConsent` until you choose Allow… in Settings (`ask`).
@MainActor
public final class BrowserTabService {
    public private(set) var tabs: [BrowserTabs.Tab] = []
    /// Called on the main thread when a read finishes with different tabs.
    public var onChange: (() -> Void)?
    /// Off: no browser is asked, and the tabs are forgotten.
    public var isEnabled = true {
        didSet {
            // Switching it back on gives a browser that timed out another try.
            if isEnabled {
                timedOut = [:]
            } else {
                setAwaiting([])
                byBrowser = [:]
                if !tabs.isEmpty {
                    tabs = []
                    onChange?()
                }
            }
        }
    }

    private var byBrowser: [String: [BrowserTabs.Tab]] = [:]
    private var reading: Set<String> = []
    private var asking = false
    /// Browsers that refused (Segue isn't allowed to control them): not asked again until
    /// relaunch, so a refusal costs nothing.
    private var refused: Set<String> = []
    /// Browsers whose read timed out, with when: skipped for a while, so a browser that hangs
    /// isn't asked again at every launcher open.
    private var timedOut: [String: ContinuousClock.Instant] = [:]
    private static let timeoutBackoff: Duration = .seconds(300)

    /// Running browsers macOS hasn't asked about yet: their tabs aren't searched until you
    /// allow them (Settings › Launcher). Updated by `refresh` and `ask`.
    public private(set) var awaitingConsent: [BrowserTabs.Browser] = []
    /// Called on the main thread when `awaitingConsent` changes.
    public var onConsentChange: (() -> Void)?

    public init() {}

    /// What macOS says about Segue sending Apple Events to a browser.
    enum Permission: Sendable {
        case allowed
        case denied
        /// Not asked yet: asking shows the system dialog.
        case notAsked
        /// The browser isn't running, or the answer couldn't be had.
        case unknown
    }

    /// Asks macOS whether Segue may control `bundleID`, showing the system dialog only when
    /// `ask` is true. Can block for a moment: call it off the main thread.
    nonisolated static func permission(_ bundleID: String, ask: Bool) -> Permission {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return .unknown }
        let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask)
        switch status {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return .unknown
        }
    }

    /// Reads the tabs of every running browser that has tab scripting and that Segue is
    /// already allowed to control. Never shows a permission dialog.
    public func refresh() {
        guard isEnabled else { return }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        // Browsers that quit take their tabs with them.
        let gone = byBrowser.keys.filter { !running.contains($0) }
        if !gone.isEmpty {
            for id in gone { byBrowser[id] = nil }
            publish()
        }
        let now = ContinuousClock.now
        let candidates = BrowserTabs.browsers.filter { browser in
            running.contains(browser.bundleID) && !reading.contains(browser.bundleID) && !refused.contains(browser.bundleID)
                && timedOut[browser.bundleID].map { now - $0 > Self.timeoutBackoff } ?? true
        }
        for browser in candidates { reading.insert(browser.bundleID) }
        let stillRunning = BrowserTabs.browsers.filter { running.contains($0.bundleID) }
        DispatchQueue.global(qos: .userInitiated).async {
            // The silent check first: a browser not asked about yet is left for Settings.
            let answers = candidates.map { ($0, Self.permission($0.bundleID, ask: false)) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.isEnabled else {
                        for (browser, _) in answers { self.reading.remove(browser.bundleID) }
                        return
                    }
                    var waiting = self.awaitingConsent.filter { b in stillRunning.contains(b) }
                    for (browser, permission) in answers {
                        switch permission {
                        case .allowed, .unknown:
                            waiting.removeAll { $0 == browser }
                            self.read(browser)
                        case .notAsked:
                            self.reading.remove(browser.bundleID)
                            if !waiting.contains(browser) { waiting.append(browser) }
                            Log.app.info("tabs: \(browser.name, privacy: .public) not asked about yet; waiting for Allow… in Settings")
                        case .denied:
                            self.reading.remove(browser.bundleID)
                            waiting.removeAll { $0 == browser }
                            self.refused.insert(browser.bundleID)
                            Log.app.info("tabs: \(browser.name, privacy: .public) isn't allowed (Automation)")
                        }
                    }
                    self.setAwaiting(waiting)
                }
            }
        }
    }

    /// Settings › Allow…: asks macOS about each browser waiting, one dialog each, then reads
    /// the ones allowed.
    public func ask(completion: (@MainActor () -> Void)? = nil) {
        let browsers = awaitingConsent
        guard !asking, !browsers.isEmpty else { completion?(); return }
        asking = true
        DispatchQueue.global(qos: .userInitiated).async {
            let answers = browsers.map { ($0, Self.permission($0.bundleID, ask: true)) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.asking = false
                    var waiting = self.awaitingConsent
                    for (browser, permission) in answers {
                        Log.app.info("tabs: asked about \(browser.name, privacy: .public): \(String(describing: permission), privacy: .public)")
                        switch permission {
                        case .allowed:
                            waiting.removeAll { $0 == browser }
                            self.refused.remove(browser.bundleID)
                            if self.isEnabled, !self.reading.contains(browser.bundleID) {
                                self.reading.insert(browser.bundleID)
                                self.read(browser)
                            }
                        case .denied:
                            waiting.removeAll { $0 == browser }
                            self.refused.insert(browser.bundleID)
                        case .notAsked, .unknown: break
                        }
                    }
                    self.setAwaiting(waiting)
                    completion?()
                }
            }
        }
    }

    private func setAwaiting(_ browsers: [BrowserTabs.Browser]) {
        guard browsers != awaitingConsent else { return }
        awaitingConsent = browsers
        onConsentChange?()
    }

    /// Reads one allowed browser's tabs. `reading` already holds it.
    private func read(_ browser: BrowserTabs.Browser) {
        let script = BrowserTabs.listScript(browser)
        let start = ContinuousClock.now
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.run(script, timeout: 20).map { BrowserTabs.parseWithCounts($0, browser: browser) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.reading.remove(browser.bundleID)
                    let ms = fmt((ContinuousClock.now - start).milliseconds)
                    switch result {
                    case .success(let parsed):
                        self.timedOut[browser.bundleID] = nil
                        Log.app.info("tabs: \(parsed.tabs.count) from \(browser.name, privacy: .public) (\(parsed.windows) windows, \(parsed.totalTabs) tabs, the shown ones left out) in \(ms, privacy: .public) ms")
                        guard self.isEnabled, parsed.tabs != self.byBrowser[browser.bundleID] ?? [] else { return }
                        self.byBrowser[browser.bundleID] = parsed.tabs
                        self.publish()
                    case .failure(let error):
                        if error.notAllowed { self.refused.insert(browser.bundleID) }
                        if error.timedOut { self.timedOut[browser.bundleID] = .now }
                        Log.app.info("tabs: \(browser.name, privacy: .public) \(error.notAllowed ? "isn't allowed (Automation)" : "failed: \(error.message)", privacy: .public)")
                    }
                }
            }
        }
    }

    /// Shows the tab and brings its window and browser forward.
    public func switchTo(_ tab: BrowserTabs.Tab, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        let script = BrowserTabs.switchScript(tab)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.run(script, timeout: 5)
            if case .failure(let error) = result {
                Log.app.error("tabs: switching in \(tab.browser.name, privacy: .public) failed: \(error.message, privacy: .public)")
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion((try? result.get()) != nil) } }
        }
    }

    private func publish() {
        tabs = BrowserTabs.browsers.flatMap { byBrowser[$0.bundleID] ?? [] }
        onChange?()
    }

    struct ScriptError: Error {
        var message: String
        /// errAEEventNotPermitted (-1743): the owner said no, or hasn't been asked.
        var notAllowed: Bool { message.contains("-1743") || message.localizedCaseInsensitiveContains("not allowed") }
        var timedOut: Bool { message.hasPrefix("timed out") }
    }

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }

    /// Runs JavaScript for Automation with `osascript`, which macOS counts as Segue's request.
    nonisolated static func run(_ script: String, timeout: TimeInterval) -> Result<String, ScriptError> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", script]
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return .failure(ScriptError(message: error.localizedDescription)) }
        // Drain both pipes concurrently so neither buffer can fill and stall osascript.
        let stdoutBox = DataBox(), stderrBox = DataBox()
        let reader = DispatchQueue.global(qos: .userInitiated)
        let group = DispatchGroup()
        group.enter()
        reader.async {
            stdoutBox.data = out.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        reader.async {
            stderrBox.data = err.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if done.wait(timeout: .now() + 0.5) == .timedOut && process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                _ = done.wait(timeout: .now() + 0.5)
            }
            _ = group.wait(timeout: .now() + .milliseconds(500))
            return .failure(ScriptError(message: "timed out after \(Int(timeout)) s"))
        }
        // The boxes are only read once both readers are done; output that's still coming
        // (something else holding a pipe open) is a failure, not an empty tab list.
        guard group.wait(timeout: .now() + 1) == .success else {
            return .failure(ScriptError(message: "osascript's output didn't finish"))
        }
        guard process.terminationStatus == 0 else {
            let message = String(data: stderrBox.data, encoding: .utf8) ?? "exit \(process.terminationStatus)"
            return .failure(ScriptError(message: message.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return .success(String(data: stdoutBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }
}
