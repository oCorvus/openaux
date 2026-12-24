import CoreAudio
import Foundation

/// Remembers when an app last started playing: that's when macOS's AirPods switching moves the output by itself.
/// Works on its own queue, because asking Core Audio about every app can take tens of milliseconds.
final class PlaybackStarts {
    /// Apps restart when the output changes; those starts don't count.
    static let restartTime: TimeInterval = 2
    private let queue = DispatchQueue(label: "playback-starts", qos: .userInitiated)
    private let lock = NSLock()
    private var lastStart = Date.distantPast
    private var lastOutputChange = Date.distantPast
    // Used on `queue` only.
    private var playing: [AudioObjectID: Bool] = [:]
    private var listeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var listListener: AudioObjectPropertyListenerBlock?
    private static let list = CA.address(kAudioHardwarePropertyProcessObjectList)
    private static let isPlaying = CA.address(kAudioProcessPropertyIsRunningOutput)

    var last: Date { lock.lock(); defer { lock.unlock() }; return lastStart }

    func outputChanged() { lock.lock(); lastOutputChange = Date(); lock.unlock() }

    /// Also call when macOS's audio service restarts, which forgets all listeners.
    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.removeListeners()
            var address = Self.list
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.updateList(counts: true) }
            if AudioObjectAddPropertyListenerBlock(CA.system, &address, self.queue, block) == noErr { self.listListener = block }
            self.updateList(counts: false)
        }
    }

    private func updateList(counts: Bool) {
        let own = ProcessInfo.processInfo.processIdentifier
        let ids = CA.getArray(CA.system, Self.list, of: AudioObjectID.self)
        for id in Set(playing.keys).subtracting(ids) { playing[id] = nil; unlisten(id) }
        for id in ids where playing[id] == nil {
            playing[id] = false
            guard CA.get(id, CA.address(kAudioProcessPropertyPID), default: pid_t(0)) != own else { continue }
            var address = Self.isPlaying
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.check(id, counts: true) }
            if AudioObjectAddPropertyListenerBlock(id, &address, queue, block) == noErr { listeners[id] = block }
            check(id, counts: counts)
        }
    }

    private func check(_ id: AudioObjectID, counts: Bool) {
        guard let before = playing[id] else { return }
        let now = AudioApp.isPlaying([id])
        playing[id] = now
        guard now, !before, counts else { return }
        lock.lock(); defer { lock.unlock() }
        if Date().timeIntervalSince(lastOutputChange) > Self.restartTime { lastStart = Date() }
    }

    private func unlisten(_ id: AudioObjectID) {
        guard let block = listeners.removeValue(forKey: id) else { return }
        var address = Self.isPlaying
        AudioObjectRemovePropertyListenerBlock(id, &address, queue, block)
    }

    private func removeListeners() {
        Array(listeners.keys).forEach(unlisten)
        playing.removeAll()
        guard let block = listListener else { return }
        var address = Self.list
        AudioObjectRemovePropertyListenerBlock(CA.system, &address, queue, block)
        listListener = nil
    }

    deinit { removeListeners() }
}
