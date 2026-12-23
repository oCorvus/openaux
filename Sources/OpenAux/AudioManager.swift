import AudioToolbox
import Combine
import CoreAudio
import Foundation

/// Tracks output devices, the current default output, and its volume.
/// Remembers the device the user picked and switches back to it when it reappears
/// (for example when AirPods reconnect), which is the main reliability fix over the stock behaviour.
final class AudioManager: ObservableObject {
    static let shared = AudioManager()

    @Published private(set) var devices: [AudioDevice] = []
    @Published private(set) var defaultID: AudioObjectID?
    @Published private(set) var inputDevices: [AudioDevice] = []
    @Published private(set) var defaultInputID: AudioObjectID?
    @Published private(set) var volume: Float = 0
    @Published private(set) var isMuted = false
    @Published private(set) var canSetVolume = false
    @Published private(set) var status: String? { didSet { offerReset = false } }
    /// True when the status message suggests Reset Audio, so the menu shows the button right there.
    @Published private(set) var offerReset = false
    @Published private(set) var isResetting = false
    /// A message that goes away by itself after a few seconds.
    private var briefStatus: String?
    private func showBriefly(_ message: String) {
        briefStatus = message
        status = message
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.briefStatus == message else { return }
            if self.status == message { self.status = nil }
            self.briefStatus = nil
        }
    }

    @Published var keepChosenOutput: Bool = UserDefaults.standard.object(forKey: "keepChosenOutput") as? Bool ?? true {
        didSet { UserDefaults.standard.set(keepChosenOutput, forKey: "keepChosenOutput") }
    }
    /// Devices the user chose to hide from the list (by UID, so it survives reboots and reconnects).
    @Published private(set) var hiddenUIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hiddenOutputUIDs") ?? []) {
        didSet { UserDefaults.standard.set(Array(hiddenUIDs), forKey: "hiddenOutputUIDs") }
    }
    @Published var hideVirtualDevices: Bool = UserDefaults.standard.bool(forKey: "hideVirtualDevices") {
        didSet { UserDefaults.standard.set(hideVirtualDevices, forKey: "hideVirtualDevices") }
    }
    @Published var showHiddenDevices = false
    /// Mics kept awake for instant dictation (by UID).
    @Published private(set) var keepMicOnUIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "keepMicOnUIDs") ?? []) {
        didSet { UserDefaults.standard.set(Array(keepMicOnUIDs), forKey: "keepMicOnUIDs") }
    }
    /// Output devices in priority order (UIDs, most wanted first). Picking a device moves it to the
    /// top; with "Keep my chosen devices" on, the highest-ranked connected device is used, so AirPods
    /// take over when they connect and the next one takes over when they disconnect.
    @Published private(set) var priorityUIDs: [String] = UserDefaults.standard.stringArray(forKey: "outputPriority") ?? [] {
        didSet { UserDefaults.standard.set(priorityUIDs, forKey: "outputPriority") }
    }
    /// Last-known names, so the priority list can show devices that aren't connected right now.
    @Published private(set) var knownNames: [String: String] = UserDefaults.standard.dictionary(forKey: "deviceNames") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(knownNames, forKey: "deviceNames") }
    }
    /// Each output's last volume (by UID), restored when you switch back to it.
    private var deviceVolumes: [String: Float] =
        (UserDefaults.standard.dictionary(forKey: "deviceVolumes") as? [String: Double] ?? [:]).mapValues { Float($0) }

    func movePriority(_ uid: String, up: Bool) {
        guard let i = priorityUIDs.firstIndex(of: uid) else { return }
        let j = up ? i - 1 : i + 1
        guard priorityUIDs.indices.contains(j) else { return }
        priorityUIDs.swapAt(i, j)
    }

    func removeFromPriority(_ uid: String) {
        priorityUIDs.removeAll { $0 == uid }
    }

    func isConnected(uid: String) -> Bool { devices.contains { $0.uid == uid } }

    /// Picking a device ranks it first, except built-in speakers, which go below devices you plug in
    /// or pair (they're always there, so ranking them first would stop AirPods ever taking over).
    /// Reorder by hand in Settings to override.
    private func promote(_ device: AudioDevice) {
        var list = priorityUIDs.filter { $0 != device.uid }
        let index = device.transportType == kAudioDeviceTransportTypeBuiltIn
            ? (list.firstIndex { uid in isBuiltIn(uid) } ?? list.count) : 0
        list.insert(device.uid, at: index)
        priorityUIDs = Array(list.prefix(12))
        knownNames[device.uid] = device.name
    }

    private func isBuiltIn(_ uid: String) -> Bool {
        if let d = devices.first(where: { $0.uid == uid }) { return d.transportType == kAudioDeviceTransportTypeBuiltIn }
        return uid.hasPrefix("BuiltIn") // Apple's built-in UIDs, for devices not listed right now
    }

    private func rank(_ uid: String) -> Int { priorityUIDs.firstIndex(of: uid) ?? Int.max }

    /// UIDs of connected outputs at the last check, to tell connects/disconnects from other changes.
    private var lastDeviceUIDs: Set<String> = []

    private func rememberVolume() {
        guard let device = defaultDevice, canSetVolume else { return }
        deviceVolumes[device.uid] = volume
        UserDefaults.standard.set(deviceVolumes.mapValues { Double($0) }, forKey: "deviceVolumes")
    }

    private let micHolder = MicHolder()
    private let watchdog = OutputWatchdog()

    func setKeepMicOn(_ device: AudioDevice, _ on: Bool) {
        if on { keepMicOnUIDs.insert(device.uid) } else { keepMicOnUIDs.remove(device.uid) }
        micHolder.sync(uids: keepMicOnUIDs, inputs: inputDevices)
    }

    func setSampleRate(_ device: AudioDevice, _ rate: Double) {
        device.setSampleRate(rate)
        // Republish so rows show the new rate once the device has switched.
        queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.objectWillChange.send() }
    }

    private var preferredUID: String {
        get { UserDefaults.standard.string(forKey: "preferredOutputUID") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "preferredOutputUID") }
    }
    private var preferredInputUID: String {
        get { UserDefaults.standard.string(forKey: "preferredInputUID") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "preferredInputUID") }
    }
    private var lastAutoSwitch = Date.distantPast
    private var lastInputAutoSwitch = Date.distantPast
    private var pendingRecheck: DispatchWorkItem?
    private var isRecovering = false
    /// No automatic switching while the audio service is going down or coming back.
    private var isPaused: Bool { isResetting || isRecovering }

    var visibleInputDevices: [AudioDevice] {
        inputDevices.filter { !isHidden($0) || $0.id == defaultInputID }
    }

    func selectInput(_ device: AudioDevice) {
        preferredInputUID = device.uid
        AudioDevice.setDefaultInput(device.id)
        queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refresh() }
    }

    private let queue = DispatchQueue.main
    private var systemListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var deviceListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    func isHidden(_ device: AudioDevice) -> Bool {
        hiddenUIDs.contains(device.uid) || (hideVirtualDevices && device.isVirtual)
    }

    /// The current output is always shown, even if hidden, so you can see what's playing.
    var visibleDevices: [AudioDevice] {
        devices.filter { !isHidden($0) || $0.id == defaultID }
    }

    var hiddenDevices: [AudioDevice] {
        devices.filter { isHidden($0) && $0.id != defaultID }
    }

    func setHidden(_ device: AudioDevice, _ hidden: Bool) {
        if hidden { hiddenUIDs.insert(device.uid) } else { hiddenUIDs.remove(device.uid) }
    }

    var defaultDevice: AudioDevice? { devices.first { $0.id == defaultID } }
    /// The highest-ranked connected output.
    var preferredDevice: AudioDevice? {
        for uid in priorityUIDs { if let d = devices.first(where: { $0.uid == uid }) { return d } }
        return devices.first { $0.uid == preferredUID }
    }

    init() {
        if Demo.isOn {
            // Sample data only; nothing below touches real audio.
            devices = Demo.outputs; inputDevices = Demo.inputs
            defaultID = Demo.defaultOutput; defaultInputID = Demo.defaultInput
            volume = 0.65; canSetVolume = true; isMuted = false
            hiddenUIDs = []; hideVirtualDevices = true; keepChosenOutput = true; keepMicOnUIDs = []
            if CommandLine.arguments.contains("--stuck") { // preview of the inline Reset Audio button
                status = L("macOS didn't switch to %@. Try Reset Audio.", "AirPods Max"); offerReset = true
            }
            return
        }
        refresh()
        if preferredUID.isEmpty, let current = defaultDevice { preferredUID = current.uid }
        if priorityUIDs.isEmpty, !preferredUID.isEmpty { priorityUIDs = [preferredUID] } // named once it connects
        lastDeviceUIDs = Set(devices.map(\.uid))
        if preferredInputUID.isEmpty, let id = defaultInputID,
           let current = inputDevices.first(where: { $0.id == id }) { preferredInputUID = current.uid }
        installSystemListeners()
        watchdog.onStatus = { [weak self] message, suggestReset in
            self?.status = message
            self?.offerReset = suggestReset
        }
        watchdog.start()
    }

    deinit {
        for (addr, block) in systemListeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(CA.system, &a, queue, block)
        }
        removeDeviceListeners()
    }

    // MARK: User actions

    func select(_ device: AudioDevice) {
        preferredUID = device.uid
        promote(device)
        switchTo(device)
    }

    func setVolume(_ value: Float) {
        guard let device = defaultDevice else { return }
        device.setVolume(value)
        if value > 0, isMuted { device.setMuted(false) }
        volume = value
        rememberVolume()
    }

    func toggleMute() {
        guard let device = defaultDevice else { return }
        device.setMuted(!isMuted)
        isMuted = device.isMuted
    }

    /// Restarts macOS's audio service (coreaudiod). Fixes the "device selected but no sound" state
    /// without rebooting. Asks for an administrator password.
    func resetAudio() {
        guard !isResetting else { return }
        isResetting = true
        status = L("Restarting audio…")
        let inUse = defaultDevice?.uid ?? preferredUID
        RoutingManager.shared.stopAll()
        micHolder.closeAll()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "do shell script \"/usr/bin/killall coreaudiod\" with administrator privileges"]
        process.terminationHandler = { [weak self] proc in
            let ok = proc.terminationStatus == 0
            // Give coreaudiod a moment to come back before touching devices again.
            DispatchQueue.main.asyncAfter(deadline: .now() + (ok ? 2.0 : 0)) {
                guard let self else { return }
                self.isResetting = false
                guard ok else {
                    // Nothing was restarted: put back the routes and mics stopped above.
                    self.micHolder.sync(uids: self.keepMicOnUIDs, inputs: self.inputDevices)
                    RoutingManager.shared.resume()
                    self.showBriefly(L("Reset cancelled"))
                    return
                }
                self.recoverAfterRestart(inUse: inUse)
                self.showBriefly(L("Audio restarted"))
            }
        }
        do { try process.run() } catch {
            isResetting = false
            micHolder.sync(uids: keepMicOnUIDs, inputs: inputDevices)
            RoutingManager.shared.resume()
            status = L("Couldn't restart audio: %@", error.localizedDescription)
        }
    }

    /// The audio service forgets every listener, route and open mic when it restarts, so set them all up
    /// again and go back to the output that was in use (it may have come back as another one).
    private func recoverAfterRestart(inUse: String?) {
        micHolder.closeAll()
        reinstallSystemListeners()
        refresh()
        lastDeviceUIDs = Set(devices.map(\.uid)) // they all "reappeared"; that's not a new connection
        if let device = devices.first(where: { $0.uid == inUse }) ?? preferredDevice { switchTo(device) }
        RoutingManager.shared.reconnect()
    }

    /// The audio service restarted without us asking (it crashed, or `killall coreaudiod` in Terminal).
    private func handleServiceRestart() {
        guard !isResetting, !isRecovering else { return } // Reset Audio does its own recovery
        isRecovering = true
        let inUse = defaultDevice?.uid ?? preferredUID
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.isRecovering = false
            guard !self.isResetting else { return }
            self.recoverAfterRestart(inUse: inUse)
        }
    }

    // MARK: Internals

    private func switchTo(_ device: AudioDevice, attempt: Int = 1) {
        AudioDevice.setDefaultOutput(device.id)
        // Verify the switch took effect; Core Audio occasionally ignores the first request
        // right after a Bluetooth device connects.
        queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.refresh()
            if self.defaultID == device.id {
                if self.briefStatus == nil || self.status != self.briefStatus { self.status = nil }
            } else if attempt < 3 {
                self.switchTo(device, attempt: attempt + 1)
            } else {
                self.status = L("macOS didn't switch to %@. Try Reset Audio.", device.name)
                self.offerReset = true
            }
        }
    }

    private func refresh() {
        devices = AudioDevice.allOutputDevices()
        inputDevices = AudioDevice.allInputDevices()
        defaultInputID = AudioDevice.defaultInputID()
        micHolder.sync(uids: keepMicOnUIDs, inputs: inputDevices)
        let newDefault = AudioDevice.defaultOutputID()
        if newDefault != defaultID {
            defaultID = newDefault
            watchDefaultDevice()
            // Put back the volume this device had last time it was used.
            if let device = defaultDevice, let saved = deviceVolumes[device.uid], device.canSetVolume,
               abs(device.volume - saved) > 0.01 {
                device.setVolume(saved)
            }
        }
        refreshVolume()
    }

    private func refreshVolume() {
        guard let device = defaultDevice else {
            volume = 0; isMuted = false; canSetVolume = false
            return
        }
        canSetVolume = device.canSetVolume
        volume = device.volume
        isMuted = device.isMuted
    }

    /// Called when devices appear/disappear or macOS changes the default on its own.
    private func handleSystemChange() {
        refresh()
        // Same idea for the microphone: macOS likes to switch to AirPods' mic when they connect.
        if keepChosenOutput, !isPaused,
           let preferred = inputDevices.first(where: { $0.uid == preferredInputUID }), preferred.id != defaultInputID {
            let wait = 3 - Date().timeIntervalSince(lastInputAutoSwitch)
            if wait > 0 {
                recheck(after: wait) // macOS switched again right after us: don't leave it on the wrong mic
            } else {
                lastInputAutoSwitch = Date()
                AudioDevice.setDefaultInput(preferred.id)
            }
        }
        for d in devices where priorityUIDs.contains(d.uid) && knownNames[d.uid] != d.name { knownNames[d.uid] = d.name }
        let current = Set(devices.map(\.uid))
        guard keepChosenOutput, !isPaused else { lastDeviceUIDs = current; return }
        let wait = 3 - Date().timeIntervalSince(lastAutoSwitch)
        if wait > 0 {
            // Too soon after our last switch: look again once the pause is over, without losing
            // track of devices that connected in the meantime.
            recheck(after: wait)
            return
        }
        let added = current.subtracting(lastDeviceUIDs)
        lastDeviceUIDs = current

        let target: AudioDevice?
        let currentRank = defaultDevice.map { rank($0.uid) } ?? Int.max
        if let bestNew = devices.filter({ added.contains($0.uid) }).min(by: { rank($0.uid) < rank($1.uid) }),
           rank(bestNew.uid) < currentRank {
            target = bestNew // a higher-ranked device just connected (e.g. AirPods)
        } else if let chosen = devices.first(where: { $0.uid == preferredUID }) {
            target = chosen // otherwise stay on (or go back to) the device last picked
        } else {
            target = preferredDevice // it disconnected: next one down the list
        }
        guard let target, target.id != defaultID else { return }
        // Throttled so we never fight macOS in a loop if it keeps switching away.
        lastAutoSwitch = Date()
        if target.uid != preferredUID, added.contains(target.uid) { preferredUID = target.uid }
        switchTo(target)
    }

    /// One delayed look at a time, however many changes arrive meanwhile.
    private func recheck(after wait: TimeInterval) {
        guard pendingRecheck == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pendingRecheck = nil
            self?.handleSystemChange()
        }
        pendingRecheck = work
        queue.asyncAfter(deadline: .now() + wait + 0.1, execute: work)
    }

    private func installSystemListeners() {
        var restarted = CA.address(kAudioHardwarePropertyServiceRestarted)
        let onRestart: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.handleServiceRestart() }
        if AudioObjectAddPropertyListenerBlock(CA.system, &restarted, queue, onRestart) == noErr {
            systemListeners.append((restarted, onRestart))
        }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice] {
            var addr = CA.address(selector)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.handleSystemChange() }
            if AudioObjectAddPropertyListenerBlock(CA.system, &addr, queue, block) == noErr {
                systemListeners.append((addr, block))
            }
        }
    }

    private func reinstallSystemListeners() {
        for (addr, block) in systemListeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(CA.system, &a, queue, block)
        }
        systemListeners.removeAll()
        installSystemListeners()
        defaultID = nil // forces watchDefaultDevice on next refresh
    }

    private func watchDefaultDevice() {
        removeDeviceListeners()
        guard let id = defaultID else { return }
        let selectors = [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute]
        for selector in selectors {
            var addr = CA.address(selector, scope: kAudioObjectPropertyScopeOutput)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.refreshVolume()
                self?.rememberVolume() // also catches volume keys and Control Center
            }
            if AudioObjectAddPropertyListenerBlock(id, &addr, queue, block) == noErr {
                deviceListeners.append((id, addr, block))
            }
        }
    }

    private func removeDeviceListeners() {
        for (id, addr, block) in deviceListeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(id, &a, queue, block)
        }
        deviceListeners.removeAll()
    }
}
