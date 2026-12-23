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
}
