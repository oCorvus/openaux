import AudioToolbox
import CoreAudio
import Foundation

struct AudioDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let transportType: UInt32

    var isBluetooth: Bool {
        transportType == kAudioDeviceTransportTypeBluetooth
            || transportType == kAudioDeviceTransportTypeBluetoothLE
    }

    /// Headphones in the Mac's 3.5 mm jack: the built-in output with its "headphones" data source.
    var isHeadphoneJack: Bool {
        guard transportType == kAudioDeviceTransportTypeBuiltIn else { return false }
        if Demo.isOn { return Demo.info[id]?.headphoneJack ?? false }
        let addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource,
                                              mScope: kAudioObjectPropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        if let source = CA.get(id, addr, default: UInt32(0)), source == 0x6864_706E { return true } // 'hdpn'
        return name.lowercased().contains("headphone")
    }

    /// Crossfeed is for headphones. Speakers and screens do it by themselves, in the room. An audio interface or a
    /// USB device may have headphones plugged in, so those count.
    var canCrossfeed: Bool {
        switch transportType {
        case kAudioDeviceTransportTypeBuiltIn: return isHeadphoneJack
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeAirPlay: return false
        default: return true
        }
    }

    /// Software devices such as BlackHole or Teams Audio.
    var isVirtual: Bool {
        transportType == kAudioDeviceTransportTypeVirtual || transportType == kAudioDeviceTransportTypeAggregate
            || transportType == kAudioDeviceTransportTypeAutoAggregate || transportType == kAudioDeviceTransportTypeUnknown
    }

    var symbolName: String {
        if isBluetooth {
            let n = name.lowercased()
            if n.contains("airpods max") { return "airpodsmax" }
            if n.contains("airpods pro") { return "airpodspro" }
            if n.contains("airpods") { return "airpods" }
            if n.contains("beats") { return "beats.headphones" }
            return "headphones"
        }
        switch transportType {
        case kAudioDeviceTransportTypeBuiltIn: return isHeadphoneJack ? "headphones" : "laptopcomputer"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeUSB: return "cable.connector"
        case _ where isVirtual: return "waveform"
        default: return "hifispeaker"
        }
    }
}

/// A paired Bluetooth audio device the user wants to see in the lists even while it isn't connected.
struct PinnedDevice: Codable, Identifiable, Hashable {
    var id: String { address }
    /// 12 hex digits, upper case.
    let address: String
    let name: String
    let hasMic: Bool
}

extension AudioDevice {
    /// Bluetooth address of a Bluetooth device (macOS puts it in the UID).
    var bluetoothAddress: String? { isBluetooth ? BatteryMonitor.address(in: uid) : nil }

    /// All devices that can play sound, sorted by name. Hidden devices are skipped.
    static func allOutputDevices() -> [AudioDevice] { all(scope: kAudioObjectPropertyScopeOutput) }

    /// All devices that can record (microphones), sorted by name.
    static func allInputDevices() -> [AudioDevice] { all(scope: kAudioObjectPropertyScopeInput) }

