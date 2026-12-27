import Combine
import Foundation

/// Mono and headphone EQ, remembered for each output device (by UID). Off until someone adds the buttons in
/// Settings › Advanced. `RoutingManager` applies them.
final class DeviceEffects: ObservableObject {
    static let shared = DeviceEffects()

    typealias SavedProfile = DeviceEffectsFile.SavedProfile
    typealias Setting = DeviceEffectsFile.Setting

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
        settings = DeviceEffectsFile.load()
    }

    /// What to do to sound on this device; nil for nothing.
    func effect(for uid: String) -> SoundEffect? { problems[uid] == nil ? wanted(for: uid) : nil }

    private func wanted(for uid: String) -> SoundEffect? {
        guard let s = settings[uid] else { return nil }
        let effect = SoundEffect(isMono: showsMono && s.isMono, eq: showsEQ && s.isEQOn ? s.chosen : nil)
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

    func profiles(for uid: String) -> [SavedProfile] { settings[uid]?.profiles ?? [] }
    func chosenID(for uid: String) -> UUID? { settings[uid]?.chosenID }

    // These go by what the button shows, so a click after a problem tries again. Only the clicked one comes on then.
    func toggleMono(_ device: AudioDevice) {
        let isOn = !isMono(device), eq = isEQOn(device)
        try? change(device.uid, device.name) { $0.isMono = isOn; $0.isEQOn = eq }
    }
    func toggleEQ(_ device: AudioDevice) {
        let isOn = !isEQOn(device), mono = isMono(device)
        try? change(device.uid, device.name) { $0.isEQOn = $0.chosen != nil && isOn; $0.isMono = mono }
    }

    /// Adds profiles. `use` also chooses the first of them and turns EQ on, as picking one in the menu does.
    func add(_ profiles: [EQProfile], uid: String, name: String, use: Bool = false) throws {
        try change(uid, name) { setting in
            let ids = profiles.map { setting.add($0) }
            if use, let first = ids.first { setting.chosenID = first; setting.isEQOn = true }
        }
    }
    /// `turnOn`: from the menu, where picking a profile means wanting to hear it.
    func choose(_ id: UUID, uid: String, turnOn: Bool = false) {
        try? change(uid) { if turnOn { $0.isEQOn = true }; $0.chosenID = id }
    }
    func remove(_ id: UUID, uid: String) { try? change(uid) { $0.remove(id) } }
    func rename(_ id: UUID, uid: String, to name: String) { try? change(uid) { $0.rename(id, to: name) } }

    /// Applies the change even if saving it fails; then it only lasts until OpenAux quits.
    private func change(_ uid: String, _ name: String? = nil, _ edit: (inout Setting) -> Void) throws {
        var setting = settings[uid] ?? Setting()
        edit(&setting)
        if let name { setting.name = name }
        problems[uid] = nil
        settings[uid] = setting.isMono || !setting.profiles.isEmpty ? setting : nil
        defer { changed?() }
        if !Demo.isOn { try DeviceEffectsFile.save(settings) }
    }
}
