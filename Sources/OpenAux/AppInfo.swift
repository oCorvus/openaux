import Foundation

/// The app's name and identifier, read from Info.plist so a rename only touches the plist
/// (see scripts/rename.sh). Use these instead of hard-coding the name in UI text.
enum AppInfo {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "OpenAux"
    static let bundleID = Bundle.main.bundleIdentifier ?? "io.github.ocorvus.auxbay"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// GitHub "owner/repo", used for the GitHub link and update checks.
    static let repository = "oCorvus/openaux"
    static let repositoryURL = URL(string: "https://github.com/\(repository)")!

    /// What reports start with, e.g. "OpenAux 0.2.0, macOS 26.1.0, Apple silicon". Nothing else is filled in for the
    /// user, least of all device names, and they see it on the page before sending.
    static var versions: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let chip = "Apple silicon"
        #else
        let chip = "Intel"
        #endif
        return "\(name) \(version), macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(chip)"
    }

    /// The feedback form (Google Forms), for people without a GitHub account. The entry number is its version question,
    /// which stays the same when the form is edited; deleting that question would only leave it empty.
    static var feedbackFormURL: URL {
        url("https://docs.google.com/forms/d/e/1FAIpQLSe2-YK2dYcvDw-PapUDL_vnFuxxDqAFsoPmnnI60MKkWkiD1g/viewform",
            ["usp": "pp_url", "entry.1308504311": versions])
    }

    /// A new GitHub issue from .github/ISSUE_TEMPLATE/problem.yml, whose "versions" field this fills in.
    static var newIssueURL: URL {
        url("\(repositoryURL.absoluteString)/issues/new", ["template": "problem.yml", "versions": versions])
    }

    private static func url(_ base: String, _ query: [String: String]) -> URL {
        var parts = URLComponents(string: base)!
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return parts.url!
    }
}
