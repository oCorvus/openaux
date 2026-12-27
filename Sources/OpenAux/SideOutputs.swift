import AudioToolbox
import Combine
import CoreAudio
import Foundation

/// Outputs that apps play to besides the Mac's own output, with their system volumes. The main slider can't reach
/// those, so an app sent to one that is turned down would stay silent. The menu shows a slider for each.
/// OpenAux never changes these volumes by itself.
final class SideOutputs: ObservableObject {
    static let shared = SideOutputs()

    struct Output: Identifiable, Equatable {
        var id: String { device.uid }
        let device: AudioDevice
        var volume: Float
        var isMuted: Bool
        var isAtZero: Bool { volume < 0.005 }
    }

    @Published private(set) var outputs: [Output] = []
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var changes: AnyCancellable?

    private init() {
        let routing = RoutingManager.shared, audio = AudioManager.shared
        let changed: [AnyPublisher<Void, Never>] = [
            routing.$apps.map { _ in }.eraseToAnyPublisher(),
            routing.$targets.map { _ in }.eraseToAnyPublisher(),
            routing.$muted.map { _ in }.eraseToAnyPublisher(),
            // Not on every step while a slider is dragged.
            routing.$volumes.map { Set($0.filter { $0.value != 1 }.keys) }.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
            audio.$devices.map { _ in }.eraseToAnyPublisher(),
            audio.$defaultID.map { _ in }.eraseToAnyPublisher(),
        ]
        // These publish just before they change, so look a moment later.
        changes = Publishers.MergeMany(changed).receive(on: DispatchQueue.main).sink { [weak self] in self?.update() }
        update()
    }

    func update() {
        let audio = AudioManager.shared
        let devices = RoutingManager.shared.sideDevices(besides: audio.defaultID, of: audio.devices)
            .filter { Demo.isOn || $0.canSetVolume }
        let new = devices.map { Demo.isOn ? Output(device: $0, volume: Demo.sideVolume, isMuted: Demo.isSideMuted)
            : Output(device: $0, volume: $0.volume, isMuted: $0.isMuted) }
        if new.map(\.device.id) != outputs.map(\.device.id) { listen(to: Demo.isOn ? [] : devices.map(\.id)) }
        if new != outputs { outputs = new }
    }

    func setVolume(_ value: Float, of output: Output) {
        output.device.setVolume(value)
        if value > 0, output.isMuted { output.device.setMuted(false) }
        AudioManager.shared.rememberVolume(value, of: output.device)
        change(output) { $0.volume = value; if value > 0 { $0.isMuted = false } }
    }

    func toggleMute(_ output: Output) {
        output.device.setMuted(!output.isMuted)
        change(output) { $0.isMuted = $0.device.isMuted }
    }

    private func change(_ output: Output, _ edit: (inout Output) -> Void) {
        guard let i = outputs.firstIndex(where: { $0.id == output.id }) else { return }
        edit(&outputs[i])
    }

    /// Follows changes made elsewhere, such as in System Settings.
    private func listen(to ids: [AudioObjectID]) {
        for (id, address, block) in listeners {
            var a = address
            AudioObjectRemovePropertyListenerBlock(id, &a, .main, block)
        }
        listeners.removeAll()
        for id in ids {
            for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                var address = CA.address(selector, scope: kAudioObjectPropertyScopeOutput)
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.update() }
                if AudioObjectAddPropertyListenerBlock(id, &address, .main, block) == noErr { listeners.append((id, address, block)) }
            }
        }
    }
}
