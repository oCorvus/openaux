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
    /// Gain values read by running routes on the audio thread; one stable pointer per app.
    private var gains: [String: UnsafeMutablePointer<Float32>] = [:]
    private var routes: [String: Route] = [:]
    private var routeProcesses: [String: [AudioObjectID]] = [:]
    private var routeDevices: [String: AudioObjectID] = [:]
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var pending: DispatchWorkItem?

    private init() {
        if Demo.isOn {
            apps = Demo.apps; targets = Demo.targets; volumes = Demo.volumes; muted = Demo.muted
            return
        }
        let stored = UserDefaults.standard.dictionary(forKey: "appRoutes") as? [String: String] ?? [:]
        targets = stored.mapValues { RouteTarget(storageValue: $0) }
        UserDefaults.standard.removeObject(forKey: "appSpatialModes") // spatial experiment removed
        volumes = (UserDefaults.standard.dictionary(forKey: "appVolumes") as? [String: Double] ?? [:]).mapValues { Float($0) }
        if !allowBoost, volumes.values.contains(where: { $0 > 1 }) { // boosts saved before the switch existed
            volumes = volumes.mapValues { min($0, 1) }
            UserDefaults.standard.set(volumes.mapValues { Double($0) }, forKey: "appVolumes")
        }
        muted = Set(UserDefaults.standard.stringArray(forKey: "appMuted") ?? [])
        refreshAppList()
        // Start saved routes after launch finishes: the first tap can wait on macOS's
        // audio-recording permission prompt, which shouldn't hold up the menu and window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh() }
        installListeners()
        // Playing/silent state isn't covered by a system notification; a light poll keeps the list current.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refreshAppList() }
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
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleRefresh() }
            if AudioObjectAddPropertyListenerBlock(CA.system, &addr, .main, block) == noErr {
                listeners.append((addr, block))
            }
        }
    }

    /// Apps shown in the menu: anything playing, anything routed, and DAWs.
    var listedApps: [AudioApp] {
        apps.filter { $0.isPlaying || needsRoute($0.bundleID)
            || $0.isDAW }
    }

    func target(for app: AudioApp) -> RouteTarget { targets[app.bundleID, default: .none] }

    func setTarget(_ target: RouteTarget, for app: AudioApp) {
        targets[app.bundleID] = target
        UserDefaults.standard.set(targets.compactMapValues { $0.storageValue }, forKey: "appRoutes")
        stopRoute(app.bundleID) // force a rebuild with the new target
        refresh()
    }

    /// "Sync all": every listed app ends up on the Mac's output. Apps already playing there are just
    /// un-routed; apps that play to their own device (like a DAW on the speakers) follow the Mac
    /// output through OpenAux. Routes already going to the right device aren't rebuilt, so nothing that
    /// is playing gets interrupted.
    func syncAllToMacOutput() {
        for app in listedApps { targets[app.bundleID] = syncTarget(for: app) }
        // Saved routes of apps that aren't open right now are cleared too, so they don't come back later.
        let listed = Set(listedApps.map(\.bundleID))
        for id in targets.keys where !listed.contains(id) {
            targets[id] = AudioApp.alwaysListed.contains { id.hasPrefix($0) } ? .systemOutput : RouteTarget.none
        }
        UserDefaults.standard.set(targets.compactMapValues { $0.storageValue }, forKey: "appRoutes")
        refresh()
    }

    /// True when every listed app already plays to the Mac output.
    var isSyncedToMacOutput: Bool {
        listedApps.allSatisfy { targets[$0.bundleID, default: .none] == syncTarget(for: $0) }
    }

    private func syncTarget(for app: AudioApp) -> RouteTarget {
        let macOutput = AudioDevice.defaultOutputID()
        let playsToMacOutput = app.outputDeviceIDs.allSatisfy { $0 == macOutput }
        let ownDevice = AudioApp.alwaysListed.contains { app.bundleID.hasPrefix($0) }
        return playsToMacOutput && !ownDevice ? .none : .systemOutput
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
        if needsRoute(app.bundleID) != wasNeeded { refresh() }
    }

    func isMuted(_ app: AudioApp) -> Bool { muted.contains(app.bundleID) }

    /// Mutes by silencing the app's tap, so like volume it routes an unrouted app through OpenAux.
    func toggleMute(for app: AudioApp) {
        let wasNeeded = needsRoute(app.bundleID)
        if muted.contains(app.bundleID) { muted.remove(app.bundleID) } else { muted.insert(app.bundleID) }
        gainPointer(app.bundleID).pointee = effectiveGain(app.bundleID)
        UserDefaults.standard.set(Array(muted), forKey: "appMuted")
        if needsRoute(app.bundleID) != wasNeeded { refresh() }
    }

    private func effectiveGain(_ bundleID: String) -> Float32 {
        muted.contains(bundleID) ? 0 : volumes[bundleID, default: 1]
    }

    private func needsRoute(_ bundleID: String) -> Bool {
        targets[bundleID, default: .none] != .none || abs(volumes[bundleID, default: 1] - 1) > 0.001 || muted.contains(bundleID)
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
        for key in routes.keys { stopRoute(key) }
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
    }

    private func refresh() {
        guard !Demo.isOn else { return }
        guard !isPaused else { return }
        refreshAppList()
        let devices = AudioDevice.allOutputDevices()
        let systemUID = AudioDevice.defaultOutputID().flatMap { id in devices.first { $0.id == id }?.uid }

        for app in apps {
            let target = targets[app.bundleID, default: .none]
            let wantedUID: String?
            switch target {
            case .none: wantedUID = needsRoute(app.bundleID) ? systemUID : nil
            case .systemOutput: wantedUID = systemUID
            case .device(let uid): wantedUID = devices.contains { $0.uid == uid } ? uid : systemUID
            }

            guard let wantedUID, let device = devices.first(where: { $0.uid == wantedUID }) else {
                stopRoute(app.bundleID)
                if errors[app.bundleID] != nil { errors[app.bundleID] = nil }
                continue
            }
            // Already running to the right place with the same processes: nothing to do. A device that
            // dropped out and came back has a new ID, and its old route is dead, so that one is rebuilt.
            if routes[app.bundleID]?.outputUID == wantedUID, routeDevices[app.bundleID] == device.id,
               routeProcesses[app.bundleID] == app.processObjectIDs { continue }

            stopRoute(app.bundleID)
            let route: Route = AppRoute(processObjectIDs: app.processObjectIDs, outputUID: wantedUID,
                                        gain: gainPointer(app.bundleID))
            do {
                try route.start()
                routes[app.bundleID] = route
                routeProcesses[app.bundleID] = app.processObjectIDs
                routeDevices[app.bundleID] = device.id
                errors[app.bundleID] = nil
            } catch {
                errors[app.bundleID] = error.localizedDescription
            }
        }

        // Apps that quit: drop their routes.
        let running = Set(apps.map(\.bundleID))
        for key in routes.keys where !running.contains(key) { stopRoute(key) }
        for key in errors.keys where !running.contains(key) { errors[key] = nil }
    }

    func isRouted(_ app: AudioApp) -> Bool { routes[app.bundleID] != nil }

    private func stopRoute(_ bundleID: String) {
        routes[bundleID]?.stop()
        routes[bundleID] = nil
        routeProcesses[bundleID] = nil
        routeDevices[bundleID] = nil
    }
}
