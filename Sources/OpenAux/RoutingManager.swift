import Combine
import CoreAudio
import Foundation

/// Where an app's audio should go.
enum RouteTarget: Hashable {
    /// Leave the app alone (it plays wherever it's set to).
    case none
    /// Send it to whatever the Mac's output is, following changes.
    case systemOutput
    /// Send it to one specific device (by UID). Falls back to the Mac's output while it's disconnected.
    case device(String)

    var storageValue: String? {
        switch self {
        case .none: return nil
        case .systemOutput: return "system"
        case .device(let uid): return uid
        }
    }

    init(storageValue: String?) {
        switch storageValue {
        case nil: self = .none
        case "system": self = .systemOutput
        case let uid?: self = .device(uid)
        }
    }
}

/// Keeps per-app routes running as apps start/quit and devices come and go.
final class RoutingManager: ObservableObject {
    static let shared = RoutingManager()

    @Published private(set) var apps: [AudioApp] = []
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var targets: [String: RouteTarget] = [:]

    /// Per-app volume (0...2: 1 = unchanged, above 1 = boost), persisted.
    @Published private(set) var volumes: [String: Float] = [:]
    /// Muted apps (bundle IDs), persisted. Muting keeps the volume setting for when it's unmuted.
    @Published private(set) var muted: Set<String> = []
    /// Off by default so a slider can't be pushed past 100% by accident. Turning it off brings boosted apps back to 100%.
    @Published var allowBoost: Bool = UserDefaults.standard.bool(forKey: "allowBoost") {
        didSet {
            UserDefaults.standard.set(allowBoost, forKey: "allowBoost")
            guard !allowBoost else { return }
            for app in apps where volume(for: app) > 1 { setVolume(1, for: app) }
            for (id, v) in volumes where v > 1 {
                volumes[id] = 1
                gainPointer(id).pointee = effectiveGain(id)
            }
            UserDefaults.standard.set(volumes.mapValues { Double($0) }, forKey: "appVolumes")
        }
    }
    /// Larger audio buffers are for a Mac that's too busy for the small ones. They add delay.
    @Published var bufferSize = BufferSize(rawValue: UserDefaults.standard.integer(forKey: "bufferSize")) ?? .standard {
        didSet {
            guard bufferSize != oldValue, !Demo.isOn else { return }
            UserDefaults.standard.set(bufferSize.rawValue, forKey: "bufferSize")
            AppRoute.bufferSize = bufferSize
            for route in Array(routes.values) + retiring.values.flatMap({ $0 }) { (route as? AppRoute)?.rebuildIfNeeded() }
            deviceRoutes.values.forEach { $0.route.rebuildIfNeeded() }
        }
    }
    /// Apps that skip OpenAux, always or while Bypass DAW is on. Their other settings are kept for later.
    @Published private(set) var skipping = SkipRules()
    /// The Bypass DAW button in the menu, added in Settings › Advanced.
    @Published var showsBypass = UserDefaults.standard.bool(forKey: "bypassButton") {
        didSet {
            guard !Demo.isOn else { return }
            UserDefaults.standard.set(showsBypass, forKey: "bypassButton")
            if !showsBypass { setBypass(false) }
        }
    }
    /// Gain values read by running routes on the audio thread; one stable pointer per app.
    private var gains: [String: UnsafeMutablePointer<Float32>] = [:]
    private var routes: [String: Route] = [:]
    /// Apps back at 100% whose route is still running, and since when.
    private var idle: [String: Date] = [:]
    /// Routes being replaced: they keep playing until the new one is ready, then fade out.
    private var retiring: [String: [Route]] = [:]
    private var handOvers: [String: HandOver] = [:]
    /// Routes fading out, about to stop.
    private var fading: [Route] = []
    /// The Mac output about to be set: routes already go there while macOS still uses the old one.
    private var upcoming: AudioObjectID?
    private var preparation = 0
    private var routeProcesses: [String: [AudioObjectID]] = [:]
    private var routeDevices: [String: AudioObjectID] = [:]
    /// The devices apps play to by themselves, for those left on "Set by the app" whose volume changed.
    private var ownOutputs: [String: OwnOutput] = [:]
    /// Apps that follow the Mac's output need a moment to move after it changes.
    private var outputChanged = Date.distantPast
    private var lastMain = AudioDevice.defaultOutputID().flatMap { AudioDevice(id: $0)?.uid }
    /// Processes whose device is watched, and how.
    private var watched: (processes: [AudioObjectID], block: AudioObjectPropertyListenerBlock)?
    /// EQ and Mono for whatever plays on a device by itself, by device UID. Routes to that device apply them too.
    private var deviceRoutes: [String: (route: AppRoute, device: AudioObjectID)] = [:]
    /// Device routes whose EQ and Mono were turned off, and since when. They pass the sound through for a while.
    private var idleDevices: [String: Date] = [:]
    private let fullVolume: UnsafeMutablePointer<Float32> = {
        let p = UnsafeMutablePointer<Float32>.allocate(capacity: 1); p.initialize(to: 1); return p
    }()
    /// Whether macOS lets us capture, checked before the first device route. nil: not known yet.
    private var canCapture: Bool?
    private var captureCheck: CaptureCheck?
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var pending: DispatchWorkItem?

