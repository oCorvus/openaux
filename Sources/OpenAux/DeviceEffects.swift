import Combine
import Foundation

/// Mono, crossfeed and headphone EQ, remembered for each output device (by UID). Off until someone adds the buttons in
/// Settings › Effects. `RoutingManager` applies them.
final class DeviceEffects: ObservableObject {
    static let shared = DeviceEffects()

    typealias SavedProfile = DeviceEffectsFile.SavedProfile
    typealias Setting = DeviceEffectsFile.Setting

    /// The buttons in the menu. Hiding a button also stops what it does; the devices keep their settings.
    @Published var showsMono: Bool { didSet { UserDefaults.standard.set(showsMono, forKey: "monoButton"); retry() } }
    @Published var showsCrossfeed: Bool { didSet { UserDefaults.standard.set(showsCrossfeed, forKey: "crossfeedButton"); retry() } }
    @Published var showsEQ: Bool { didSet { UserDefaults.standard.set(showsEQ, forKey: "eqButton"); retry() } }
    /// Turns the sound down while crossfeed or EQ is on, so they can't push peaks past full scale. Off to begin with,
    /// as it's noticeably quieter and overs are mostly tiny; the menu tells about them and suggests it.
    @Published var hasHeadroom: Bool { didSet { UserDefaults.standard.set(hasHeadroom, forKey: "usesHeadroom"); changed?() } }
    @Published private(set) var settings: [String: Setting] = [:]
    /// The user's own crossfeeds, for every device.
    @Published private(set) var ownCrossfeeds: [CrossfeedPreset] = []
    /// The one being made or changed in Settings, heard while its window is open.
    @Published private(set) var draft: CrossfeedDraft?
    /// Devices where it didn't work, and why. Their buttons are off until someone tries again.
    @Published private(set) var problems: [String: String] = [:]
    /// Called after every change.
    var changed: (() -> Void)?

    private init() {
        if Demo.isOn {
            showsMono = Demo.effects; showsCrossfeed = Demo.crossfeed; showsEQ = Demo.effects; hasHeadroom = Demo.suggestions.isEmpty
            settings = Demo.effectSettings; ownCrossfeeds = Demo.ownCrossfeeds
            if Demo.isBlocked { setProblemEverywhere(RouteError.blocked.localizedDescription) }
            return
        }
        showsMono = UserDefaults.standard.bool(forKey: "monoButton")
        showsCrossfeed = UserDefaults.standard.bool(forKey: "crossfeedButton")
        showsEQ = UserDefaults.standard.bool(forKey: "eqButton")
        hasHeadroom = UserDefaults.standard.bool(forKey: "usesHeadroom")
        ownCrossfeeds = UserDefaults.standard.data(forKey: "ownCrossfeeds")
            .flatMap { try? JSONDecoder().decode([CrossfeedPreset].self, from: $0) } ?? []
        settings = DeviceEffectsFile.load()
    }

    /// What to do to sound on this device; nil for nothing.
    func effect(for uid: String) -> SoundEffect? { problems[uid] == nil ? wanted(for: uid) : nil }

    private func wanted(for uid: String) -> SoundEffect? {
        let s = settings[uid] ?? Setting()
        var effect = SoundEffect(isMono: showsMono && s.isMono, eq: showsEQ && s.isEQOn ? s.chosen : nil)
        if !effect.isMono, let draft, draft.uid == uid {
            effect.crossfeed = draft.preset.crossfeed
        } else if !effect.isMono, showsCrossfeed, s.isCrossfeedOn, canCrossfeed(uid) {
            effect.crossfeed = crossfeed(for: uid).crossfeed
        }
        return effect.isEmpty ? nil : effect
    }

