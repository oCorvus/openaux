import AppKit
import CoreAudio
import SwiftUI

#if AUXBAY_DEMO
/// Demo mode for README screenshots, compiled only into screenshot builds (`scripts/screenshots.sh`,
/// which passes -DAUXBAY_DEMO). Release builds get the stub below, so users never ship it.
/// Run: `OpenAux --demo [--light] [--window] [--collapsed | --expanded]`.
/// Shows the real menu UI filled with sample devices and apps covering every icon and badge.
/// It touches no audio at all: no Core Audio reads for devices, no routes, no listeners, no saved settings.
/// Runs alongside a normal OpenAux (the single-instance check is skipped) and quits when its window closes.
enum Demo {
    static let isOn = CommandLine.arguments.contains("--demo")

    struct DeviceInfo {
        var rate: Double
        var rates: [Double]
        var headphoneJack = false
    }

    private static let studio: [Double] = [44_100, 48_000, 88_200, 96_000]

    // Fake object IDs, far above anything Core Audio hands out.
    static let speakers: AudioObjectID = 90_001, airpods: AudioObjectID = 90_002, apollo: AudioObjectID = 90_003
    static let jack: AudioObjectID = 90_004, hdmi: AudioObjectID = 90_005, displayPort: AudioObjectID = 90_006
    static let airplay: AudioObjectID = 90_007, mic: AudioObjectID = 90_101, airpodsMic: AudioObjectID = 90_102
    static let apolloIn: AudioObjectID = 90_103, usbMic: AudioObjectID = 90_104

    static let batteries: [String: BatteryMonitor.Level] = ["AirPods Max": .init(main: 80)]

    // One sample for every connection badge the app draws.
    static let outputs: [AudioDevice] = [
        AudioDevice(demoID: airpods, name: "AirPods Max", transport: kAudioDeviceTransportTypeBluetooth),
        AudioDevice(demoID: apollo, name: "Apollo Twin X", transport: kAudioDeviceTransportTypeThunderbolt),
        AudioDevice(demoID: displayPort, name: "ASUS ProArt", transport: kAudioDeviceTransportTypeDisplayPort),
        AudioDevice(demoID: jack, name: "External Headphones", transport: kAudioDeviceTransportTypeBuiltIn),
        AudioDevice(demoID: airplay, name: "HomePod", transport: kAudioDeviceTransportTypeAirPlay),
        AudioDevice(demoID: speakers, name: "MacBook Pro Speakers", transport: kAudioDeviceTransportTypeBuiltIn),
        AudioDevice(demoID: hdmi, name: "Sony BRAVIA", transport: kAudioDeviceTransportTypeHDMI),
    ]
    static let inputs: [AudioDevice] = [
        AudioDevice(demoID: airpodsMic, name: "AirPods Max", transport: kAudioDeviceTransportTypeBluetooth),
        AudioDevice(demoID: apolloIn, name: "Apollo Twin X", transport: kAudioDeviceTransportTypeThunderbolt),
        AudioDevice(demoID: mic, name: "MacBook Pro Microphone", transport: kAudioDeviceTransportTypeBuiltIn),
        AudioDevice(demoID: usbMic, name: "Shure MV7+", transport: kAudioDeviceTransportTypeUSB),
    ]
    static let defaultOutput = airpods
    /// Every section open, with a Bluetooth mic in use, to check that all text fits in each language.
    static let expanded = CommandLine.arguments.contains("--expanded")
    static let defaultInput = expanded ? airpodsMic : mic

    static let info: [AudioObjectID: DeviceInfo] = [
        speakers: DeviceInfo(rate: 48_000, rates: [44_100, 48_000, 88_200, 96_000]),
        airpods: DeviceInfo(rate: 48_000, rates: [48_000]),
        apollo: DeviceInfo(rate: 96_000, rates: studio + [176_400, 192_000]),
        jack: DeviceInfo(rate: 44_100, rates: studio, headphoneJack: true),
        hdmi: DeviceInfo(rate: 48_000, rates: [44_100, 48_000]),
        displayPort: DeviceInfo(rate: 48_000, rates: [48_000]),
        airplay: DeviceInfo(rate: 44_100, rates: [44_100]),
        mic: DeviceInfo(rate: 48_000, rates: studio),
        airpodsMic: DeviceInfo(rate: 24_000, rates: [24_000]),
        apolloIn: DeviceInfo(rate: 96_000, rates: studio + [176_400, 192_000]),
        usbMic: DeviceInfo(rate: 48_000, rates: [44_100, 48_000]),
    ]

