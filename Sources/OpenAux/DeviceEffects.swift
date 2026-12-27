import Combine
import Foundation

/// Mono and headphone EQ, remembered for each output device (by UID). Off until someone adds the buttons in
/// Settings › Advanced. `RoutingManager` applies them.
final class DeviceEffects: ObservableObject {
    static let shared = DeviceEffects()

    struct Setting: Codable, Equatable {
        var isMono = false
        var isEQOn = false
        var profile: EQProfile?
        /// The device's name, to list it while it isn't connected.
        var name = ""
    }

    /// The buttons in the menu. Hiding a button also stops what it does; the devices keep their settings.
    @Published var showsMono: Bool { didSet { UserDefaults.standard.set(showsMono, forKey: "monoButton"); retry() } }
    @Published var showsEQ: Bool { didSet { UserDefaults.standard.set(showsEQ, forKey: "eqButton"); retry() } }
    @Published private(set) var settings: [String: Setting] = [:]
    /// Devices where it didn't work, and why. Their buttons are off until someone tries again.
    @Published private(set) var problems: [String: String] = [:]
    /// Called after every change.
    var changed: (() -> Void)?

    private init() {
        if Demo.isOn {
            showsMono = Demo.effects; showsEQ = Demo.effects
            settings = Demo.effectSettings
            if Demo.isBlocked { setProblemEverywhere(RouteError.blocked.localizedDescription) }
            return
        }
        showsMono = UserDefaults.standard.bool(forKey: "monoButton")
        showsEQ = UserDefaults.standard.bool(forKey: "eqButton")
        if let data = UserDefaults.standard.data(forKey: "deviceEffects"),
           let saved = try? JSONDecoder().decode([String: Setting].self, from: data) { settings = saved }
    }

    /// What to do to sound on this device; nil for nothing.
    func effect(for uid: String) -> SoundEffect? { problems[uid] == nil ? wanted(for: uid) : nil }

    private func wanted(for uid: String) -> SoundEffect? {
        guard let s = settings[uid] else { return nil }
        let effect = SoundEffect(isMono: showsMono && s.isMono, eq: showsEQ && s.isEQOn ? s.profile : nil)
        return effect.isEmpty ? nil : effect
    }

    func isMono(_ device: AudioDevice) -> Bool { problems[device.uid] == nil && settings[device.uid]?.isMono ?? false }
    func isEQOn(_ device: AudioDevice) -> Bool { problems[device.uid] == nil && settings[device.uid]?.isEQOn ?? false }
    /// What to tell under the outputs; nil if nothing is wrong, or if nothing is turned on any more.
    func problem(for uid: String) -> String? { wanted(for: uid) == nil ? nil : problems[uid] }

    func setProblem(_ text: String?, uid: String) {
        guard problems[uid] != text else { return }
        problems[uid] = text
        changed?()
    }
    /// For every device that has something turned on.
    func setProblemEverywhere(_ text: String) {
        for uid in settings.keys where effect(for: uid) != nil { problems[uid] = text }
        changed?()
    }
    func retry() { problems = [:]; changed?() }
    func profile(for uid: String) -> EQProfile? { settings[uid]?.profile }

    // These go by what the button shows, so a click after a problem tries again. Only the clicked one comes on then.
    func toggleMono(_ device: AudioDevice) {
        let isOn = !isMono(device), eq = isEQOn(device)
        change(device.uid, device.name) { $0.isMono = isOn; $0.isEQOn = eq }
    }
    func toggleEQ(_ device: AudioDevice) {
        let isOn = !isEQOn(device), mono = isMono(device)
        change(device.uid, device.name) { $0.isEQOn = $0.profile != nil && isOn; $0.isMono = mono }
    }

    /// A first profile starts off, like Mono: only the buttons in the menu change the sound. Replacing one that's on keeps it on.
    func setProfile(_ profile: EQProfile?, uid: String, name: String) {
        change(uid, name) {
            $0.profile = profile
            if profile == nil { $0.isEQOn = false }
        }
    }

    private func change(_ uid: String, _ name: String, _ edit: (inout Setting) -> Void) {
        var setting = settings[uid] ?? Setting()
        edit(&setting)
        setting.name = name
        problems[uid] = nil
        settings[uid] = setting.isMono || setting.profile != nil ? setting : nil
        if !Demo.isOn { UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: "deviceEffects") }
        changed?()
    }
}
