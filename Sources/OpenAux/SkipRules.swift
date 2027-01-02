/// Which apps skip OpenAux completely: no output choice, volume, mute, Mono, crossfeed or EQ, and so no added delay.
struct SkipRules: Equatable {
    /// When an app in Settings › Advanced › Excluded apps skips OpenAux.
    enum When: String {
        case always
        /// Only while Bypass DAW is on: for recording apps that aren't recognized as a DAW.
        case withBypass
    }
    enum State { case none, bypassed, excluded }

    /// By bundle ID.
    var apps: [String: When] = [:]
    /// The Bypass DAW button in the menu.
    var isBypassing = false

    func state(of bundleID: String, isDAW: Bool) -> State {
        if apps[bundleID] == .always { return .excluded }
        return isBypassing && canBypass(bundleID, isDAW: isDAW) ? .bypassed : .none
    }

    /// Whether the button does anything for this app.
    func canBypass(_ bundleID: String, isDAW: Bool) -> Bool {
        apps[bundleID] == .withBypass || (isDAW && apps[bundleID] != .always)
    }

    var saved: [String: String] { apps.mapValues(\.rawValue) }
    static func apps(from saved: [String: String]) -> [String: When] { saved.compactMapValues(When.init) }
}
