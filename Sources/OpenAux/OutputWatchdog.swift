import CoreAudio
import Foundation

/// Detects the "right device is selected but nothing comes out" failure and tries to fix it.
///
/// Signal: an app is playing to the current output, yet that device isn't running (or isn't alive).
/// Fix 1: re-select the device (briefly switch to the built-in output and back), which usually
/// un-sticks Bluetooth. If that doesn't help twice in a row, suggest Reset Audio.
final class OutputWatchdog {
    var onStatus: ((String?, Bool) -> Void)?
    /// Asked before switching away and back, so all automatic switches share one limit.
    var maySwitch: () -> Bool = { true }
    private var timer: Timer?
    private var stuckSince: Date?
    private var lastRecovery = Date.distantPast
    private var failedRecoveries = 0

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.check() }
    }

    private func check() {
        guard let outID = AudioDevice.defaultOutputID(), outID != 0 else { return }
        let alive = (CA.get(outID, CA.address(kAudioDevicePropertyDeviceIsAlive), default: UInt32(1)) ?? 1) != 0
        let running = (CA.get(outID, CA.address(kAudioDevicePropertyDeviceIsRunningSomewhere), default: UInt32(1)) ?? 1) != 0
        let stuck = !alive || (!running && someoneIsPlaying(to: outID))

        guard stuck else {
            if stuckSince != nil { onStatus?(nil, false) }
            stuckSince = nil
            failedRecoveries = 0
            return
        }
        let since = stuckSince ?? Date()
        stuckSince = since
        // Give the device a moment (Bluetooth can take a few seconds to start), then act at most every 20 s.
        guard Date().timeIntervalSince(since) > 4, Date().timeIntervalSince(lastRecovery) > 20 else { return }
        lastRecovery = Date()

        if failedRecoveries >= 2 {
            onStatus?(L("Sound seems stuck. Try Reset Audio."), true)
            return
        }
        failedRecoveries += 1
        onStatus?(L("No sound reaching your output. Reconnecting…"), false)
        reselect(outID)
    }

    /// Is any app currently playing to this device?
    private func someoneIsPlaying(to device: AudioObjectID) -> Bool {
        let processes = CA.getArray(CA.system, CA.address(kAudioHardwarePropertyProcessObjectList), of: AudioObjectID.self)
        return processes.contains { p in
            guard (CA.get(p, CA.address(kAudioProcessPropertyIsRunningOutput), default: UInt32(0)) ?? 0) != 0 else { return false }
            let devices = CA.getArray(p, CA.address(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput),
                                      of: AudioObjectID.self)
            return devices.contains(device)
        }
    }

    private func reselect(_ device: AudioObjectID) {
        guard let builtIn = AudioDevice.allOutputDevices().first(where: {
            $0.transportType == kAudioDeviceTransportTypeBuiltIn && $0.id != device
        }), maySwitch() else { return }
        AudioDevice.setDefaultOutput(builtIn.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            AudioDevice.setDefaultOutput(device)
        }
    }
}
