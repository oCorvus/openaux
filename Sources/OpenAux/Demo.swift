import AppKit
import CoreAudio
import SwiftUI

#if AUXBAY_DEMO
/// Demo mode for README screenshots, compiled only into screenshot builds (`scripts/screenshots.sh`,
/// which passes -DAUXBAY_DEMO). Release builds get the stub below, so users never ship it.
/// Run: `OpenAux --demo [--light] [--window] [--collapsed | --expanded] [--short]`, or with
/// `--settings general|devices|effects|advanced|about` for the Settings window. `--short` is a screen the menu doesn't fit on,
/// `--update` previews an available update, `--updated` the line in the menu after one, `--notes` the notes in About, `--boost` boosted app sliders,
/// `-volume 0.2` and `--muted` the main volume.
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

    /// `--pinned` shows AirPods Pro kept in the list while disconnected, `--connecting` as they're being brought over.
    static let pairedAudio: [PinnedDevice] = [
        PinnedDevice(address: "000000000001", name: "AirPods Max", hasMic: true),
        PinnedDevice(address: "000000000002", name: "AirPods Pro", hasMic: true),
    ]
    static let connecting: String? = CommandLine.arguments.contains("--connecting") ? "000000000002" : nil
    static let pinned = CommandLine.arguments.contains("--pinned") || connecting != nil ? [pairedAudio[1]] : []

    static let batteries: [String: BatteryMonitor.Level] = ["AirPods Max": .init(main: 80)]

    /// `--long-names` gives two devices and a profile very long names, to see how menus shorten them.
    static let longNames = CommandLine.arguments.contains("--long-names")

    // One sample for every connection badge the app draws.
    static let outputs: [AudioDevice] = [
        AudioDevice(demoID: airpods, name: "AirPods Max", transport: kAudioDeviceTransportTypeBluetooth),
        AudioDevice(demoID: apollo, name: "Apollo Twin X", transport: kAudioDeviceTransportTypeThunderbolt),
        AudioDevice(demoID: displayPort, name: "ASUS ProArt", transport: kAudioDeviceTransportTypeDisplayPort),
        AudioDevice(demoID: jack, name: "External Headphones", transport: kAudioDeviceTransportTypeBuiltIn),
        AudioDevice(demoID: airplay, name: "HomePod", transport: kAudioDeviceTransportTypeAirPlay),
        AudioDevice(demoID: speakers, name: longNames ? "Logitech G PRO X 2 LIGHTSPEED Wireless Gaming Headset" : "MacBook Pro Speakers", transport: kAudioDeviceTransportTypeBuiltIn),
        AudioDevice(demoID: hdmi, name: longNames ? "Logitech G PRO X 2 LIGHTSPEED Wireless Studio Headset" : "Sony BRAVIA", transport: kAudioDeviceTransportTypeHDMI),
    ]
    static let inputs: [AudioDevice] = [
        AudioDevice(demoID: airpodsMic, name: "AirPods Max", transport: kAudioDeviceTransportTypeBluetooth),
        AudioDevice(demoID: apolloIn, name: "Apollo Twin X", transport: kAudioDeviceTransportTypeThunderbolt),
        AudioDevice(demoID: mic, name: "MacBook Pro Microphone", transport: kAudioDeviceTransportTypeBuiltIn),
        AudioDevice(demoID: usbMic, name: "Shure MV7+", transport: kAudioDeviceTransportTypeUSB),
    ]
    static let defaultOutput = airpods
    /// Room for the menu: a small laptop screen with `--short`, otherwise no limit.
    static let room: MenuRoom = {
        let room = MenuRoom()
        if CommandLine.arguments.contains("--short") { room.height = 640 }
        return room
    }()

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
    static let volume = UserDefaults.standard.object(forKey: "volume") == nil ? 0.65 : UserDefaults.standard.float(forKey: "volume")
    static let isMuted = CommandLine.arguments.contains("--muted")
    /// `--boost` turns on Allow volume boost, with apps below, at and above 100%.
    static let boost = CommandLine.arguments.contains("--boost") || CommandLine.arguments.contains("--limiting")
    static let volumes: [String: Float] = boost
        ? ["com.avid.ProTools": 1, "com.apple.Music": 1.6, "com.apple.Safari": 1.3, "com.google.Chrome": 0.6, "com.hnc.Discord": 1.1]
        : ["com.avid.ProTools": 1, "com.apple.Music": 0.7, "com.apple.Safari": 0.85, "com.google.Chrome": 0.6, "com.hnc.Discord": 1]
    static let muted: Set<String> = ["com.apple.Safari"]
    /// The volume of the speakers, which some apps play to by themselves: `-sideVolume 0`, `--side-muted`.
    static let sideVolume = UserDefaults.standard.object(forKey: "sideVolume") == nil ? 0.4 : UserDefaults.standard.float(forKey: "sideVolume")
    static let isSideMuted = CommandLine.arguments.contains("--side-muted")
    /// `--effects` adds the Mono and EQ buttons, with EQ on.
    static let effects = CommandLine.arguments.contains("--effects")
    /// `--crossfeed` adds the Crossfeed button, turned on; `--own-crossfeed` opens the window to make one, in Settings.
    /// `--effects-open` opens crossfeed and EQ under the output in use.
    static let crossfeed = CommandLine.arguments.contains("--crossfeed")
    static let ownCrossfeeds = crossfeed ? [CrossfeedPreset(id: "own", name: L("My crossfeed"), crossfeed: Crossfeed(cutoff: 800, level: 7))] : []
    /// `--bypass-button` adds the Bypass DAW button, `--bypass` turns it on, `--excluded` fills the list of excluded apps.
    static let isBypassing = CommandLine.arguments.contains("--bypass")
    /// `--bypass-asks` shows the question asked before the DAW moves to the speakers.
    static let asksToBypass = CommandLine.arguments.contains("--bypass-asks")
    static let showsBypass = isBypassing || asksToBypass || CommandLine.arguments.contains("--bypass-button")
    static let skipping = SkipRules(apps: CommandLine.arguments.contains("--excluded") ? ["com.hnc.Discord": .always, "com.google.Chrome": .withBypass] : [:],
                                    isBypassing: isBypassing)
    /// `--limiting` shows a boosted app being limited, `--over` crossfeed or EQ going over without headroom.
    static let limited: [String: Double] = CommandLine.arguments.contains("--limiting") ? ["com.apple.Music": 3.2] : [:]
    static let overs: [String: Double] = CommandLine.arguments.contains("--over") ? [outputs[0].uid: 0.8] : [:]
    /// `--over-small` shows only the suggestion, for an over of less than 0.1 dB.
    static let suggestions: [String: Double] = CommandLine.arguments.contains("--over-small") ? [outputs[0].uid: 0] : overs
    /// `--meter` shows the level meter, `--meter-high` close to 0 dB, `--meter-over` going over.
    static let showsMeter = CommandLine.arguments.contains { $0.hasPrefix("--meter") }
    static let meter: LevelMeter.Reading = {
        if CommandLine.arguments.contains("--meter-high") { return .init(left: -1.2, right: -3, leftPeak: -0.6, rightPeak: -1.4) }
        if CommandLine.arguments.contains("--meter-over") { return .init(left: -4, right: -5, leftPeak: 0.8, rightPeak: -0.4) }
        return .init(left: -22, right: -21, leftPeak: -15.2, rightPeak: -16.8)
    }()
    /// `--blocked` shows what it looks like when macOS doesn't allow capturing.
    static let isBlocked = CommandLine.arguments.contains("--blocked")
    static let effectSettings: [String: DeviceEffects.Setting] = [
        outputs[0].uid: sample([longNames ? "AirPods Max Harman over-ear 2018 without bass shelf" : "Flat for mixing", "Warm", "Late night"], isOn: true, name: outputs[0].name),
        outputs[3].uid: sample(["Studio headphones"], isOn: false, name: outputs[3].name),
    ]

    private static func sample(_ names: [String], isOn: Bool, name: String) -> DeviceEffects.Setting {
        var setting = DeviceEffects.Setting(name: name)
        for name in names { _ = setting.add(EQProfile(name: name, preamp: -6, bands: [])) }
        setting.isEQOn = isOn
        setting.isCrossfeedOn = crossfeed && isOn
        return setting
    }

    /// `--shot` is for pictures: a plain backdrop hides everything real on every display, with the demo right in front of it.
    /// It doesn't take the keyboard, but draws as if in front. `--white` makes the backdrop white, and `--backdrop` shows nothing else, to stay up
    /// between pictures (see scripts/shots.sh). `-parent <process ID>` quits when that process is gone.
    static let isShot = CommandLine.arguments.contains("--shot")
    /// In front of the backdrop, and behind menus.
    static let level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 2)

    /// Makes every window of the demo draw its switches and sliders in colour, although another app is in front.
    /// Uses AppKit's internals, which is fine here: this file's demo code is never in a release.
    private static func drawAsActive() {
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        for name in ["isKeyWindow", "isMainWindow", "hasKeyAppearance", "hasMainAppearance", "_hasKeyAppearance", "_hasMainAppearance",
                     "_hasActiveAppearance", "_hasActiveAppearanceIgnoringKeyFocus", "_hasActiveControls"] {
            let selector = NSSelectorFromString(name)
            for type in [NSWindow.self, NSPanel.self] as [AnyClass] {
                if let method = class_getInstanceMethod(type, selector) {
                    class_replaceMethod(type, selector, imp_implementationWithBlock(yes), method_getTypeEncoding(method))
                }
            }
        }
        if let method = class_getInstanceMethod(NSApplication.self, NSSelectorFromString("isActive")) {
            method_setImplementation(method, imp_implementationWithBlock(yes))
        }
    }

    /// Borderless windows can't become key by default, which greys out switches.
    private final class DemoWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    /// `-click x,y` clicks there (from the top left of the sample desktop), to show an open menu. The sample
    /// desktop then fills the screen, so that the menu is over it.
    /// With `--settings`, from the top left of the Settings window.
    private static let clickPoint: NSPoint? = {
        let at = UserDefaults.standard.string(forKey: "click")?.split(separator: ",").compactMap { Double($0) } ?? []
        return at.count == 2 ? NSPoint(x: at[0], y: at[1]) : nil
    }()

    /// The demo window: the panel under a sample menu bar, on the wallpaper given with `-wallpaper <file>`
    /// (a plain backdrop without one),
    /// or the regular window with `--window`.
    @MainActor
    static func showWindow() -> NSWindow? {
        let light = CommandLine.arguments.contains("--light")
        if isShot {
            drawAsActive()
            cover(light: light) // before any other window
            quitWithParent()
            if CommandLine.arguments.contains("--backdrop") { return nil }
        }
        let plain = CommandLine.arguments.contains("--window")
        // Section states for the shot: the usual layout, everything collapsed with --collapsed, or only Apps open with --apps-only.
        let collapsed = CommandLine.arguments.contains("--collapsed")
        let appsOnly = CommandLine.arguments.contains("--apps-only")
        let open = ["output": !collapsed && !appsOnly, "input": !collapsed && !appsOnly, "apps": !collapsed]
        for (key, value) in open { UserDefaults.standard.set(value, forKey: "section.\(key)") }
        UserDefaults.standard.set(CommandLine.arguments.contains("--effects-open"), forKey: "section.effects")
        let settings = CommandLine.arguments.firstIndex(of: "--settings").map { CommandLine.arguments.dropFirst($0 + 1).first }
        if let settings {
            NSApp.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            SettingsWindow.shared.show(["general": .general, "devices": .devices, "effects": .effects, "advanced": .advanced, "about": .about][settings ?? ""] ?? .general,
                                       whatsNew: CommandLine.arguments.contains("--notes"))
            if CommandLine.arguments.contains("--own-crossfeed") { DeviceEffects.shared.editCrossfeed() }
            if let clickPoint, let w = SettingsWindow.shared.nsWindow { click(clickPoint, in: w) }
            return SettingsWindow.shared.nsWindow
        }
        // Screenshots need the sharpest screen: an external 1x monitor would give half the resolution.
        let screen = NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor }
        let w: NSWindow
        if plain {
            w = NSWindow(contentViewController: NSHostingController(rootView: MenuView(audio: AudioManager.shared, isPanel: false, room: room)))
            w.styleMask = [.titled, .closable]
        } else {
            let view = SampleDesktop(light: light, size: clickPoint == nil ? nil : screen?.visibleFrame.size, wallpaper: UserDefaults.standard.string(forKey: "wallpaper").flatMap(NSImage.init(contentsOfFile:)))
            w = DemoWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentViewController = NSHostingController(rootView: view)
            w.hasShadow = false
        }
        w.title = "\(AppInfo.name) Demo"
        w.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        w.isReleasedWhenClosed = false
        w.center()
        if let screen {
            w.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - w.frame.width / 2, y: screen.visibleFrame.midY - w.frame.height / 2))
        }
        if isShot {
            w.level = level
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.orderFrontRegardless()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
        }
        if let clickPoint { click(NSPoint(x: clickPoint.x + (w.frame.width - SampleDesktop.width) / 2, y: clickPoint.y), in: w) }
        return w
    }

    private static var backdrops: [NSWindow] = []

    /// Swallows clicks, so they can't land in a real window nobody sees. A double click ends the demo, in case someone needs the Mac back.
    private final class Backdrop: NSPanel {
        override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
        override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { exit(0) } }
    }

    /// Hides every display from edge to edge, with the menu bar and the Dock, so that nothing real is next to a demo window or menu or shows
    /// through its glass. scripts/covered.swift checks it and knows these levels. `--short-backdrop` leaves a gap, to test that.
    private static func cover(light: Bool) {
        let stays = CommandLine.arguments.contains("--backdrop"), white = stays || CommandLine.arguments.contains("--white")
        for screen in NSScreen.screens {
            var frame = screen.frame
            if CommandLine.arguments.contains("--short-backdrop") { frame.origin.y += 2; frame.size.height -= 2 }
            let b = Backdrop(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            b.title = "Backdrop"
            b.level = NSWindow.Level(rawValue: level.rawValue - (stays ? 2 : 1))
            b.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            b.isOpaque = true
            b.backgroundColor = white ? .white : NSColor(white: light ? 0.93 : 0.11, alpha: 1)
            b.hasShadow = false
            b.hidesOnDeactivate = false
            b.isReleasedWhenClosed = false
            b.animationBehavior = .none
            b.setFrame(frame, display: true)
            b.orderFrontRegardless()
            backdrops.append(b)
        }
    }

    /// Never leaves the screen covered when the script that started it was stopped.
    private static func quitWithParent() {
        let parent = pid_t(UserDefaults.standard.integer(forKey: "parent"))
        guard parent > 0 else { return }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in if kill(parent, 0) != 0 { exit(0) } }
    }

    /// Clicks a second from now, at a point from the window's top left.
    private static func click(_ point: NSPoint, in w: NSWindow) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let at = NSPoint(x: point.x, y: w.frame.height - point.y)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
            }
        }
    }
}
/// A piece of desktop for the screenshots: wallpaper, a menu bar with the usual system icons, and the panel
/// open below its icon, spaced as in the real app. Nothing in it is read from the Mac.
private struct SampleDesktop: View {
    let light: Bool
    /// Larger than the panel needs when a menu will open over it.
    let size: CGSize?
    let wallpaper: NSImage?
    static let width: CGFloat = 440
    private let barHeight: CGFloat = 30