    static func device(_ id: AudioObjectID) -> AudioDevice? {
        outputs.first { $0.id == id } ?? inputs.first { $0.id == id }
    }

    /// Pro Tools sent to AirPods Max, Music on its own output, Safari muted.
    static let apps: [AudioApp] = [
        AudioApp(bundleID: "com.avid.ProTools", name: "Pro Tools", processObjectIDs: [], isPlaying: true, outputDeviceIDs: [speakers]),
        AudioApp(bundleID: "com.apple.Music", name: "Music", processObjectIDs: [], isPlaying: true, outputDeviceIDs: [speakers]),
        AudioApp(bundleID: "com.apple.Safari", name: "Safari", processObjectIDs: [], isPlaying: true, outputDeviceIDs: [speakers]),
        AudioApp(bundleID: "com.google.Chrome", name: "Google Chrome", processObjectIDs: [], isPlaying: true, outputDeviceIDs: [speakers]),
        AudioApp(bundleID: "com.hnc.Discord", name: "Discord", processObjectIDs: [], isPlaying: true, outputDeviceIDs: [speakers]),
    ]
    static let targets: [String: RouteTarget] = ["com.avid.ProTools": .device(outputs[0].uid)]
    static let volumes: [String: Float] = ["com.avid.ProTools": 1, "com.apple.Music": 0.7, "com.apple.Safari": 0.85, "com.google.Chrome": 0.6, "com.hnc.Discord": 1]
    static let muted: Set<String> = ["com.apple.Safari"]

    /// Borderless windows can't become key by default, which greys out switches.
    private final class DemoWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    /// The demo window: the panel on a plain backdrop (so the glass looks the same every time),
    /// or the regular window with `--window`.
    static func showWindow() -> NSWindow? {
        let light = CommandLine.arguments.contains("--light")
        let plain = CommandLine.arguments.contains("--window")
        // Section states for the shot: the usual layout, or everything collapsed with --collapsed.
        let collapsed = CommandLine.arguments.contains("--collapsed")
        let open = ["output": !collapsed, "input": !collapsed, "apps": !collapsed, "settings": expanded, "more": expanded]
        for (key, value) in open { UserDefaults.standard.set(value, forKey: "section.\(key)") }
        let w: NSWindow
        if plain {
            w = NSWindow(contentViewController: NSHostingController(rootView: MenuView(audio: AudioManager.shared, isPanel: false)))
            w.styleMask = [.titled, .closable]
        } else {
            let backdrop = light ? Color(white: 0.93) : Color(white: 0.11)
            let view = MenuView(audio: AudioManager.shared, isPanel: true)
                .padding(24)
                .background(backdrop)
            w = DemoWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentViewController = NSHostingController(rootView: view)
            w.hasShadow = false
        }
        w.title = "\(AppInfo.name) Demo"
        w.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        w.isReleasedWhenClosed = false
        w.center()
        // Screenshots need the sharpest screen: an external 1x monitor would give half the resolution.
        if let screen = NSScreen.screens.max(by: { $0.backingScaleFactor < $1.backingScaleFactor }) {
            w.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - w.frame.width / 2, y: screen.visibleFrame.midY - w.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        return w
    }
}
#else

/// Release builds: demo mode compiled out.
enum Demo {
    static let isOn = false
    struct DeviceInfo { var rate: Double; var rates: [Double]; var headphoneJack = false }
    static let info: [AudioObjectID: DeviceInfo] = [:]
    static let outputs: [AudioDevice] = [], inputs: [AudioDevice] = [], apps: [AudioApp] = []
    static let defaultOutput: AudioObjectID = 0, defaultInput: AudioObjectID = 0
    static let targets: [String: RouteTarget] = [:], volumes: [String: Float] = [:], muted: Set<String> = []
    static func device(_ id: AudioObjectID) -> AudioDevice? { nil }
    static func showWindow() -> NSWindow? { nil }
}
#endif
