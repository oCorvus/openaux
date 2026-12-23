import CoreAudio
import Foundation

/// Keeps a microphone open (discarding the audio) so it's already awake when an app needs it.
/// For AirPods this removes the multi-second delay before dictation starts, but it holds them in
/// Bluetooth "call" mode, which lowers playback quality for as long as it's on.
final class MicHolder {
    private var running: [String: (device: AudioObjectID, proc: AudioDeviceIOProcID)] = [:]

    /// Make the set of open mics match `uids`, using the devices currently connected.
    func sync(uids: Set<String>, inputs: [AudioDevice]) {
        for (uid, entry) in running {
            let stillWanted = uids.contains(uid) && inputs.contains { $0.uid == uid && $0.id == entry.device }
            if !stillWanted { close(uid) }
        }
        for uid in uids where running[uid] == nil {
            guard let device = inputs.first(where: { $0.uid == uid }) else { continue }
            var proc: AudioDeviceIOProcID?
            // Empty callback: we only need the device running, not the audio.
            guard AudioDeviceCreateIOProcIDWithBlock(&proc, device.id, nil, { _, _, _, _, _ in }) == noErr,
                  let proc else { continue }
            if AudioDeviceStart(device.id, proc) == noErr {
                running[uid] = (device.id, proc)
            } else {
                AudioDeviceDestroyIOProcID(device.id, proc)
            }
        }
    }

    func closeAll() { for uid in running.keys { close(uid) } }

    private func close(_ uid: String) {
        guard let entry = running.removeValue(forKey: uid) else { return }
        AudioDeviceStop(entry.device, entry.proc)
        AudioDeviceDestroyIOProcID(entry.device, entry.proc)
    }
}