    func isMono(_ device: AudioDevice) -> Bool { problems[device.uid] == nil && settings[device.uid]?.isMono ?? false }
    /// Also true while Mono pauses it.
    func isCrossfeedOn(_ device: AudioDevice) -> Bool { problems[device.uid] == nil && settings[device.uid]?.isCrossfeedOn ?? false }
    /// Mono makes both sides the same, so there's nothing to cross over.
    func isCrossfeedPaused(_ device: AudioDevice) -> Bool { showsMono && isMono(device) }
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
        for uid in Set(settings.keys).union([draft?.uid].compactMap { $0 }) where effect(for: uid) != nil { problems[uid] = text }
        changed?()
    }
    func retry() { problems = [:]; changed?() }

    func profiles(for uid: String) -> [SavedProfile] { settings[uid]?.profiles ?? [] }
    func chosenID(for uid: String) -> UUID? { settings[uid]?.chosenID }

    // These go by what the button shows, so a click after a problem tries again. Only the clicked one comes on then.
    func toggleMono(_ device: AudioDevice) {
        toggle(device) { $0.isMono.toggle() }
    }
    func toggleCrossfeed(_ device: AudioDevice) {
        toggle(device) { $0.isCrossfeedOn.toggle() }
    }
    func toggleEQ(_ device: AudioDevice) {
        toggle(device) { $0.isEQOn = $0.chosen != nil && !$0.isEQOn }
    }
    private func toggle(_ device: AudioDevice, _ edit: (inout Setting) -> Void) {
        let mono = isMono(device), crossfeed = isCrossfeedOn(device), eq = isEQOn(device)
        try? change(device.uid, device.name) { $0.isMono = mono; $0.isCrossfeedOn = crossfeed; $0.isEQOn = eq; edit(&$0) }
    }

    // MARK: Crossfeed

    var crossfeeds: [CrossfeedPreset] { CrossfeedPreset.builtIn + ownCrossfeeds }
    /// The one this device's button uses.
    func crossfeed(for uid: String) -> CrossfeedPreset {
        crossfeeds.first { $0.id == settings[uid]?.crossfeedID } ?? .standard
    }
    private func canCrossfeed(_ uid: String) -> Bool { AudioManager.shared.devices.first { $0.uid == uid }?.canCrossfeed ?? true }

    /// From the menu, where picking one means wanting to hear it.
    func chooseCrossfeed(_ id: String, for device: AudioDevice) {
        try? change(device.uid, device.name) { $0.crossfeedID = id; $0.isCrossfeedOn = true }
    }

    /// Starts making a crossfeed, or changing `preset`. It's heard on the device in use, if that can be headphones.
    func editCrossfeed(_ preset: CrossfeedPreset? = nil) {
        let device = AudioManager.shared.defaultDevice.flatMap { $0.canCrossfeed ? $0 : nil }
        if let uid = device?.uid { problems[uid] = nil }
        let start = device.map { crossfeed(for: $0.uid) } ?? .standard
        draft = CrossfeedDraft(preset: preset ?? CrossfeedPreset(name: L("My crossfeed"), crossfeed: start.crossfeed),
                               isNew: preset == nil, uid: device?.uid, deviceName: device?.name ?? "")
        changed?()
    }
    func setDraft(_ crossfeed: Crossfeed) {
        guard draft != nil, draft?.preset.crossfeed != crossfeed else { return }
        draft?.preset.crossfeed = crossfeed
        changed?()
    }
    func cancelDraft() {
        guard draft != nil else { return }
        draft = nil
        changed?()
    }
    /// A new one is also turned on for the device it was heard on.
    func saveDraft(name: String) {
        guard let draft else { return }
        var preset = draft.preset
        preset.name = CrossfeedPreset.freeName(name, fallback: L("My crossfeed"), among: crossfeeds.filter { $0.id != preset.id })
        if let i = ownCrossfeeds.firstIndex(where: { $0.id == preset.id }) { ownCrossfeeds[i] = preset } else { ownCrossfeeds.append(preset) }
        saveCrossfeeds()
        self.draft = nil
        if draft.isNew, let uid = draft.uid {
            try? change(uid, draft.deviceName) { $0.crossfeedID = preset.id; $0.isCrossfeedOn = true }
        } else { changed?() }
    }
    /// Devices that used it have crossfeed off, and the standard one ready to be turned on.
    func removeCrossfeed(_ id: String) {
        ownCrossfeeds.removeAll { $0.id == id }
        saveCrossfeeds()
        for uid in settings.keys where settings[uid]?.crossfeedID == id {
            try? change(uid) { $0.crossfeedID = nil; $0.isCrossfeedOn = false }
        }
    }
    private func saveCrossfeeds() {
        guard !Demo.isOn, let data = try? JSONEncoder().encode(ownCrossfeeds) else { return }
        UserDefaults.standard.set(data, forKey: "ownCrossfeeds")
    }

    // MARK: EQ profiles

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
        settings[uid] = setting.isEmpty ? nil : setting
        defer { changed?() }
        if !Demo.isOn { try DeviceEffectsFile.save(settings) }
    }
}

/// A crossfeed while it's being made or changed.
struct CrossfeedDraft: Identifiable, Equatable {
    var preset: CrossfeedPreset
    let isNew: Bool
    /// The device it's heard on; nil if the one in use isn't for headphones.
    let uid: String?
    let deviceName: String
    var id: String { preset.id }
}