    private static func all(scope: AudioObjectPropertyScope) -> [AudioDevice] {
        let ids = CA.getArray(CA.system, CA.address(kAudioHardwarePropertyDevices), of: AudioObjectID.self)
        return ids.compactMap { AudioDevice(id: $0, scope: scope) }
            .filter { !$0.uid.hasPrefix(AppRoute.uidPrefix) } // our own routing devices
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Sample device for demo mode (no Core Audio object behind it).
    init(demoID: AudioObjectID, name: String, transport: UInt32) {
        id = demoID; uid = "demo.\(demoID)"; self.name = name; transportType = transport
    }

    /// Stand-in for a kept Bluetooth device that isn't connected, so it gets the same icon as when it is.
    init(disconnected pin: PinnedDevice) {
        id = AudioObjectID(kAudioObjectUnknown); uid = pin.address; name = pin.name
        transportType = kAudioDeviceTransportTypeBluetooth
    }

    init?(id: AudioObjectID, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) {
        if Demo.isOn {
            guard let d = Demo.device(id) else { return nil }
            self = d
            return
        }
        let streams = CA.getArray(
            id, CA.address(kAudioDevicePropertyStreams, scope: scope),
            of: AudioStreamID.self)
        guard !streams.isEmpty,
              let uid = CA.string(id, kAudioDevicePropertyDeviceUID),
              let name = CA.string(id, kAudioObjectPropertyName) else { return nil }
        if let hidden: UInt32 = CA.get(id, CA.address(kAudioDevicePropertyIsHidden), default: 0), hidden != 0 {
            return nil
        }
        self.id = id
        self.uid = uid
        self.name = name
        self.transportType = CA.get(id, CA.address(kAudioDevicePropertyTransportType), default: UInt32(0)) ?? 0
    }

    static func defaultOutputID() -> AudioObjectID? {
        if Demo.isOn { return Demo.defaultOutput }
        return CA.get(CA.system, CA.address(kAudioHardwarePropertyDefaultOutputDevice), default: AudioObjectID(0))
    }

    @discardableResult
    static func setDefaultOutput(_ id: AudioObjectID, includeAlerts: Bool = true) -> Bool {
        let ok = CA.set(CA.system, CA.address(kAudioHardwarePropertyDefaultOutputDevice), id) == noErr
        if includeAlerts {
            CA.set(CA.system, CA.address(kAudioHardwarePropertyDefaultSystemOutputDevice), id)
        }
        return ok
    }

    static func defaultInputID() -> AudioObjectID? {
        if Demo.isOn { return Demo.defaultInput }
        return CA.get(CA.system, CA.address(kAudioHardwarePropertyDefaultInputDevice), default: AudioObjectID(0))
    }

    @discardableResult
    static func setDefaultInput(_ id: AudioObjectID) -> Bool {
        CA.set(CA.system, CA.address(kAudioHardwarePropertyDefaultInputDevice), id) == noErr
    }

    /// How long after OpenAux plays something it leaves this device, as far as macOS knows, in seconds.
    var outputLatency: TimeInterval {
        let scope = kAudioObjectPropertyScopeOutput
        var frames = CA.get(id, CA.address(kAudioDevicePropertyLatency, scope: scope), default: UInt32(0)) ?? 0
        if let stream = CA.getArray(id, CA.address(kAudioDevicePropertyStreams, scope: scope), of: AudioStreamID.self).first {
            frames += CA.get(stream, CA.address(kAudioStreamPropertyLatency), default: UInt32(0)) ?? 0
        }
        let rate = sampleRate
        return rate > 0 ? Double(frames) / rate : 0
    }

    // MARK: Sample rate

    private static let rateAddress = CA.address(kAudioDevicePropertyNominalSampleRate)

    /// Current sample rate in Hz, read live.
    var sampleRate: Double {
        if Demo.isOn { return Demo.info[id]?.rate ?? 0 }
        return CA.get(id, Self.rateAddress, default: Float64(0)) ?? 0
    }

    /// Rates the device supports (continuous ranges are reduced to common studio rates).
    var availableSampleRates: [Double] {
        if Demo.isOn { return Demo.info[id]?.rates ?? [] }
        let ranges = CA.getArray(id, CA.address(kAudioDevicePropertyAvailableNominalSampleRates), of: AudioValueRange.self)
        let common: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
        var rates = Set<Double>()
        for r in ranges {
            if r.mMinimum == r.mMaximum { rates.insert(r.mMinimum) }
            else { common.filter { $0 >= r.mMinimum && $0 <= r.mMaximum }.forEach { rates.insert($0) } }
        }
        return rates.sorted()
    }

    var canSetSampleRate: Bool { availableSampleRates.count > 1 && (Demo.isOn || CA.isSettable(id, Self.rateAddress)) }

    func setSampleRate(_ rate: Double) { CA.set(id, Self.rateAddress, Float64(rate)) }

    /// "48 kHz", "44.1 kHz".
    static func formatKHz(_ rate: Double) -> String {
        guard rate > 0 else { return "" }
        let khz = rate / 1000
        return (khz == khz.rounded() ? "\(Int(khz))" : String(format: "%.1f", khz)) + " kHz"
    }

    // MARK: Volume and mute

    private static let volumeAddress = CA.address(
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioObjectPropertyScopeOutput)
    private static let muteAddress = CA.address(kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput)

    var canSetVolume: Bool { CA.isSettable(id, Self.volumeAddress) }

    var volume: Float { CA.get(id, Self.volumeAddress, default: Float32(0)) ?? 0 }

    func setVolume(_ newValue: Float) {
        CA.set(id, Self.volumeAddress, Float32(min(max(newValue, 0), 1)))
    }

    var isMuted: Bool {
        (CA.get(id, Self.muteAddress, default: UInt32(0)) ?? 0) != 0
    }

    func setMuted(_ muted: Bool) {
        guard CA.isSettable(id, Self.muteAddress) else { return }
        CA.set(id, Self.muteAddress, UInt32(muted ? 1 : 0))
    }
}