    private init() {
        if Demo.isOn {
            apps = Demo.apps; targets = Demo.targets; volumes = Demo.volumes; muted = Demo.muted
            allowBoost = Demo.boost
            skipping = Demo.skipping; showsBypass = Demo.showsBypass
            return
        }
        AppRoute.bufferSize = bufferSize
        let stored = UserDefaults.standard.dictionary(forKey: "appRoutes") as? [String: String] ?? [:]
        targets = stored.mapValues { RouteTarget(storageValue: $0) }
        UserDefaults.standard.removeObject(forKey: "appSpatialModes") // spatial experiment removed
        volumes = (UserDefaults.standard.dictionary(forKey: "appVolumes") as? [String: Double] ?? [:]).mapValues { Float($0) }
        if !allowBoost, volumes.values.contains(where: { $0 > 1 }) { // boosts saved before the switch existed
            volumes = volumes.mapValues { min($0, 1) }
            UserDefaults.standard.set(volumes.mapValues { Double($0) }, forKey: "appVolumes")
        }
        muted = Set(UserDefaults.standard.stringArray(forKey: "appMuted") ?? [])
        skipping.apps = SkipRules.apps(from: UserDefaults.standard.dictionary(forKey: "excludedApps") as? [String: String] ?? [:])
        skipping.isBypassing = showsBypass && UserDefaults.standard.bool(forKey: "bypassDAW")
        AudioApp.alsoFound = Set(skipping.apps.keys)
        DeviceEffects.shared.changed = { [weak self] in self?.effectsChanged() }
        refreshAppList()
        // Start saved routes after launch finishes: the first tap can wait on macOS's
        // audio-recording permission prompt, which shouldn't hold up the menu and window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh() }
        installListeners()
        // Playing/silent state isn't covered by a system notification; a light poll keeps the list current.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.refreshAppList()
            if self.hasMovedApp { self.refresh(listsApps: false) }
            self.releaseIdleRoutes()
            self.releaseIdleDevices()
            // Nobody should find their next session bypassed because they forgot.
            if self.skipping.isBypassing, !self.isBypassableAppOpen { self.setBypass(false) }
        }
    }

    /// Puts routes back after they were stopped for a Reset Audio that didn't happen.
    func resume() {
        isPaused = false
        refresh()
    }

    /// Call after macOS's audio service restarts: old listeners and taps are gone.
    func reconnect() {
        for (addr, block) in listeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(CA.system, &a, .main, block)
        }
        listeners.removeAll()
        stopAll()
        installListeners()
        resume()
    }

    private func installListeners() {
        for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDevices,
                         kAudioHardwarePropertyDefaultOutputDevice] {
            var addr = CA.address(selector)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                // The output changed: follow at once, before macOS moves the apps themselves.
                if selector == kAudioHardwarePropertyDefaultOutputDevice { self?.macOutputChanged() }
                // An app that skips OpenAux started another process: leave it out at once.
                if selector == kAudioHardwarePropertyProcessObjectList { self?.leaveOutNewProcesses() }
                self?.scheduleRefresh()
            }
            if AudioObjectAddPropertyListenerBlock(CA.system, &addr, .main, block) == noErr {
                listeners.append((addr, block))
            }
        }
    }

    /// Apps shown in the menu: anything playing, anything routed, and DAWs.
    var listedApps: [AudioApp] {
        apps.filter { $0.isPlaying || needsRoute($0.bundleID) || $0.isDAW || skipState(of: $0) != .none }
    }

    /// Real outputs that listed apps play to, or are set to, besides the Mac's own.
    func sideDevices(besides main: AudioObjectID?, of devices: [AudioDevice]) -> [AudioDevice] {
        var used: Set<AudioObjectID> = []
        for app in listedApps {
            switch skipState(of: app) == .none ? target(for: app) : .none {
            case .systemOutput: break
            case .device(let uid): if let device = devices.first(where: { $0.uid == uid }) { used.insert(device.id) }
            case .none:
                if let id = routeDevices[app.bundleID] { used.insert(id) } else { used.formUnion(app.outputDeviceIDs) }
            }
        }
        return devices.filter { $0.id != main && !$0.isVirtual && used.contains($0.id) }
    }

    func target(for app: AudioApp) -> RouteTarget { targets[app.bundleID, default: .none] }

    func setTarget(_ target: RouteTarget, for app: AudioApp) {
        if targets[app.bundleID] == target { routeDevices[app.bundleID] = nil } // picked again: rebuild it
        targets[app.bundleID] = target
        idle[app.bundleID] = nil // an explicit choice applies right away
        UserDefaults.standard.set(targets.compactMapValues { $0.storageValue }, forKey: "appRoutes")
        refresh()
    }

    /// "Sync all": every listed app ends up on the Mac's output. Apps already playing there are just
    /// un-routed; apps that play to their own device (like a DAW on the speakers) follow the Mac
    /// output through OpenAux. Routes already going to the right device aren't rebuilt, so nothing that
    /// is playing gets interrupted.
    func syncAllToMacOutput() {
        for app in listedApps where skipState(of: app) == .none { targets[app.bundleID] = syncTarget(for: app) }
        // Saved routes of apps that aren't open right now are cleared too, so they don't come back later.
        let listed = Set(listedApps.map(\.bundleID))
        for id in targets.keys where !listed.contains(id) && skipping.apps[id] == nil {
            targets[id] = AudioApp.isDAW(id) ? .systemOutput : RouteTarget.none
        }
        UserDefaults.standard.set(targets.compactMapValues { $0.storageValue }, forKey: "appRoutes")
        refresh()
    }

    /// True when every listed app already plays to the Mac output.
    var isSyncedToMacOutput: Bool {
        listedApps.allSatisfy { skipState(of: $0) != .none || targets[$0.bundleID, default: .none] == syncTarget(for: $0) }
    }

    private func syncTarget(for app: AudioApp) -> RouteTarget {
        let macOutput = AudioDevice.defaultOutputID()
        let playsToMacOutput = app.outputDeviceIDs.allSatisfy { $0 == macOutput }
        let ownDevice = app.isDAW
        return playsToMacOutput && !ownDevice ? .none : .systemOutput
    }

    // MARK: Apps that skip OpenAux

    func skipState(of app: AudioApp) -> SkipRules.State { skipping.state(of: app.bundleID, isDAW: app.isDAW) }

    private func skips(_ bundleID: String) -> Bool {
        skipping.state(of: bundleID, isDAW: AudioApp.isDAW(bundleID)) != .none
    }

    private var isBypassableAppOpen: Bool { AudioApp.isOpen { skipping.canBypass($0, isDAW: AudioApp.isDAW($0)) } }

    /// Whether the Bypass DAW button has anything to bypass.
    var canBypass: Bool { apps.contains { skipping.canBypass($0.bundleID, isDAW: $0.isDAW) } }

    func setBypass(_ isOn: Bool) {
        guard skipping.isBypassing != isOn else { return }
        var new = skipping
        new.isBypassing = isOn
        setSkipping(new)
    }

    /// Adds an app to Excluded apps, changes when it's skipped, or takes it off the list (nil).
    func setExcluded(_ bundleID: String, _ when: SkipRules.When?) {
        var new = skipping
        new.apps[bundleID] = when
        setSkipping(new)
    }

    private func setSkipping(_ new: SkipRules) {
        skipping = new
        guard !Demo.isOn else { return }
        AudioApp.alsoFound = Set(new.apps.keys)
        UserDefaults.standard.set(new.saved, forKey: "excludedApps")
        UserDefaults.standard.set(new.isBypassing, forKey: "bypassDAW")
        refresh()
        SideOutputs.shared.update()
    }

    private func leaveOutNewProcesses() {
        guard !isPaused, !deviceRoutes.isEmpty, skipping.isBypassing || !skipping.apps.isEmpty else { return }
        refreshAppList()
        leaveOutRoutedApps()
    }

    /// An app whose sound would move from headphones (or an interface) to speakers if it skipped OpenAux.
    /// With a microphone on, that can cause feedback.
    struct SpeakerMove: Equatable { let speakers, now: String }

    /// `new`: what `skipping` is about to become.
    func speakerMove(with new: SkipRules) -> SpeakerMove? {
        for app in apps where skipState(of: app) == .none && new.state(of: app.bundleID, isDAW: app.isDAW) != .none {
            guard let now = destinationDevice(of: app), now.canCrossfeed else { continue }
            var own = app.outputDeviceIDs.compactMap { AudioDevice(id: $0) }
            // Not playing yet, so its own device isn't known: most likely the Mac's output.
            if own.isEmpty, let main = AudioDevice.defaultOutputID().flatMap({ AudioDevice(id: $0) }) { own = [main] }
            if let speakers = own.first(where: { !$0.canCrossfeed && $0.id != now.id }) {
                return SpeakerMove(speakers: speakers.name, now: now.name)
            }
        }
        return nil
    }

    func speakerMove(excluding bundleID: String, _ when: SkipRules.When) -> SpeakerMove? {
        var new = skipping
        new.apps[bundleID] = when
        return speakerMove(with: new)
    }

    var speakerMoveOnBypass: SpeakerMove? {
        var new = skipping
        new.isBypassing = true
        return speakerMove(with: new)
    }

    /// Where OpenAux plays an app now; nil when it plays by itself.
    private func destinationDevice(of app: AudioApp) -> AudioDevice? {
        if Demo.isOn {
            guard case .device(let uid) = target(for: app) else { return nil }
            return Demo.outputs.first { $0.uid == uid }
        }
        return routeDevices[app.bundleID].flatMap { AudioDevice(id: $0) }
    }

    // MARK: Warnings

    /// Whether anything could be limited or go over: an app is boosted, or crossfeed or EQ is on without headroom.
    var canWarn: Bool {
        guard !isPaused else { return false }
        if routes.keys.contains(where: { volumes[$0, default: 1] > 1 }) { return true }
        guard !DeviceEffects.shared.hasHeadroom else { return false }
        return Set(deviceRoutes.keys).union(routes.values.map(\.outputUID))
            .contains { DeviceEffects.shared.effect(for: $0)?.raisesPeaks == true }
    }

    /// The apps being limited and the outputs with overs right now, as factors. See `LevelWarnings`.
    var warnings: (limited: [String: Float], overs: [String: Float], clips: [String: Float]) {
        var limited: [String: Float] = [:], overs: [String: Float] = [:], clips: [String: Float] = [:]
        func note(_ route: AppRoute) {
            if route.over > 1 { overs[route.outputUID] = max(overs[route.outputUID] ?? 1, route.over) }
            if route.clip > 1 { clips[route.outputUID] = max(clips[route.outputUID] ?? 1, route.clip) }
        }
        for (id, route) in routes {
            guard let route = route as? AppRoute else { continue }
            if route.limited > 1, !muted.contains(id) { limited[id] = route.limited }
            note(route)
        }
        deviceRoutes.values.forEach { note($0.route) }
        return (limited, overs, clips)
    }

    static let maxBoost: Float = 2 // +6 dB

    var maxVolume: Float { allowBoost ? RoutingManager.maxBoost : 1 }

    func volume(for app: AudioApp) -> Float { volumes[app.bundleID, default: 1] }

    /// Changing volume needs the app's audio to pass through OpenAux, so an unrouted app is
    /// quietly sent to the Mac's output (where it was playing anyway) while its volume isn't 100%.
    func setVolume(_ value: Float, for app: AudioApp) {
        var v = min(max(value, 0), maxVolume)
        if abs(v - 1) < 0.03 { v = 1 } // snap to 100% so "unchanged" is easy to hit
        let wasNeeded = needsRoute(app.bundleID)
        volumes[app.bundleID] = v
        gainPointer(app.bundleID).pointee = effectiveGain(app.bundleID)
        UserDefaults.standard.set(volumes.mapValues { Double($0) }, forKey: "appVolumes")
        gainChanged(app.bundleID, wasNeeded: wasNeeded)
        LevelWarnings.shared.watch()
    }

    func isMuted(_ app: AudioApp) -> Bool { muted.contains(app.bundleID) }

    /// Mutes by silencing the app's tap, so like volume it routes an unrouted app through OpenAux.
    func toggleMute(for app: AudioApp) {
        let wasNeeded = needsRoute(app.bundleID)
        if muted.contains(app.bundleID) { muted.remove(app.bundleID) } else { muted.insert(app.bundleID) }
        gainPointer(app.bundleID).pointee = effectiveGain(app.bundleID)
        UserDefaults.standard.set(Array(muted), forKey: "appMuted")
        gainChanged(app.bundleID, wasNeeded: wasNeeded)
    }

    /// Starting or stopping a route interrupts the app's sound for a moment. So when a volume comes back to 100%
    /// (or a mute is lifted), the route stays, passing the sound through unchanged. Otherwise every pass of a
    /// slider over 100% would cut the sound. `releaseIdleRoutes` ends it later.
    private func gainChanged(_ bundleID: String, wasNeeded: Bool) {
        let isNeeded = needsRoute(bundleID)
        guard isNeeded != wasNeeded else {
            if idle[bundleID] != nil { idle[bundleID] = Date() }
            return
        }
        if !isNeeded, routes[bundleID] != nil {
            idle[bundleID] = Date()
        } else if isNeeded, idle.removeValue(forKey: bundleID) != nil, routes[bundleID] != nil {
            return // still running, and kept on the right output by refresh()
        } else {
            refresh()
        }
    }

    /// Ends routes kept only to avoid an interruption: once the app is silent, so nobody hears it, or if it plays
    /// to several devices on its own and should go back there (not while its slider is still being moved).
    private func releaseIdleRoutes() {
        let output = AudioDevice.defaultOutputID()
        let done = idle.filter { id, since in
            guard Date().timeIntervalSince(since) > 2, upcoming == nil else { return false }
            guard let app = apps.first(where: { $0.bundleID == id }) else { return true }
            return !app.isPlaying || (app.outputDeviceIDs.count > 1 && app.outputDeviceIDs.contains { $0 != output })
        }
        guard !done.isEmpty else { return }
        done.keys.forEach { idle[$0] = nil }
        refresh()
        SideOutputs.shared.update()
    }

    private func effectiveGain(_ bundleID: String) -> Float32 {
        muted.contains(bundleID) ? 0 : volumes[bundleID, default: 1]
    }

    private func needsRoute(_ bundleID: String) -> Bool {
        guard !skips(bundleID) else { return false }
        return targets[bundleID, default: .none] != .none || abs(volumes[bundleID, default: 1] - 1) > 0.001 || muted.contains(bundleID)
    }

    private func gainPointer(_ bundleID: String) -> UnsafeMutablePointer<Float32> {
        if let p = gains[bundleID] { return p }
        let p = UnsafeMutablePointer<Float32>.allocate(capacity: 1)
        p.initialize(to: effectiveGain(bundleID))
        gains[bundleID] = p
        return p
    }

    /// True while Reset Audio waits for the password, so a device change can't restart routes under it.
    private var isPaused = false

    func stopAll() {
        isPaused = true
        for key in Set(routes.keys).union(retiring.keys) { stopRoute(key) }
        fading.forEach { $0.stop() }
        fading.removeAll()
        for uid in deviceRoutes.keys { stopDeviceRoute(uid) }
        captureCheck?.stop(); captureCheck = nil
        watchOwnDevices()
    }

    // MARK: Internals

    /// Device changes arrive in bursts (e.g. AirPods connecting); wait for them to settle.
    private func scheduleRefresh() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func refreshAppList() {
        let newApps = AudioApp.all()
        if newApps != apps { apps = newApps }
        let main = AudioDevice.defaultOutputID().flatMap { AudioDevice(id: $0)?.uid }
        if main != lastMain { lastMain = main; outputChanged = Date() } // before its notification arrives
        let isSettled = upcoming == nil && Date().timeIntervalSince(outputChanged) > 3
        for app in newApps {
            ownOutputs[app.bundleID, default: OwnOutput()].update(
                devices: app.outputDeviceIDs.map { AudioDevice(id: $0)?.uid ?? "" }, main: main,
                isPlaying: app.isPlaying, isSettled: isSettled)
        }
        for id in ownOutputs.keys where !newApps.contains(where: { $0.bundleID == id }) { ownOutputs[id] = nil }
    }

    /// Where an app's sound should go through OpenAux; nil: leave the app alone.
    private func destination(of bundleID: String, main: String?, isConnected: (String) -> Bool) -> String? {
        guard !skips(bundleID) else { return nil }
        switch targets[bundleID, default: .none] {
        case .none:
            guard needsRoute(bundleID) || idle[bundleID] != nil else { return nil }
            return ownOutputs[bundleID, default: OwnOutput()].destination(main: main, isConnected: isConnected)
        case .systemOutput: return main
        case .device(let uid): return isConnected(uid) ? uid : main
        }
    }

    /// Whether an app left on "Set by the app" now plays to another device than its route does.
    private var hasMovedApp: Bool {
        guard !isPaused, upcoming == nil else { return false }
        let captured = apps.filter { routes[$0.bundleID] != nil && target(for: $0) == .none }
        guard !captured.isEmpty else { return false }
        let devices = AudioDevice.allOutputDevices(), mainID = AudioDevice.defaultOutputID()
        let main = devices.first { $0.id == mainID }?.uid
        return captured.contains { app in
            let wanted = destination(of: app.bundleID, main: main) { uid in devices.contains { $0.uid == uid } }
            return wanted != nil && wanted != routes[app.bundleID]?.outputUID
        }
    }

    /// The device an app left on "Set by the app" really plays to, if that's certain.
    func ownDevice(of app: AudioApp) -> AudioDevice? {
        if let id = routeDevices[app.bundleID] { return AudioDevice(id: id) }
        return app.outputDeviceIDs.count == 1 ? AudioDevice(id: app.outputDeviceIDs[0]) : nil
    }

    /// Notices at once when such an app switches device, instead of at the next poll.
    private func watchOwnDevices() {
        let processes = isPaused ? [] : apps.filter { routes[$0.bundleID] != nil && target(for: $0) == .none }.flatMap(\.processObjectIDs).sorted()
        guard processes != watched?.processes ?? [] else { return }
        var address = CA.address(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
        if let watched { for id in watched.processes { AudioObjectRemovePropertyListenerBlock(id, &address, .main, watched.block) } }
        watched = nil
        guard !processes.isEmpty else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleRefresh() }
        for id in processes { AudioObjectAddPropertyListenerBlock(id, &address, .main, block) }
        watched = (processes, block)
    }

    /// Call before changing the Mac output. Starts the new routes and fades over to them, then calls
    /// `switchOutput`. macOS moves the apps only after that, so the old device never plays their interruptions.
    /// A newer call replaces one that's still waiting.
    func prepare(for device: AudioDevice, then switchOutput: @escaping () -> Void) {
        preparation += 1
        let wasPreparing = upcoming != nil
        upcoming = nil
        guard !Demo.isOn, !isPaused, device.id != AudioDevice.defaultOutputID() else {
            if wasPreparing { refresh() } // changed back before the switch: so must the routes
            return switchOutput()
        }
        upcoming = device.id
        refresh(isEarly: true, listsApps: false) // looking for apps can take a while; the next refresh does it
        let waiting = apps.filter { AudioApp.isPlaying($0.processObjectIDs) && routes[$0.bundleID]?.outputUID == device.uid
            && !(retiring[$0.bundleID] ?? []).isEmpty }.map(\.bundleID)
        guard !waiting.isEmpty else { return finishPreparing(switchOutput) }
        waitForRoutes(waiting, run: preparation, started: Date(), then: switchOutput)
    }

    private func waitForRoutes(_ ids: [String], run: Int, started: Date, then switchOutput: @escaping () -> Void) {
        guard run == preparation else { return }
        // Usually about 0.05 s. A slow device mustn't hold up the switch for long.
        let isReady = ids.allSatisfy { handOvers[$0]?.isDone ?? true } || Date().timeIntervalSince(started) > 0.5
        // Once ready, the extra time is for the fade.
        DispatchQueue.main.asyncAfter(deadline: .now() + (isReady ? 0.03 : 0.005)) { [weak self] in
            guard let self, run == self.preparation else { return }
            if isReady { self.finishPreparing(switchOutput) } else {
                self.waitForRoutes(ids, run: run, started: started, then: switchOutput)
            }
        }
    }

    private func finishPreparing(_ switchOutput: () -> Void) {
        let run = preparation
        switchOutput()
        // If macOS doesn't switch after all, go back to the output it uses.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, run == self.preparation, self.upcoming != nil else { return }
            self.upcoming = nil
            self.refresh()
        }
    }

    private func macOutputChanged() {
        outputChanged = Date()
        if upcoming == AudioDevice.defaultOutputID() { upcoming = nil }
        (Array(routes.values) + retiring.values.flatMap { $0 }).forEach { $0.expectGaps() }
        refresh(isEarly: true)
    }

    /// `isEarly`: a device may not be ready yet, so if a route can't start, keep the old one; another refresh follows.
    private func refresh(isEarly: Bool = false, listsApps: Bool = true) {
        guard !Demo.isOn else { return }
        guard !isPaused else { return }
        if listsApps { refreshAppList() }
        let devices = AudioDevice.allOutputDevices(), devicesBefore = routeDevices
        let systemUID = (upcoming ?? AudioDevice.defaultOutputID()).flatMap { id in devices.first { $0.id == id }?.uid }

        for app in apps {
            let wantedUID = destination(of: app.bundleID, main: systemUID) { uid in devices.contains { $0.uid == uid } }
            guard let wantedUID, let device = devices.first(where: { $0.uid == wantedUID }) else {
                // For recording, a fade would only make the gap longer.
                stopRoute(app.bundleID, fading: !skips(app.bundleID))
                if errors[app.bundleID] != nil { errors[app.bundleID] = nil }
                continue
            }
            // Already running to the right place with the same processes: nothing to do. A device that
            // dropped out and came back has a new ID, and its old route is dead, so that one is rebuilt.
            if routes[app.bundleID]?.outputUID == wantedUID, routeDevices[app.bundleID] == device.id,
               routeProcesses[app.bundleID] == app.processObjectIDs { continue }

            // The old route plays on until the new one is ready. Stopping it first would cut the sound off,
            // and let the app play from its own device (e.g. the speakers) in between.
            let route: Route = AppRoute(source: .processes(app.processObjectIDs), outputUID: wantedUID,
                                        gain: gainPointer(app.bundleID), effect: DeviceEffects.shared.effect(for: wantedUID),
                                        headroom: DeviceEffects.shared.hasHeadroom)
            do {
                try route.start()
                if let old = routes[app.bundleID] { retiring[app.bundleID, default: []].append(old) }
                routes[app.bundleID] = route
                let old = retiring[app.bundleID] ?? []
                handOvers[app.bundleID]?.cancel()
                handOvers[app.bundleID] = HandOver(to: route, from: old, hold: extraLatency(of: device, after: old, in: devices))
                handOver(to: route, bundleID: app.bundleID, started: Date())
                routeProcesses[app.bundleID] = app.processObjectIDs
                routeDevices[app.bundleID] = device.id
                errors[app.bundleID] = nil
            } catch {
                if isEarly { continue }
                stopRoute(app.bundleID)
                errors[app.bundleID] = error.localizedDescription
            }
        }

        // Apps that quit: drop their routes.
        let running = Set(apps.map(\.bundleID))
        for key in routes.keys where !running.contains(key) { stopRoute(key) }
        for key in errors.keys where !running.contains(key) { errors[key] = nil }
        refreshDeviceRoutes(devices, isEarly: isEarly)
        watchOwnDevices()
        if routeDevices != devicesBefore { // the menu shows where apps play
            objectWillChange.send()
            SideOutputs.shared.update()
        }
    }

    // MARK: EQ and Mono

    private func effectsChanged() {
        guard !Demo.isOn, !isPaused else { return }
        for route in Array(routes.values) + retiring.values.flatMap({ $0 }) {
            (route as? AppRoute)?.setEffect(DeviceEffects.shared.effect(for: route.outputUID), headroom: DeviceEffects.shared.hasHeadroom)
        }
        refreshDeviceRoutes(AudioDevice.allOutputDevices(), isEarly: false)
    }

    /// Every connected device with EQ or Mono on gets a route for what plays on it. Apps with their own route are left
    /// out, or they would play twice, and so are apps that skip OpenAux. With nothing on, there are no such routes at all.
    private func refreshDeviceRoutes(_ devices: [AudioDevice], isEarly: Bool) {
        for (uid, entry) in deviceRoutes where !devices.contains(where: { $0.uid == uid && $0.id == entry.device }) { stopDeviceRoute(uid) }
        if let check = captureCheck, !devices.contains(where: { $0.id == check.device }) { check.stop(); captureCheck = nil } // unplugged meanwhile
        let effects = DeviceEffects.shared
        for uid in effects.problems.keys where !devices.contains(where: { $0.uid == uid }) { effects.setProblem(nil, uid: uid) }
        for device in devices {
            let effect = DeviceEffects.shared.effect(for: device.uid)
            if let entry = deviceRoutes[device.uid] {
                entry.route.setEffect(effect, headroom: effects.hasHeadroom)
                if effect != nil { idleDevices[device.uid] = nil } else if idleDevices[device.uid] == nil { idleDevices[device.uid] = Date() }
                continue
            }
            // Without our own process in the list, the route would capture itself.
            guard effect != nil, let except = routedProcesses() else { continue }
            guard canCapture == true else { checkCapture(on: device, own: except[0]); continue }
            let route = AppRoute(source: .device(except: except), outputUID: device.uid, gain: fullVolume, effect: effect, headroom: effects.hasHeadroom)
            route.failed = { [weak self, weak route] error in
                guard let self, self.deviceRoutes[device.uid]?.route === route else { return }
                self.stopDeviceRoute(device.uid)
                effects.setProblem(error.localizedDescription, uid: device.uid)
            }
            do {
                try route.start()
                deviceRoutes[device.uid] = (route, device.id)
            } catch {
                route.stop()
                if isEarly { scheduleRefresh() } else { effects.setProblem(error.localizedDescription, uid: device.uid) }
            }
        }
        leaveOutRoutedApps()
        LevelWarnings.shared.watch()
    }

    /// EQ and Mono wait until this is known, so their buttons are never on without doing anything.
    private func checkCapture(on device: AudioDevice, own: AudioObjectID) {
        guard canCapture == false || captureCheck == nil else { return } // already checking
        captureCheck?.stop()
        canCapture = nil
        let check = CaptureCheck(device: device.id)
        captureCheck = check
        do {
            try check.start(own: own) { [weak self] result in
                guard let self, self.captureCheck === check else { return }
                let effects = DeviceEffects.shared
                self.canCapture = result == .allowed
                if result == .allowed {
                    self.captureCheck = nil
                    effects.retry() // also if it was blocked at first
                } else {
                    effects.setProblemEverywhere(RouteError.blocked.localizedDescription)
                }
            }
        } catch {
            captureCheck = nil
            DeviceEffects.shared.setProblem(error.localizedDescription, uid: device.uid)
        }
    }

    /// Our own process, every app with a route of its own, and apps that skip OpenAux; nil while macOS doesn't know our process yet.
    private func routedProcesses() -> [AudioObjectID]? {
        guard let own = Self.ownProcess else { return nil }
        return [own] + Set(capturedProcesses + skippedProcesses).sorted()
    }

    /// Our own process, as Core Audio knows it.
    static var ownProcess: AudioObjectID? {
        var pid = ProcessInfo.processInfo.processIdentifier, own = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = CA.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        guard AudioObjectGetPropertyData(CA.system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &own) == noErr,
              own != kAudioObjectUnknown else { return nil }
        return own
    }

    private var capturedProcesses: [AudioObjectID] {
        (Array(routes.values) + retiring.values.flatMap { $0 } + fading).compactMap { $0 as? AppRoute }.flatMap(\.processes)
    }
    private var skippedProcesses: [AudioObjectID] { apps.filter { skipState(of: $0) != .none }.flatMap(\.processObjectIDs) }

    /// Whose sound reaches an output. A tap also hears apps that another tap silenced, so those must be left out.
    enum Audible: Equatable { case only([AudioObjectID]), except([AudioObjectID]) }

    /// For the level meter. With Mono, crossfeed or EQ on, OpenAux plays everything there except apps that skip it.
    func audible(on uid: String) -> Audible? {
        if deviceRoutes[uid] != nil {
            guard let own = Self.ownProcess else { return nil }
            return .only([own] + Set(skippedProcesses).sorted())
        }
        return .except(Set(capturedProcesses).sorted())
    }

    private func leaveOutRoutedApps() {
        guard !deviceRoutes.isEmpty, let except = routedProcesses() else { return }
        deviceRoutes.values.forEach { $0.route.setExcept(except) }
    }

    /// Ends device routes that no longer change anything: when nothing plays there, once the sound has paused, or after
    /// half a minute. Until then EQ can be switched on and off to compare, without a pause each time.
    private func releaseIdleDevices() {
        for (uid, since) in idleDevices {
            guard let entry = deviceRoutes[uid] else { idleDevices[uid] = nil; continue }
            let age = Date().timeIntervalSince(since)
            if age > 2, !entry.route.isActive || entry.route.hasPaused || age > 30 { stopDeviceRoute(uid) }
        }
    }

    private func stopDeviceRoute(_ uid: String) {
        deviceRoutes.removeValue(forKey: uid)?.route.stop()
        idleDevices[uid] = nil
    }

    func isRouted(_ app: AudioApp) -> Bool { routes[app.bundleID] != nil }

    /// Bluetooth is heard later than other devices, which would leave a short silence: the old device plays on that long.
    private func extraLatency(of device: AudioDevice, after old: [Route], in devices: [AudioDevice]) -> TimeInterval {
        guard device.isBluetooth, let uid = old.last?.outputUID,
              let before = devices.first(where: { $0.uid == uid }), before.id != device.id else { return 0 }
        return min(0.3, max(0, device.outputLatency - before.outputLatency))
    }

    /// Clears up once `HandOver` has faded over to the new route (Bluetooth can take a second to start).
    private func handOver(to route: Route, bundleID: String, started: Date) {
        guard routes[bundleID] === route else { return } // stopped or replaced meanwhile
        // Not running yet: wait, unless the app is silent (then it doesn't run either) or it never starts.
        guard handOvers[bundleID]?.isDone == true || Date().timeIntervalSince(started) > 3 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
                self?.handOver(to: route, bundleID: bundleID, started: started)
            }
            return
        }
        handOvers.removeValue(forKey: bundleID)?.cancel()
        route.fadeIn()
        retire(retiring.removeValue(forKey: bundleID) ?? [])
    }

    /// Fades routes out, then stops them. The extra time lets the device play what it already has.
    private func retire(_ old: [Route]) {
        guard !old.isEmpty else { return }
        old.forEach { $0.fadeOut() }
        fading.append(contentsOf: old)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            old.forEach { $0.stop() }
            self?.fading.removeAll { route in old.contains { $0 === route } }
            self?.leaveOutRoutedApps()
        }
    }

    private func stopRoute(_ bundleID: String, fading: Bool = false) {
        handOvers.removeValue(forKey: bundleID)?.cancel()
        let old = (retiring.removeValue(forKey: bundleID) ?? []) + [routes[bundleID]].compactMap { $0 }
        if fading { retire(old) } else { old.forEach { $0.stop() } }
        routes[bundleID] = nil
        idle[bundleID] = nil
        routeProcesses[bundleID] = nil
        routeDevices[bundleID] = nil
        leaveOutRoutedApps()
    }
}
