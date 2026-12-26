import Combine
import Foundation

/// What changed in one version, in the user's language.
struct ReleaseNotes: Equatable, Identifiable {
    struct Item: Equatable, Decodable {
        let title: String
        let text: String
        /// Names a picture drawn by the app (see NotesPicture). An older version, which doesn't know it, shows only the text.
        let picture: String?
    }

    let version: String
    let items: [Item]
    var id: String { version }

    /// Reads Resources/WhatsNew.json, which holds every version's notes in every language. The app carries a copy for
    /// after an update; the update feed carries the newer version's copy for before one (scripts/make-appcast.sh).
    /// Returns the versions after `old` up to and including `new`, newest first, and nothing if it can't be read.
    static func read(_ data: Data, after old: String, upTo new: String) -> [ReleaseNotes] {
        guard let all = try? JSONDecoder().decode([String: [String: [Item]]].self, from: data) else { return [] }
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        return all
            .filter { isVersion(old, before: $0.key) && !isVersion(new, before: $0.key) }
            .compactMap { version, languages in
                (languages[language] ?? languages["en"]).map { ReleaseNotes(version: version, items: $0) }
            }
            .sorted { isVersion($1.version, before: $0.version) }
    }

    static func isVersion(_ a: String, before b: String) -> Bool { a.compare(b, options: .numeric) == .orderedAscending }
}

/// Notes for the installed version. After an update the menu shows one line that opens them in Settings › About,
/// until it's clicked or closed. A first install shows nothing.
@MainActor
final class WhatsNew: ObservableObject {
    static let shared = WhatsNew()

    /// The installed version's notes, and those of any versions skipped by the last update.
    @Published private(set) var notes: [ReleaseNotes] = []
    /// Shows the line in the menu.
    @Published private(set) var isUnread = false
    /// Whether Settings › About shows the notes: these, or the available update's when there is one.
    @Published var isShown = false {
        didSet { if isShown, UpdateChecker.shared.availableUpdate == nil { markRead() } }
    }

    private let saved = UserDefaults.standard
    private static let versionKey = "lastVersion", fromKey = "updatedFrom", unreadKey = "whatsNewUnread"

    private init() {
        guard Demo.isOn else { return }
        notes = Self.bundled(after: "0", upTo: AppInfo.version)
        isUnread = CommandLine.arguments.contains("--updated")
    }

    /// Called at launch, before anything else saves settings: those tell an update from a first install.
    func start() {
        let version = AppInfo.version
        // Versions before 0.4.0 didn't save which one they were.
        let usedBefore = saved.object(forKey: "deviceNames") != nil || saved.object(forKey: "SULastCheckTime") != nil
        if let last = saved.string(forKey: Self.versionKey) ?? (usedBefore ? "0" : nil), last != version {
            let isUpdate = ReleaseNotes.isVersion(last, before: version)
            saved.set(isUpdate ? last : nil, forKey: Self.fromKey)
            saved.set(isUpdate, forKey: Self.unreadKey)
        }
        saved.set(version, forKey: Self.versionKey)

        let all = Self.bundled(after: "0", upTo: version)
        if let from = saved.string(forKey: Self.fromKey) {
            notes = all.filter { ReleaseNotes.isVersion(from, before: $0.version) }
        } else {
            notes = all.filter { $0.version == version }
        }
        isUnread = saved.bool(forKey: Self.unreadKey) && !notes.isEmpty
    }

    func markRead() {
        guard isUnread else { return }
        isUnread = false
        if !Demo.isOn { saved.set(false, forKey: Self.unreadKey) }
    }

    static func bundled(after old: String, upTo new: String) -> [ReleaseNotes] {
        guard let url = Bundle.main.url(forResource: "WhatsNew", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return ReleaseNotes.read(data, after: old, upTo: new)
    }
}
