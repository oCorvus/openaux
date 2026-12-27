/// Which device an app plays to by itself, so changing its volume in the menu doesn't move it somewhere else.
/// Core Audio tells which device an app uses, but not whether it was chosen in the app or just follows the Mac's output.
struct OwnOutput {
    /// The device chosen in the app. nil: it follows the Mac's output, or that isn't known.
    private(set) var uid: String?
    /// Seen while the app was playing. What a silent app reports can be out of date.
    private var isCertain = false

    /// - Parameters:
    ///   - devices: what the app uses now; "" for one that's gone.
    ///   - isSettled: false just after the Mac's output changed, when apps that follow it are still on the old one.
    mutating func update(devices: [String], main: String?, isPlaying: Bool, isSettled: Bool) {
        guard isSettled, isPlaying || !isCertain, devices.count == 1, let device = devices.first, !device.isEmpty else { return }
        isCertain = isPlaying
        // A chosen device stays chosen while it happens to be the Mac's output too.
        if device != uid { uid = device == main ? nil : device }
    }

    /// Where the app's sound goes while it passes through OpenAux: the Mac's output while its own device is gone.
    func destination(main: String?, isConnected: (String) -> Bool) -> String? {
        if let uid, isConnected(uid) { return uid }
        return main
    }
}
