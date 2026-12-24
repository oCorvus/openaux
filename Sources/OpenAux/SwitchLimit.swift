import Foundation

/// Caps how often OpenAux may change a default device by itself. macOS's automatic AirPods switching takes the
/// sound back whenever an app starts playing, and every switch restarts the apps, so insisting never ends.
struct SwitchLimit {
    static let most = 2
    static let window: TimeInterval = 60
    private var times: [Date] = []

    /// Counts `changes` and returns true, or returns false when that would be too many.
    mutating func allow(_ changes: Int = 1, now: Date = Date()) -> Bool {
        times.removeAll { now.timeIntervalSince($0) > Self.window }
        guard times.count + changes <= Self.most else { return false }
        times += Array(repeating: now, count: changes)
        return true
    }

    /// The user picked a device: that always goes ahead and starts the count again.
    mutating func reset() { times.removeAll() }
}
