import Foundation

/// A thread with its own run loop for every Accessibility call and observer, so a slow or
/// frozen app never blocks the main thread.
final class AXThread: Thread, @unchecked Sendable {
    private let ready = DispatchSemaphore(value: 0)
    private(set) var runLoop: CFRunLoop!

    override init() {
        super.init()
        name = "Segue Accessibility"
        qualityOfService = .userInteractive
        start()
        ready.wait()
    }

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        // A source keeps the run loop alive while nothing else is scheduled.
        RunLoop.current.add(NSMachPort(), forMode: .default)
        ready.signal()
        while !isCancelled {
            RunLoop.current.run(mode: .default, before: .distantFuture)
        }
    }

    /// Runs `block` on this thread.
    func perform(_ block: @escaping () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }

    /// Runs `block` on this thread after `delay` seconds.
    func perform(after delay: TimeInterval, _ block: @escaping () -> Void) {
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { _ in block() }
        CFRunLoopAddTimer(runLoop, timer, .defaultMode)
    }

    /// Runs `block` on this thread and waits up to `timeout` seconds. Returns false on timeout
    /// so a frozen app can't hang quit forever; the block still runs later if the process
    /// lives. Every Accessibility call times out after 0.25 s, so work already queued ahead
    /// normally finishes well inside the default. Safe if already on this thread.
    @discardableResult
    func sync(timeout: TimeInterval = 10, _ block: @escaping () -> Void) -> Bool {
        if Thread.current === self {
            block()
            return true
        }
        let done = DispatchSemaphore(value: 0)
        perform {
            block()
            done.signal()
        }
        let ok = done.wait(timeout: .now() + timeout) == .success
        if !ok { Log.app.error("Accessibility thread sync timed out after \(Int(timeout)) s") }
        return ok
    }

    /// Stops the thread's run loop.
    func stop() {
        cancel()
        if let runLoop { CFRunLoopStop(runLoop) }
    }
}
