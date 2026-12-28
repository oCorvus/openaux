import Foundation

/// OpenAux's own copy of the profiles and settings, so the imported files can be deleted.
enum DeviceEffectsFile {
    struct SavedProfile: Codable, Equatable, Identifiable {
        var id = UUID()
        var profile: EQProfile
    }

    struct Setting: Codable, Equatable {
        var isMono = false
        var isCrossfeedOn = false
        /// A built-in or an own crossfeed; nil until one is picked.
        var crossfeedID: String?
        var isEQOn = false
        var profiles: [SavedProfile] = []
        /// The one the EQ button uses. Only nil if there are none.
        var chosenID: UUID?
        /// The device's name, to list it while it isn't connected.
        var name = ""
        fileprivate enum CodingKeys: String, CodingKey { case isMono, isCrossfeedOn, crossfeedID, isEQOn, profiles, chosenID, name }

        /// Nothing worth keeping.
        var isEmpty: Bool { !isMono && !isCrossfeedOn && crossfeedID == nil && profiles.isEmpty }

        var chosen: EQProfile? { profiles.first { $0.id == chosenID }?.profile }

        /// Adds a profile under a name of its own. The first one is chosen, but stays off.
        mutating func add(_ profile: EQProfile) -> UUID {
            var saved = SavedProfile(profile: profile)
            saved.profile.name = freeName(profile.name)
            profiles.append(saved)
            if chosenID == nil { chosenID = saved.id }
            return saved.id
        }

        /// Without the chosen one, EQ goes off, and the next in the list is ready to be turned on.
        mutating func remove(_ id: UUID) {
            guard let i = profiles.firstIndex(where: { $0.id == id }) else { return }
            profiles.remove(at: i)
            guard chosenID == id else { return }
            isEQOn = false
            chosenID = profiles.isEmpty ? nil : profiles[min(i, profiles.count - 1)].id
        }

        mutating func rename(_ id: UUID, to name: String) {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, let i = profiles.firstIndex(where: { $0.id == id }) else { return }
            profiles[i].profile.name = freeName(name, except: id)
        }

        /// "Name", or "Name 2" and so on if that's taken.
        private func freeName(_ name: String, except id: UUID? = nil) -> String {
            let taken = Set(profiles.filter { $0.id != id }.map { $0.profile.name.lowercased() })
            guard taken.contains(name.lowercased()) else { return name }
            var n = 2
            while taken.contains("\(name) \(n)".lowercased()) { n += 1 }
            return "\(name) \(n)"
        }
    }

    static let standard = URL.applicationSupportDirectory.appending(path: "OpenAux/Device Effects.json")

    static func load(from file: URL = standard, defaults: UserDefaults = .standard) -> [String: Setting] {
        if let data = try? Data(contentsOf: file) {
            if let saved = try? JSONDecoder().decode([String: Setting].self, from: data) { return saved }
            // Not readable: keep it, so nothing is lost for good, and start afresh.
            let aside = file.deletingLastPathComponent().appending(path: "Device Effects (unreadable).json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            return [:]
        }
        let old = migrated(defaults)
        if !old.isEmpty { try? save(old, to: file) }
        return old
    }

    static func save(_ settings: [String: Setting], to file: URL = standard) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: file, options: .atomic)
    }

    /// Test builds kept one profile per device in the settings. That copy stays, for going back to such a build.
    private static func migrated(_ defaults: UserDefaults) -> [String: Setting] {
        struct Old: Codable { var isMono, isEQOn: Bool; var profile: EQProfile?; var name: String }
        guard let data = defaults.data(forKey: "deviceEffects"),
              let old = try? JSONDecoder().decode([String: Old].self, from: data) else { return [:] }
        return old.mapValues { old in
            var new = Setting(isMono: old.isMono, name: old.name)
            if var profile = old.profile {
                profile.name = EQProfile.shortName(profile.name)
                _ = new.add(profile)
                new.isEQOn = old.isEQOn
            }
            return new
        }
    }
}

extension DeviceEffectsFile.Setting {
    /// Files saved by older versions lack what was added since, and must stay readable: they hold people's EQs.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(isMono: try c.decode(Bool.self, forKey: .isMono),
                  isCrossfeedOn: try c.decodeIfPresent(Bool.self, forKey: .isCrossfeedOn) ?? false,
                  crossfeedID: try c.decodeIfPresent(String.self, forKey: .crossfeedID),
                  isEQOn: try c.decode(Bool.self, forKey: .isEQOn),
                  profiles: try c.decode([DeviceEffectsFile.SavedProfile].self, forKey: .profiles),
                  chosenID: try c.decodeIfPresent(UUID.self, forKey: .chosenID),
                  name: try c.decode(String.self, forKey: .name))
    }
}
