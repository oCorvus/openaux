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
    private func showBriefly(_ message: String, seconds: TimeInterval = 5) {
        briefStatus = message
        status = message
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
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
    /// Mics to keep awake for instant dictation (by UID), each only while it's the selected input.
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

    /// The order after dragging in Settings. Devices that joined the list meanwhile stay, at the end.
    func setPriority(_ uids: [String]) {
        let known = uids.filter(priorityUIDs.contains)
        priorityUIDs = known + priorityUIDs.filter { !known.contains($0) }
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

    // MARK: Bluetooth devices kept in the list

    /// Shown even when disconnected; clicking one brings it over to this Mac.
    @Published private(set) var pinned: [PinnedDevice] =
        (UserDefaults.standard.data(forKey: "pinnedBluetooth")).flatMap { try? JSONDecoder().decode([PinnedDevice].self, from: $0) } ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(pinned), forKey: "pinnedBluetooth") }
    }
    /// Address of the device being brought over right now.
    @Published private(set) var connectingAddress: String?
    private let connector = BluetoothConnector()

    var disconnectedOutputs: [PinnedDevice] {
        pinned.filter { pin in !devices.contains { $0.bluetoothAddress == pin.address } && !isHidden(pin, "output")
            && !isForgotten(pin) }
    }

    var disconnectedInputs: [PinnedDevice] {
        pinned.filter { pin in
            pin.hasMic && !inputDevices.contains { $0.bluetoothAddress == pin.address } && !isHidden(pin, "input")
                && !isForgotten(pin)
        }
    }

    /// Hidden while it was connected, e.g. only the AirPods mic. UIDs look like "AA-BB-…:input".
    private func isHidden(_ pin: PinnedDevice, _ kind: String) -> Bool {
        hiddenUIDs.contains { $0.hasSuffix(":" + kind) && BatteryMonitor.address(in: $0) == pin.address }
    }

    /// Removed from this Mac in Bluetooth settings: not shown, but the setting stays, so it's back if paired again.
    private func isForgotten(_ pin: PinnedDevice) -> Bool { BatteryMonitor.shared.isForgotten(pin.address) }

    func isPinned(_ address: String) -> Bool { pinned.contains { $0.address == address } }

    /// Every paired Bluetooth audio device, plus kept ones missing from the report (e.g. while Bluetooth is
    /// off), so they can be turned off. Ones removed in Bluetooth settings leave the list.
    var pinChoices: [PinnedDevice] {
        let battery = BatteryMonitor.shared
        return battery.pairedAudio + pinned.filter { pin in
            !battery.pairedAudio.contains { $0.address == pin.address } && !battery.isForgotten(pin.address)
        }
    }

    func setPinned(_ device: PinnedDevice, _ on: Bool) {
        if connectingAddress == device.address, !Demo.isOn { cancelConnecting() }
        pinned.removeAll { $0.address == device.address }
        guard on else { return }
        pinned.append(device)
        pinned.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if !Demo.isOn { connector.askPermission() } // now, not in the middle of a first switch
    }

    /// Connects a kept device, taking it from a phone if needed, then switches to it.
    func connect(_ pin: PinnedDevice, asInput: Bool) {
        guard connectingAddress == nil, !isPaused, !Demo.isOn else { return }
        connectingAddress = pin.address
        func find() -> AudioDevice? {
            (asInput ? AudioDevice.allInputDevices() : AudioDevice.allOutputDevices()).first { $0.bluetoothAddress == pin.address }
        }
        connector.connect(pin.address, isPresent: { find() != nil }) { [weak self] failure in
            guard let self else { return }
            self.connectingAddress = nil
            self.refresh()
            switch failure {
            case nil:
                guard let device = find() else { return }
                if asInput { self.selectInput(device) } else { self.select(device) }
            case .unreachable:
                self.showBriefly(L("Couldn't connect to %@. Make sure it's nearby and out of its case.", pin.name), seconds: 10)
            case .bluetoothOff:
                self.showBriefly(L("Bluetooth is off. Turn it on to connect %@.", pin.name), seconds: 10)
            case .notAllowed:
                self.showBriefly(L("To connect devices, allow %@ in System Settings › Privacy & Security › Bluetooth.", AppInfo.name), seconds: 10)
            }
        }
    }

    /// A device picked meanwhile wins over one that's still connecting.
    private func cancelConnecting() {
        connector.cancel()
        connectingAddress = nil
    }

    private let micHolder = MicHolder()
    private let watchdog = OutputWatchdog()

    func setKeepMicOn(_ device: AudioDevice, _ on: Bool) {
        if on { keepMicOnUIDs.insert(device.uid) } else { keepMicOnUIDs.remove(device.uid) }
        syncHeldMic()
    }

    /// Only the mic in use is held open: holding AirPods' mic while another one is selected would cost
    /// headphone sound quality for nothing. The setting is remembered for when it's selected again.
    private func syncHeldMic() {
        let selected = inputDevices.first { $0.id == defaultInputID }?.uid
        micHolder.sync(uids: keepMicOnUIDs.filter { $0 == selected }, inputs: inputDevices)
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
    private var outputLimit = SwitchLimit()
    private var inputLimit = SwitchLimit()
    private var pendingRecheck: DispatchWorkItem?
    private var isRecovering = false
    /// No automatic switching while the audio service is going down or coming back.
    private var isPaused: Bool { isResetting || isRecovering }

    var visibleInputDevices: [AudioDevice] {
        inputDevices.filter { !isHidden($0) || $0.id == defaultInputID }
    }

    func selectInput(_ device: AudioDevice) {
        cancelConnecting()
        inputLimit.reset()
        preferredInputUID = device.uid
        AudioDevice.setDefaultInput(device.id)
        queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refresh() }
    }

    private let queue = DispatchQueue.main
    private var systemListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var rateListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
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
            volume = Demo.volume; canSetVolume = true; isMuted = Demo.isMuted
            pinned = Demo.pinned; connectingAddress = Demo.connecting
            hiddenUIDs = []; hideVirtualDevices = true; keepChosenOutput = true; keepMicOnUIDs = []
            if CommandLine.arguments.contains("--stuck") { // preview of the inline Reset Audio button
                status = L("macOS didn't switch to %@. Try Reset Audio.", "AirPods Max"); offerReset = true
            }
            return
        }
        refresh()
        lastDeviceChange = .distantPast // the first look isn't a change
        outsideMove = nil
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
        watchdog.maySwitch = { [weak self] in
            guard let self, self.outputLimit.allow(2) else { return false } // away and back
            self.lastAutoSwitch = Date() // not macOS's choice, so don't react to it
            return true
        }
        watchdog.start()
        starts.start()
    }

    deinit {
        for (addr, block) in systemListeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(CA.system, &a, queue, block)
        }
        removeDeviceListeners()
        removeRateListeners()
    }

    // MARK: User actions

    func select(_ device: AudioDevice) {
        cancelConnecting()
        lastCorrection = .distantPast
        outputLimit.reset()
        _ = outputLimit.allow() // leaves one correction if macOS switches back
        preferredUID = device.uid
        promote(device)
        switchTo(device)
    }

    /// What the slider shows: 0 while muted, like Control Center. `volume` stays the level it goes back to.
    var shownVolume: Float { isMuted ? 0 : volume }

    /// Reads the real volume and mute again, in case a change was missed.
    func rereadVolume() {
        if !Demo.isOn { refreshVolume() }
    }

    func setVolume(_ value: Float) {
        // Moving a muted slider that is already at 0 to 0 keeps the mute, and the level to go back to.
        guard let device = defaultDevice, value > 0 || !isMuted else { return }
        device.setVolume(value)
        if value > 0, isMuted {
            device.setMuted(false)
            isMuted = false // at once, so the knob doesn't jump back to 0 until macOS reports it
        }
        volume = value
        rememberVolume()
    }

    /// The volume an output gets when it becomes the Mac's output, if it was changed while it wasn't.
    func rememberVolume(_ value: Float, of device: AudioDevice) {
        deviceVolumes[device.uid] = value
        UserDefaults.standard.set(deviceVolumes.mapValues { Double($0) }, forKey: "deviceVolumes")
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
                    self.syncHeldMic()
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
            syncHeldMic()
            RoutingManager.shared.resume()
            status = L("Couldn't restart audio: %@", error.localizedDescription)
        }
    }

    /// The audio service forgets every listener, route and open mic when it restarts, so set them all up
    /// again and go back to the output that was in use (it may have come back as another one).
    private func recoverAfterRestart(inUse: String?) {
        micHolder.closeAll()
        starts.start()
        reinstallSystemListeners()
        refresh()
        lastDeviceUIDs = Set(devices.map(\.uid)) // they all "reappeared"; that's not a new connection
        outputLimit.reset()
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

    /// Counts switches, so the retries of an older one can't undo a newer one.
    private var switchCount = 0
    /// The device just picked, while the switch to it is being prepared. The menu shows it as selected at once.
    @Published private(set) var switchingTo: AudioObjectID?
    /// The device asked for last, and whether macOS did switch to it (then a change since is macOS's own choice).
    private var requestedID: AudioObjectID?
    private var tookEffect = false

    /// The output was changed outside OpenAux: by a person (Control Center, System Settings) or by macOS itself.
    private struct OutsideMove { let to: AudioObjectID; let at: Date; let isByPerson: Bool }
    private var outsideMove: OutsideMove?
    private let starts = PlaybackStarts()
    private var lastDeviceChange = Date.distantPast
    private var lastOwnSwitch = Date.distantPast
    private var lastCorrection = Date.distantPast

    /// Core Audio doesn't say who changed the output, but macOS's own switching has a pattern: it only moves to
    /// Bluetooth devices, right after one connects, an app starts playing, or we switched away from it.
    private func noteOutsideMove(to id: AudioObjectID) {
        func recent(_ date: Date, _ seconds: TimeInterval) -> Bool { Date().timeIntervalSince(date) < seconds }
        let isBluetooth = devices.first { $0.id == id }?.isBluetooth ?? false
        let isByPerson = !recent(lastDeviceChange, 5)
            && (!isBluetooth || !(recent(lastOwnSwitch, 5) || recent(starts.last, 3)))
        outsideMove = OutsideMove(to: id, at: Date(), isByPerson: isByPerson)
    }

    private func switchTo(_ device: AudioDevice, attempt: Int = 1) {
        switchCount += 1
        let current = switchCount
        // Its remembered volume first, so the sound doesn't start too loud or too quiet and then jump.
        if device.id != defaultID, let saved = deviceVolumes[device.uid], device.canSetVolume,
           abs(device.volume - saved) > 0.01 {
            device.setVolume(saved)
        }
        switchingTo = device.id
        RoutingManager.shared.prepare(for: device) { [weak self] in
            guard let self, self.switchCount == current else { return }
            defer { self.switchingTo = nil }
            self.requestedID = device.id
            self.tookEffect = false
            self.lastOwnSwitch = Date()
            AudioDevice.setDefaultOutput(device.id)
            self.refresh()
            self.verifySwitch(to: device, attempt: attempt)
        }
    }

    private func verifySwitch(to device: AudioDevice, attempt: Int) {
        let current = switchCount
        // Verify the switch took effect; Core Audio occasionally ignores the first request
        // right after a Bluetooth device connects.
        queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.refresh()
            guard self.switchCount == current else { return }
            if self.defaultID == device.id {
                if self.briefStatus == nil || self.status != self.briefStatus { self.status = nil }
            } else if attempt < 3, !self.tookEffect || self.outputLimit.allow() {
                if self.tookEffect { self.lastCorrection = Date() }
                self.switchTo(device, attempt: attempt + 1)
            } else if self.tookEffect {
                self.acceptCurrentOutput()
            } else {
                self.status = L("macOS didn't switch to %@. Try Reset Audio.", device.name)
                self.offerReset = true
            }
        }
    }

    /// macOS keeps switching away from the chosen device: stop insisting and stay where it is.
    private func acceptCurrentOutput() {
        guard let device = defaultDevice else { return }
        preferredUID = device.uid
        showBriefly(L("macOS switched back to %@.", device.name), seconds: 10)
    }

    private func refresh() {
        let before = Set(devices.map(\.uid))
        devices = AudioDevice.allOutputDevices()
        if Set(devices.map(\.uid)) != before { lastDeviceChange = Date() }
        inputDevices = AudioDevice.allInputDevices()
        defaultInputID = AudioDevice.defaultInputID()
        syncHeldMic()
        watchSampleRates()
        let newDefault = AudioDevice.defaultOutputID()
        if newDefault == requestedID { tookEffect = true }
        if newDefault != defaultID {
            starts.outputChanged()
            if let newDefault, newDefault != requestedID {
                noteOutsideMove(to: newDefault)
                requestedID = nil
            } else {
                outsideMove = nil
            }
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
        connector.check() // if the device being connected just arrived, use it before the rules below pick another
        // Same idea for the microphone: macOS likes to switch to AirPods' mic when they connect.
        if keepChosenOutput, !isPaused,
           let preferred = inputDevices.first(where: { $0.uid == preferredInputUID }), preferred.id != defaultInputID {
            let wait = 3 - Date().timeIntervalSince(lastInputAutoSwitch)
            if wait > 0 {
                recheck(after: wait) // macOS switched again right after us: don't leave it on the wrong mic
            } else if inputLimit.allow() {
                lastInputAutoSwitch = Date()
                AudioDevice.setDefaultInput(preferred.id)
            }
        }
        for d in devices where priorityUIDs.contains(d.uid) && knownNames[d.uid] != d.name { knownNames[d.uid] = d.name }
        let current = Set(devices.map(\.uid))
        guard keepChosenOutput, !isPaused else { lastDeviceUIDs = current; return }
        guard switchingTo == nil else { return } // the switch being prepared brings us back here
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
        // Picked in Control Center or System Settings: that counts as much as a click here.
        if let move = outsideMove, move.to == defaultID, target.uid == preferredUID, added.isEmpty {
            if move.isByPerson {
                // A device going away can look like this for a moment, so be sure it's still there.
                let wait = 1 - Date().timeIntervalSince(move.at)
                guard wait <= 0 else { return recheck(after: wait) }
                if Date().timeIntervalSince(lastDeviceChange) > 5 {
                    if let device = defaultDevice { preferredUID = device.uid }
                    return
                }
            } else if Date().timeIntervalSince(lastCorrection) < 10 {
                return acceptCurrentOutput() // again right after we corrected it: someone means it
            }
        }
        // Limited, so we never fight macOS in a loop if it keeps switching away.
        guard outputLimit.allow() else { return acceptCurrentOutput() }
        lastAutoSwitch = Date()
        lastCorrection = Date()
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
        removeRateListeners() // set up again on next refresh
        installSystemListeners()
        defaultID = nil // forces watchDefaultDevice on next refresh
    }

    /// Redraws the kHz labels when a rate changes by itself, e.g. AirPods leaving call quality (24 to 48 kHz).
    private func watchSampleRates() {
        let ids = Set((devices + inputDevices).map(\.id))
        var addr = CA.address(kAudioDevicePropertyNominalSampleRate)
        for (id, block) in rateListeners where !ids.contains(id) {
            AudioObjectRemovePropertyListenerBlock(id, &addr, queue, block)
            rateListeners[id] = nil
        }
        for id in ids where rateListeners[id] == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.objectWillChange.send() }
            if AudioObjectAddPropertyListenerBlock(id, &addr, queue, block) == noErr { rateListeners[id] = block }
        }
    }

    private func removeRateListeners() {
        var addr = CA.address(kAudioDevicePropertyNominalSampleRate)
        for (id, block) in rateListeners { AudioObjectRemovePropertyListenerBlock(id, &addr, queue, block) }
        rateListeners.removeAll()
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
