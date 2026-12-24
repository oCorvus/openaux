import Foundation

/// Fades from an app's old routes to its new one the moment the new one plays. Watches from its own thread:
/// the main thread is often busy redrawing the menu right after a click, which used to add about 0.1 s.
final class HandOver {
    private static let queue = DispatchQueue(label: "handover", qos: .userInteractive)
    private let new: Route
    private let old: [Route]
    private let hold: TimeInterval
    private let deadline = Date().addingTimeInterval(3)
    private let lock = NSLock()
    private var isCancelled = false
    private var hasFinished = false

    /// `hold`: how much later the new device is heard (Bluetooth), so the old one plays on for that long.
    init(to new: Route, from old: [Route], hold: TimeInterval) {
        self.new = new; self.old = old; self.hold = hold
        watch()
    }

    /// The new route is playing and the old ones are fading out.
    var isDone: Bool { lock.lock(); defer { lock.unlock() }; return hasFinished }

    /// Call when the new route is itself replaced or stopped. Nothing fades after this returns.
    func cancel() { lock.lock(); isCancelled = true; lock.unlock() }

    private func watch() {
        Self.queue.asyncAfter(deadline: .now() + 0.002) { [self] in
            lock.lock(); defer { lock.unlock() }
            guard !isCancelled else { return }
            guard new.isRunning else {
                if Date() < deadline { watch() } // later than that, RoutingManager takes over
                return
            }
            new.fadeIn()
            if hold > 0 { Self.queue.asyncAfter(deadline: .now() + hold) { [self] in finish() } } else { fadeOutOld() }
        }
    }

    private func finish() {
        lock.lock(); defer { lock.unlock() }
        if !isCancelled { fadeOutOld() }
    }

    private func fadeOutOld() {
        old.forEach { $0.fadeOut() }
        hasFinished = true
    }
}