    var body: some View {
        MenuView(audio: AudioManager.shared, isPanel: true, room: Demo.room)
            .environment(\.controlActiveState, .key)
            .padding(.top, barHeight + StatusItemController.menuBarGap - PanelBackground.margins.top)
            .padding(.bottom, 28 - PanelBackground.margins.bottom)
            .frame(width: Self.width)
            .overlay(alignment: .top) { menuBar }
            .frame(width: size?.width, height: size?.height, alignment: .top)
            .background(alignment: .topTrailing) {
                if let wallpaper {
                    // As large as on a real display, whatever the height of the panel. Moved up so the menu bar
                    // is over the sky and the crest of Tahoe's wave runs behind the panel.
                    Image(nsImage: wallpaper).resizable().scaledToFill().frame(width: 1760, height: 1760)
                        .offset(y: -200)
                }
            }
            .background(light ? Color(white: 0.93) : Color(white: 0.11))
            .clipped()
    }

    /// White over the wallpaper in both modes, as macOS picks it by what's behind the menu bar.
    private var barColor: Color { wallpaper == nil ? .primary : .white }

    /// The app's icon sits in the middle, right above the panel, highlighted as when the menu is open.
    private var menuBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 18) {
                Spacer(minLength: 0)
                Image(systemName: "battery.100percent").font(.system(size: 17))
                Image(systemName: "wifi")
                Image(systemName: "magnifyingglass")
            }
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity)
            Image(nsImage: MenuBarIcon.image(down: Demo.isMuted || Demo.volume == 0 ? 1 : 0, warning: LevelWarnings.shared.kind))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(barColor.opacity(0.22)))
            HStack(spacing: 18) {
                Image(systemName: "switch.2")
                Text(clock).font(.system(size: 13, weight: .medium)).fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .frame(maxWidth: .infinity)
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(barColor)
        .frame(height: barHeight)
        .padding(.horizontal, 12)
    }

    /// A fixed sample time, written the way the shot's language does.
    private var clock: String {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 6, hour: 9, minute: 41)) ?? Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Locale.preferredLanguages.first ?? "en")
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        let day = formatter.string(from: date).replacingOccurrences(of: ",", with: "") // like the real clock
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return day + "  " + formatter.string(from: date).replacingOccurrences(of: "\u{202F}", with: " ")
    }
}

