import AppKit
import CoreAudio
import Darwin
import Foundation

/// An app that Core Audio knows about (it has opened an audio connection).
/// One app can own several Core Audio process objects (helpers), so they are grouped by bundle ID.
struct AudioApp: Identifiable, Hashable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let processObjectIDs: [AudioObjectID]
    let isPlaying: Bool
    /// Output devices the app is currently playing to (its own setting, e.g. in a DAW's audio settings).
    let outputDeviceIDs: [AudioObjectID]

    var icon: NSImage? {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let icon = running.icon { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    /// DAWs (music and recording apps), by bundle ID prefix. They're always listed, even when silent,
    /// because routing them is the main use case, and they get a reminder if their own device can disconnect.
    static let alwaysListed: [String] = [
        "com.avid.ProTools", "com.apple.logic10", "com.apple.garageband10", "com.ableton.live",
        "com.steinberg.cubase", "com.steinberg.nuendo", "com.presonus.studioone", "com.cockos.reaper",
        "com.image-line.flstudio", "com.bitwig.BitwigStudio", "com.motu.DigitalPerformer",
    ]

    var isDAW: Bool { Self.isDAW(bundleID) }
    static func isDAW(_ bundleID: String) -> Bool { alwaysListed.contains { bundleID.hasPrefix($0) } }

    /// Whether an app like this is open, with or without sound.
    static func isOpen(_ isMatch: (String) -> Bool) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier.map(isMatch) ?? false }
    }

    /// Apps found even without an icon in the Dock, because the user excluded them.
    static var alsoFound: Set<String> = []

    /// All apps with Core Audio process objects, excluding OpenAux itself.
    static func all() -> [AudioApp] {
        let ids = CA.getArray(CA.system, CA.address(kAudioHardwarePropertyProcessObjectList), of: AudioObjectID.self)
        var groups: [String: (pids: [pid_t], objects: [AudioObjectID], playing: Bool, devices: [AudioObjectID])] = [:]
        let ownPID = ProcessInfo.processInfo.processIdentifier

        for id in ids {
            guard let pid: pid_t = CA.get(id, CA.address(kAudioProcessPropertyPID), default: pid_t(0)),
                  pid > 0, pid != ownPID else { continue }
            // Browsers and Electron apps (Chrome, Safari, Discord, Slack…) play sound from helper processes.
            // Credit the sound to the app the helper belongs to, so it shows as "Google Chrome", not a helper.
            guard let owner = owningApp(of: pid), owner.processIdentifier != ownPID,
                  let bundleID = owner.bundleIdentifier, !bundleID.isEmpty else { continue }
            let playing = isPlaying([id])
            let devices = CA.getArray(
                id, CA.address(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput),
                of: AudioObjectID.self)
            var entry = groups[bundleID] ?? ([], [], false, [])
            entry.devices.append(contentsOf: devices)
            entry.pids.append(owner.processIdentifier)
            entry.objects.append(id)
            entry.playing = entry.playing || playing
            groups[bundleID] = entry
        }

        return groups.compactMap { bundleID, entry in
            let app = entry.pids.lazy.compactMap { NSRunningApplication(processIdentifier: $0) }.first
            guard let app else { return nil }
            return AudioApp(
                bundleID: bundleID,
                name: app.localizedName ?? bundleID,
                processObjectIDs: entry.objects.sorted(), // stable order, so a reshuffled list doesn't restart the route
                isPlaying: entry.playing,
                outputDeviceIDs: Array(Set(entry.devices)).sorted())
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Whether any of these processes plays right now. Quick, unlike `all()`.
    static func isPlaying(_ processes: [AudioObjectID]) -> Bool {
        processes.contains { (CA.get($0, CA.address(kAudioProcessPropertyIsRunningOutput), default: UInt32(0)) ?? 0) != 0 }
    }

    /// The regular (Dock) app a process belongs to: the process itself, the app macOS holds responsible
    /// for it (covers XPC helpers such as Safari's WebKit processes), or the nearest parent process.
    /// Returns nil for background daemons, which stay out of the list.
    static func owningApp(of pid: pid_t) -> NSRunningApplication? {
        var candidates: [pid_t] = [pid]
        if let responsible = responsiblePID(pid), responsible != pid { candidates.append(responsible) }
        var current = pid
        for _ in 0..<8 {
            guard let parent = parentPID(current), parent > 1, parent != current else { break }
            candidates.append(parent)
            current = parent
        }
        for candidate in candidates {
            if let app = NSRunningApplication(processIdentifier: candidate),
               app.activationPolicy == .regular || alsoFound.contains(app.bundleIdentifier ?? "") {
                return app
            }
        }
        return nil
    }

    private static func parentPID(_ pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// libsystem's responsibility lookup (used by macOS for privacy prompts). Not in the public headers,
    /// so it is looked up at run time; if it ever disappears we fall back to parent processes.
    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFn: ResponsibleFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFn.self)
    }()

    private static func responsiblePID(_ pid: pid_t) -> pid_t? {
        guard let fn = responsibleFn else { return nil }
        let r = fn(pid)
        return r > 0 ? r : nil
    }
}
