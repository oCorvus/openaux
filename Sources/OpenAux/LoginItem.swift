import Combine
import ServiceManagement

/// "Open at login". Asking macOS takes a few milliseconds, too long for every redraw of the menu, so the answer
/// is remembered and looked up again when the menu opens.
final class LoginItem: ObservableObject {
    static let shared = LoginItem()
    @Published private(set) var isOn = SMAppService.mainApp.status == .enabled

    func refresh() {
        let now = SMAppService.mainApp.status == .enabled
        if now != isOn { isOn = now }
    }

    func set(_ on: Bool) {
        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        // Turned off earlier in System Settings: only the user can allow it again, so show where.
        if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        isOn = SMAppService.mainApp.status == .enabled
        objectWillChange.send() // also when nothing changed, so the switch goes back
    }
}
