import Foundation
import IOKit.ps

/// Battery levels of connected Bluetooth audio devices (AirPods, Beats, other headphones that report one).
/// Two sources, neither needing Bluetooth permission: `system_profiler SPBluetoothDataType` (has each
/// earbud and the case, but nothing at all for some models, e.g. AirPods Max 2), then macOS's accessory
/// power sources (what `pmset -g accps` prints) for anything still missing.
/// Runs in the background when the menu opens and every few minutes, never on the audio or UI thread.
final class BatteryMonitor: ObservableObject {
    static let shared = BatteryMonitor()

    struct Level: Equatable {
        var main: Int?, left: Int?, right: Int?, `case`: Int?
        /// The number to show: the headphones' own level, or the lower earbud.
        var shown: Int? { main ?? [left, right].compactMap { $0 }.min() }
        var detail: String {
            var parts: [String] = []
            if let left { parts.append(L("Left %@%%", left)) }
            if let right { parts.append(L("Right %@%%", right)) }
            if let c = `case` { parts.append(L("Case %@%%", c)) }
            return parts.isEmpty ? L("Battery %@%%", shown ?? 0) : parts.joined(separator: ", ")
        }
    }

    /// Keyed by Bluetooth address (12 hex digits, upper case) and by device name.
    @Published private(set) var levels: [String: Level] = [:]
    /// Paired headphones and speakers from the same report, connected or not, sorted by name.
    @Published private(set) var pairedAudio: [PinnedDevice] = []
    /// Addresses of everything paired, of any kind. Nil when unknown, e.g. while Bluetooth is off.
    @Published private(set) var pairedAddresses: Set<String>?
    private var isReading = false
    private var timer: Timer?

    private init() {
        #if AUXBAY_DEMO
        if Demo.isOn { levels = Demo.batteries; pairedAudio = Demo.pairedAudio; return }
        #endif
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
    }

    func level(for device: AudioDevice) -> Level? {
        guard device.isBluetooth else { return nil }
        if let address = Self.address(in: device.uid), let level = levels[address] { return level }
        return levels[device.name]
    }

    /// Removed in Bluetooth settings. Only true when a report made with Bluetooth on doesn't list it.
    func isForgotten(_ address: String) -> Bool { pairedAddresses.map { !$0.contains(address) } ?? false }

    func refresh() {
        #if AUXBAY_DEMO
        if Demo.isOn { return }
        #endif
        guard !isReading else { return }
        isReading = true
        DispatchQueue.global(qos: .utility).async {
            // The first source wins where both know a device: it has more detail.
            let report = Self.read()
            let bluetooth = report?.levels
            let power = Self.readPowerSources()
            let result = bluetooth == nil && power.isEmpty ? nil : (bluetooth ?? [:]).merging(power) { first, _ in first }
            DispatchQueue.main.async {
                self.isReading = false
                if let result, result != self.levels { self.levels = result }
                if let paired = report?.paired, paired != self.pairedAudio { self.pairedAudio = paired }
                if let report, report.addresses != self.pairedAddresses { self.pairedAddresses = report.addresses }
            }
        }
    }

    /// First 12 hex digits of a Bluetooth address in any format ("AC-12-…:output", "ac:12:…").
    static func address(in text: String) -> String? {
        let hex = text.uppercased().prefix(17).filter { $0.isHexDigit }
        return hex.count == 12 ? String(hex) : nil
    }

    /// `IOPSCopyPowerSourcesByType` is in IOKit but not in the public headers (the public call returns only
    /// the Mac's own battery), so it's looked up at run time; without it we just have the first source.
    private typealias PowerSourcesFn = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    private static let powerSourcesFn: PowerSourcesFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPSCopyPowerSourcesByType") else { return nil }
        return unsafeBitCast(sym, to: PowerSourcesFn.self)
    }()

    /// Accessory batteries by device name. Only whole-device levels: cases and single earbuds are listed
    /// as separate sources, and the Bluetooth report covers those.
    private static func readPowerSources() -> [String: Level] {
        let accessories: Int32 = 4
        guard let blob = powerSourcesFn?(accessories)?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return [:] }
        var result: [String: Level] = [:]
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  ["Single", "Combined"].contains(info["Part Identifier"] as? String ?? "Single"),
                  let name = info[kIOPSNameKey] as? String,
                  let current = info[kIOPSCurrentCapacityKey] as? Int,
                  let full = info[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            result[name] = Level(main: min(100, current * 100 / full))
        }
        return result
    }

    private static func read() -> (levels: [String: Level], paired: [PinnedDevice], addresses: Set<String>?)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json", "-detailLevel", "basic"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = json["SPBluetoothDataType"] as? [[String: Any]] else { return nil }

        var result: [String: Level] = [:]
        var paired: [String: PinnedDevice] = [:]
        var addresses: Set<String> = []
        let isOn = controllers.contains {
            ($0["controller_properties"] as? [String: Any])?["controller_state"] as? String == "attrib_on"
        }
        for controller in controllers {
            for key in ["device_connected", "device_not_connected"] {
                for (name, value) in (controller[key] as? [[String: Any]] ?? []).joined() {
                    guard let info = value as? [String: Any],
                          let address = (info["device_address"] as? String).flatMap(address(in:)) else { continue }
                    addresses.insert(address)
                    guard let type = info["device_minorType"] as? String, audioTypes.contains(type) else { continue }
                    paired[address] = PinnedDevice(address: address, name: name, hasMic: type != "Speaker")
                }
            }
            for entry in controller["device_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let info = value as? [String: Any] else { continue }
                    func percent(_ key: String) -> Int? {
                        (info[key] as? String).flatMap { Int($0.filter(\.isNumber)) }
                    }
                    let level = Level(main: percent("device_batteryLevelMain") ?? percent("device_batteryLevel"),
                                      left: percent("device_batteryLevelLeft"),
                                      right: percent("device_batteryLevelRight"),
                                      case: percent("device_batteryLevelCase"))
                    guard level.shown != nil else { continue }
                    result[name] = level
                    if let address = (info["device_address"] as? String).flatMap(address(in:)) {
                        result[address] = level
                    }
                }
            }
        }
        return (result, paired.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                isOn ? addresses : nil)
    }

    private static let audioTypes: Set<String> = ["Headphones", "Headset", "Handsfree", "Speaker", "Loudspeaker",
                                                  "Portable Audio", "HiFi Audio"]
}
