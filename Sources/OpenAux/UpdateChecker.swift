import Foundation

/// Checks GitHub Releases for a newer version. Manual from the menu, plus a quiet check at most
/// once a day that only speaks up when an update exists. Failures (offline, private repo, no
/// releases yet) are silent for the quiet check and a short message for the manual one.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum State: Equatable {
        case idle, checking
        case upToDate
        case available(version: String, url: URL)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    var availableUpdate: (version: String, url: URL)? {
        if case let .available(v, u) = state { return (v, u) }
        return nil
    }

    private init() {
        if Demo.isOn, CommandLine.arguments.contains("--update") { state = .available(version: "9.9", url: AppInfo.repositoryURL) }
    }

    private let lastCheckKey = "lastUpdateCheck"
    private var timer: Timer?

    /// Checks now if a day has passed, then keeps checking while OpenAux stays open (e.g. for weeks with Open at login).
    func startDailyChecks() {
        checkDaily()
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            Task { @MainActor in UpdateChecker.shared.checkDaily() }
        }
    }

    func checkDaily() {
        let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 24 * 3600 else { return }
        Task { await check(quiet: true) }
    }

    func check(quiet: Bool = false) async {
        guard state != .checking else { return }
        let previous = state
        if !quiet { state = .checking }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(AppInfo.repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // Only once GitHub answered: being offline at login shouldn't use up the day's check.
            UserDefaults.standard.set(Date(), forKey: lastCheckKey)
            guard status == 200 else {
                let message = status == 404 ? L("No published releases to check yet.")
                    : L("GitHub didn't answer (error %@). Try again later.", status)
                state = quiet ? previous : .failed(message)
                return
            }
            struct Release: Decodable { let tag_name: String; let html_url: String }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if latest.compare(AppInfo.version, options: .numeric) == .orderedDescending,
               let url = URL(string: release.html_url) {
                state = .available(version: latest, url: url)
            } else {
                state = quiet ? previous : .upToDate
            }
        } catch {
            state = quiet ? previous : .failed(L("Couldn't reach GitHub. Check your connection."))
        }
    }
}
