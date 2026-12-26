import Foundation
import Sparkle

/// Finds and installs new versions with Sparkle (https://sparkle-project.org), shown in Settings › About instead of
/// Sparkle's own windows. A quiet check once a day only speaks up when there is an update. Nothing is downloaded or
/// installed until the user clicks Install Update; then OpenAux updates itself and reopens.
/// Sparkle only installs an update signed with our update key (SUPublicEDKey in Info.plist).
@MainActor
final class UpdateChecker: NSObject, ObservableObject {
    static let shared = UpdateChecker()

    enum State: Equatable {
        case idle, checking
        case upToDate
        case available(version: String, page: URL)
        /// From 0 to 1, or nil until the size is known.
        case downloading(Double?)
        case installing
        case failed(String)
        /// The check worked, the update didn't: offer the download page instead.
        case installFailed(String)
    }

    @Published private(set) var state: State = .idle

    /// The newest update found, kept while it's being installed.
    @Published private(set) var availableUpdate: Update?

    struct Update {
        let version: String
        let page: URL
        /// What changed since the installed version. Empty if the feed has none; `page` tells it then.
        let notes: [ReleaseNotes]
    }

    /// Where every version can be downloaded by hand.
    static let downloadPage = AppInfo.repositoryURL.appendingPathComponent("releases/latest")

    private lazy var updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
    private var isStarted = false
    private var wantsInstall = false
    private var expectedBytes: UInt64 = 0
    private var receivedBytes: UInt64 = 0

    private override init() {
        super.init()
        if Demo.isOn, CommandLine.arguments.contains("--update") {
            found(Update(version: "9.9", page: AppInfo.repositoryURL, notes: WhatsNew.bundled(after: "0", upTo: "9.9")))
        }
        if Demo.isOn, CommandLine.arguments.contains("--updating") { state = .downloading(0.6) }
    }

    /// Starts Sparkle, which checks once a day while OpenAux stays open (e.g. for weeks with Open at login).
    func startDailyChecks() {
        do {
            try updater.start()
            isStarted = true
            #if UPDATE_TEST
            install() // scripts/test-update.sh
            #endif
        } catch {
            NSLog("Updates are off: %@", error.localizedDescription) // e.g. a build without an update key
        }
    }

    func check() {
        guard !isBusy else { return }
        wantsInstall = false
        begin(.checking)
    }

    func install() {
        guard !isBusy else { return }
        wantsInstall = true
        begin(.downloading(nil))
    }

    private var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    private func begin(_ newState: State) {
        guard isStarted else {
            state = .failed(L("Couldn't check for updates. Try again later."))
            return
        }
        state = newState
        // If a quiet check is running, ours starts when it's done (see didFinishUpdateCycleFor).
        if !updater.sessionInProgress { updater.checkForUpdates() }
    }

    private func found(_ update: Update) {
        availableUpdate = update
        state = .available(version: update.version, page: update.page)
    }

    private func fail(_ error: Error) {
        let installing = wantsInstall
        wantsInstall = false
        let code = (error as NSError).domain == SUSparkleErrorDomain ? (error as NSError).code : 0
        switch code {
        case Int(SUError.runningTranslocated.rawValue), Int(SUError.runningFromDiskImageError.rawValue):
            state = .failed(L("Move %@ to your Applications folder first, then try again.", AppInfo.name))
        case Int(SUError.installationCanceledError.rawValue): // e.g. the password prompt was cancelled
            state = availableUpdate.map { .available(version: $0.version, page: $0.page) } ?? .idle
        default:
            state = installing ? .installFailed(L("Couldn't install the update. You can download it instead."))
                : .failed(L("Couldn't check for updates. Try again later."))
        }
    }
}

/// What Sparkle tells and asks the user. Every answer comes from the click already made in Settings.
extension UpdateChecker: SPUUserDriver {
    // Not asked: daily checks are set in Info.plist (SUEnableAutomaticChecks).
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let version = item.displayVersionString
        let notes = item.itemDescription.map { ReleaseNotes.read(Data($0.utf8), after: AppInfo.version, upTo: version) }
        let update = Update(version: version, page: item.infoURL ?? Self.downloadPage, notes: notes ?? [])
        #if UPDATE_TEST
        UserDefaults.standard.set(update.notes.map(\.version).joined(separator: " "), forKey: "offeredNotes")
        #endif
        if wantsInstall, !item.isInformationOnlyUpdate {
            availableUpdate = update
            reply(.install)
        } else {
            // Ends this check, so a later one can find an even newer version. Install Update starts a new one.
            wantsInstall = false
            found(update)
            reply(.dismiss)
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        wantsInstall = false
        availableUpdate = nil
        state = .upToDate
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        fail(error)
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        expectedBytes = 0
        receivedBytes = 0
        state = .downloading(nil)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        expectedBytes = expectedContentLength
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        receivedBytes += length
        if expectedBytes > 0 { state = .downloading(min(1, Double(receivedBytes) / Double(expectedBytes))) }
    }

    func showDownloadDidStartExtractingUpdate() { state = .installing }
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) { reply(.install) }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        state = .installing
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }

    func dismissUpdateInstallation() {}
}

extension UpdateChecker: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        // A click made during a quiet check, which doesn't report when it finds nothing or fails: check again for the user.
        if isBusy, updateCheck != .updates { updater.checkForUpdates() }
    }
}