#else

/// Release builds: demo mode compiled out.
enum Demo {
    static let isOn = false, isShot = false, level = NSWindow.Level.normal
    struct DeviceInfo { var rate: Double; var rates: [Double]; var headphoneJack = false }
    static let info: [AudioObjectID: DeviceInfo] = [:]
    static let pinned: [PinnedDevice] = []
    static let connecting: String? = nil
    static let outputs: [AudioDevice] = [], inputs: [AudioDevice] = [], apps: [AudioApp] = []
    static let defaultOutput: AudioObjectID = 0, defaultInput: AudioObjectID = 0
    static let sideVolume: Float = 0, isSideMuted = false
    static let effects = false, crossfeed = false, isBlocked = false, effectSettings: [String: DeviceEffects.Setting] = [:]
    static let ownCrossfeeds: [CrossfeedPreset] = []
    static let boost = false, isMuted = false, volume: Float = 0
    static let targets: [String: RouteTarget] = [:], volumes: [String: Float] = [:], muted: Set<String> = []
    static let limited: [String: Double] = [:], overs: [String: Double] = [:], suggestions: [String: Double] = [:]
    static let showsMeter = false, meter = LevelMeter.Reading()
    static let skipping = SkipRules(), showsBypass = false, asksToBypass = false
    static func device(_ id: AudioObjectID) -> AudioDevice? { nil }
    @MainActor
    static func showWindow() -> NSWindow? { nil }
}
#endif
