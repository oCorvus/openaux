import AppKit
import CoreAudio
import ServiceManagement
import SwiftUI

struct MenuView: View {
    @ObservedObject var audio: AudioManager
    @ObservedObject private var routing = RoutingManager.shared
    /// True in the menu bar panel (draws its own rounded glass), false in the regular window.
    var isPanel = true
    @ObservedObject private var updates = UpdateChecker.shared
    // Collapsed or expanded sections, remembered across launches.
    @AppStorage("section.output") private var outputOpen = true
    @AppStorage("section.input") private var inputOpen = true
    @AppStorage("section.apps") private var appsOpen = true
    @AppStorage("section.settings") private var settingsOpen = false
    @AppStorage("section.more") private var moreOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            volumeRow
            Divider()
            SectionHeader(L("Output"), isExpanded: $outputOpen, summary: audio.defaultDevice?.name)
            if outputOpen {
            VStack(spacing: 2) {
                ForEach(audio.visibleDevices) { device in
                    DeviceRow(device: device, isSelected: device.id == audio.defaultID, isHidden: false,
                              setRate: { audio.setSampleRate(device, $0) },
                              select: { audio.select(device) },
                              toggleHidden: { audio.setHidden(device, true) })
                }
                if !audio.hiddenDevices.isEmpty {
                    Button {
                        audio.showHiddenDevices.toggle()
                    } label: {
                        Label(audio.showHiddenDevices ? L("Hide %@ hidden", audio.hiddenDevices.count)
                                                       : L("Show %@ hidden", audio.hiddenDevices.count),
                              systemImage: audio.showHiddenDevices ? "chevron.up" : "chevron.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                            .padding(.top, 2)
                    }
                    .buttonStyle(.plain)
                    if audio.showHiddenDevices {
                        ForEach(audio.hiddenDevices) { device in
                            DeviceRow(device: device, isSelected: false, isHidden: true,
                                      select: { audio.select(device) },
                                      toggleHidden: { audio.setHidden(device, false) })
                        }
                    }
                }
            }
            }
            if let status = audio.status {
                HStack(alignment: .center, spacing: 8) {
                    Text(status).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    if audio.offerReset {
                        Spacer(minLength: 0)
                        Button(L("Reset Audio")) { audio.resetAudio() }
                            .controlSize(.small)
                            .disabled(audio.isResetting)
                            .help(L("Restarts macOS's audio service. Use this when nothing plays even though the right device is selected."))
                    }
                }
            }
            Divider()
            SectionHeader(L("Input"), isExpanded: $inputOpen,
                          summary: audio.inputDevices.first { $0.id == audio.defaultInputID }?.name)
            if inputOpen {
            VStack(spacing: 2) {
                ForEach(audio.visibleInputDevices) { device in
                    DeviceRow(device: device, isSelected: device.id == audio.defaultInputID, isHidden: false,
                              symbolOverride: device.isBluetooth ? nil : (device.transportType == kAudioDeviceTransportTypeBuiltIn ? "laptopcomputer" : "mic"),
                              setRate: { audio.setSampleRate(device, $0) },
                              keepMicOn: audio.keepMicOnUIDs.contains(device.uid),
                              toggleKeepMic: { audio.setKeepMicOn(device, !audio.keepMicOnUIDs.contains(device.uid)) },
                              select: { audio.selectInput(device) },
                              toggleHidden: { audio.setHidden(device, true) })
                }
            }
            if let input = audio.inputDevices.first(where: { $0.id == audio.defaultInputID }), input.isBluetooth {
                SwitchRow(L("Keep %@ mic on", input.name), isOn: Binding(
                    get: { audio.keepMicOnUIDs.contains(input.uid) },
                    set: { audio.setKeepMicOn(input, $0) }))
                Text(audio.keepMicOnUIDs.contains(input.uid)
                     ? L("Dictation starts instantly, but headphone sound stays at lower call quality while this is on. Not for mixing.")
                     : L("Bluetooth mics take a few seconds to wake up. Turn this on for instant dictation, at the cost of headphone sound quality."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            }
            AppsSection(routing: routing, outputs: audio.devices.filter { !$0.isVirtual && !audio.isHidden($0) },
                        allOutputs: audio.devices,
                        isExpanded: $appsOpen)
            Divider()
            SectionHeader(L("Settings"), isExpanded: $settingsOpen)
            if settingsOpen {
            SwitchRow(L("Hide virtual devices"), isOn: $audio.hideVirtualDevices)
                .help(L("Hide software outputs like BlackHole and Teams Audio."))
            SwitchRow(L("Allow volume boost"), isOn: $routing.allowBoost)
                .help(L("Let app sliders go up to 200%. Off keeps them at 100% or below, so nothing gets boosted by accident."))
            SwitchRow(L("Keep my chosen devices"), isOn: $audio.keepChosenOutput)
                .help(L("Use your highest-ranked output that's connected, and keep the input you picked, whenever devices connect or macOS changes them."))
            if audio.keepChosenOutput, audio.priorityUIDs.count > 1 {
                PriorityList(audio: audio)
            }
            SwitchRow(L("Open at login"), isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { on in
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    // Turned off earlier in System Settings: only the user can allow it again, so show where.
                    if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                    audio.objectWillChange.send()
                }))
                .help(L("Start %1$@ automatically when you log in. Works best with %1$@ in your Applications folder.", AppInfo.name))
            }
            Divider()
            SectionHeader(L("More"), isExpanded: $moreOpen)
            if moreOpen {
            VStack(spacing: 0) {
                MenuRow(audio.isResetting ? L("Restarting Audio…") : L("Reset Audio…")) { audio.resetAudio() }
                    .disabled(audio.isResetting)
                    .help(L("Restarts macOS's audio service. Use this when nothing plays even though the right device is selected."))
                MenuRow(L("Sound Settings…")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                MenuRow(updates.state == .checking ? L("Checking for Updates…") : L("Check for Updates…")) {
                    Task { await updates.check() }
                }
                .disabled(updates.state == .checking)
                if let note = updateNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6).padding(.bottom, 2)
                }
                MenuRow(L("User Manual")) {
                    if let url = Bundle.main.url(forResource: "\(AppInfo.name) User Manual", withExtension: "pdf") {
                        NSWorkspace.shared.open(url)
                    } else {
                        NSWorkspace.shared.open(AppInfo.repositoryURL.appendingPathComponent("blob/main/docs/manual/UserManual.pdf"))
                    }
                }
                .help(L("Opens the guide to every feature"))
                MenuRow(L("%@ on GitHub", AppInfo.name)) { NSWorkspace.shared.open(AppInfo.repositoryURL) }
                    .help(AppInfo.repositoryURL.absoluteString)
            }
            }
            if let update = updates.availableUpdate {
                MenuRow(L("Update Available: %1$@ %2$@…", AppInfo.name, update.version)) { NSWorkspace.shared.open(update.url) }
                    .foregroundStyle(Color.accentColor)
                    .help(L("Opens the download page on GitHub"))
            }
            Divider()
            MenuRow(L("Quit %@", AppInfo.name)) { NSApplication.shared.terminate(nil) }
        }
        .padding(14)
        .frame(width: 320) // fits "AirPods Max 2"-length names next to the battery and the rate pill
        .modifier(PanelBackground(enabled: isPanel))
        .background(WindowFitter(trigger: fitTrigger, isPanel: isPanel))
    }

    private var updateNote: String? {
        switch updates.state {
        case .upToDate: return L("You're up to date (version %@).", AppInfo.version)
        case .failed(let message): return message
        default: return nil
        }
    }

    /// Changes whenever the content height can change, so the window re-fits.
    private var fitTrigger: String {
        "\(outputOpen)\(inputOpen)\(appsOpen)\(settingsOpen)\(moreOpen)-\(updates.state)-\(audio.showHiddenDevices)-\(audio.visibleDevices.count)-\(audio.hiddenDevices.count)-\(audio.status ?? "")\(audio.offerReset)-\(routing.listedApps.count)-\(routing.listedApps.filter(\.isDAW).map(\.outputDeviceIDs))-\(routing.errors.count)-\(routing.targets.count)-\(routing.muted.count)-\(audio.visibleInputDevices.count)-\(audio.keepMicOnUIDs.count)-\(audio.priorityUIDs.count)-\(audio.keepChosenOutput)-\(routing.allowBoost)-\(audio.defaultInputID ?? 0)"
    }

    private var volumeRow: some View {
        HStack(spacing: 8) {
            Button {
                audio.toggleMute()
            } label: {
                Image(systemName: audio.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .frame(width: 18)
            }
            .buttonStyle(.plain)
            Slider(
                value: Binding(get: { Double(audio.volume) }, set: { audio.setVolume(Float($0)) }),
                in: 0...1
            )
            .disabled(!audio.canSetVolume)
        }
    }
}

private struct DeviceRow: View {
    let device: AudioDevice
    @ObservedObject private var battery = BatteryMonitor.shared
    let isSelected: Bool
    let isHidden: Bool
    var symbolOverride: String? = nil
    var setRate: ((Double) -> Void)? = nil
    var keepMicOn: Bool? = nil
    var toggleKeepMic: (() -> Void)? = nil
    let select: () -> Void
    let toggleHidden: () -> Void
    @State private var hovering = false

    /// "48 kHz" in a small pill. Clicking it opens the rate menu when the rate can change.
    /// No bit depth on purpose: macOS mixes in 32-bit float and Bluetooth is compressed.
    private var rateLabel: some View {
        let rate = device.sampleRate
        let rates = device.availableSampleRates
        let pill = Text(AudioDevice.formatKHz(rate))
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .fixedSize()
        return Group {
            if rate <= 0 {
                EmptyView()
            } else if let setRate, rates.count > 1, device.canSetSampleRate {
                Menu {
                    ForEach(rates, id: \.self) { r in
                        Button {
                            setRate(r)
                        } label: {
                            if r == rate { Label(AudioDevice.formatKHz(r), systemImage: "checkmark") }
                            else { Text(AudioDevice.formatKHz(r)) }
                        }
                    }
                } label: {
                    pill
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("Sample rate. Click to change."))
            } else {
                pill.help(L("Sample rate"))
            }
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: select) {
                HStack(spacing: 8) {
                    // Like Control Center's Sound menu: the device in use gets a filled accent circle.
                    Image(systemName: symbolOverride ?? device.symbolName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(isSelected ? Color.accentColor : Color.primary.opacity(0.1)))
                    Text(device.name).lineLimit(1).truncationMode(.middle)
                        .fontWeight(isSelected ? .semibold : .regular)
                    ConnectionBadge(transportType: device.transportType, isHeadphoneJack: device.isHeadphoneJack)
                        .help(device.name) // full name on hover when it's cut off
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if keepMicOn == nil, let battery = battery.level(for: device), let percent = battery.shown { // outputs only
                BatteryLabel(percent: percent).help(battery.detail)
            }
            if keepMicOn == true {
                Image(systemName: "mic.fill").font(.caption).foregroundStyle(.orange)
                    .help(L("Mic kept on"))
            }
            rateLabel

            if !isSelected && (hovering || isHidden) {
                // The current output can't be hidden, so it never shows this button.
                Button(action: toggleHidden) {
                    Image(systemName: isHidden ? "eye" : "eye.slash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(isHidden ? L("Show this device in the list") : L("Hide this device from the list"))
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .opacity(isHidden ? 0.55 : 1)
        .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Color.primary.opacity(0.08) : .clear))
        .onHover { hovering = $0 }
        .contextMenu {
            if let toggleKeepMic, let keepMicOn {
                Button(keepMicOn ? L("Turn Off Keep Mic On") : L("Keep Mic On"), action: toggleKeepMic)
            }
            if !isSelected {
                Button(isHidden ? L("Show in List") : L("Hide from List"), action: toggleHidden)
            }
        }
    }
}

/// Per-app output routing, e.g. sending a DAW to AirPods without touching its own audio settings.
private struct AppsSection: View {
    @ObservedObject var routing: RoutingManager
    let outputs: [AudioDevice]
    /// Including hidden and virtual ones: an app can still be routed to a device hidden later.
    let allOutputs: [AudioDevice]
    @Binding var isExpanded: Bool

    /// DAWs stop or crash if their own device disappears, so it should sit on a device that
    /// never disconnects (built-in speakers) and let OpenAux move the sound around.
    private func stabilityHint(for app: AudioApp) -> String? {
        guard app.isDAW else { return nil }
        let devices = app.outputDeviceIDs.compactMap { AudioDevice(id: $0) }
        guard let unstable = devices.first(where: { $0.isBluetooth || $0.transportType == kAudioDeviceTransportTypeAirPlay
                                                     || $0.transportType == kAudioDeviceTransportTypeUSB })
        else { return nil }
        return L("%1$@ is playing to %2$@, which can disconnect. In %1$@'s audio settings, choose your Mac's built-in speakers (or any device that's always there), then pick your listening device here.", app.name, unstable.name)
    }

    /// The device an unrouted app plays to on its own (its own setting, else the Mac output).
    private func ownDevice(for app: AudioApp) -> AudioDevice? {
        app.outputDeviceIDs.lazy.compactMap { AudioDevice(id: $0) }.first
            ?? AudioDevice.defaultOutputID().flatMap { AudioDevice(id: $0) }
    }

    private func macOutput() -> AudioDevice? { AudioDevice.defaultOutputID().flatMap { AudioDevice(id: $0) } }

    private func destinationName(for app: AudioApp) -> String {
        switch routing.target(for: app) {
        case .none:
            return ownDevice(for: app).map { L("Plays to its own output (%@). Click to send it elsewhere.", $0.name) }
                ?? L("Plays to its own output. Click to send it elsewhere.")
        case .systemOutput: return macOutput().map { L("Sent to Mac output (%@)", $0.name) } ?? L("Sent to Mac output")
        case .device(let uid):
            return allOutputs.first { $0.uid == uid }.map { L("Sent to %@", $0.name) } ?? L("Sent to a disconnected device")
        }
    }

    /// Shows where the sound actually goes: grey circle when the app picks its own output,
    /// accent circle when OpenAux sends it somewhere (matching the device lists).
    private func destinationSymbol(for app: AudioApp) -> String {
        switch routing.target(for: app) {
        case .none: return ownDevice(for: app)?.symbolName ?? "speaker.wave.2"
        case .systemOutput: return macOutput()?.symbolName ?? "speaker.wave.2"
        case .device(let uid): return allOutputs.first { $0.uid == uid }?.symbolName ?? "exclamationmark.triangle"
        }
    }

    /// One click sends every app back to the Mac output (instead of re-picking each one).
    private var syncButton: some View {
        Button { routing.syncAllToMacOutput() } label: {
            Text(L("Sync All"))
                .font(.caption.weight(.medium))
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .help(macOutput().map { L("Send every app to %@", $0.name) } ?? L("Send every app to the Mac output"))
    }

    private func volumeHelp(for app: AudioApp) -> String {
        let percent = Int((routing.volume(for: app) * 100).rounded())
        if percent > 100 { return L("%1$@ volume: %2$@%% (boosted)", app.name, percent) }
        if !routing.allowBoost { return L("%1$@ volume: %2$@%%", app.name, percent) }
        return L("%1$@ volume: %2$@%%. Drag past the middle to boost up to 200%%.", app.name, percent)
    }

    /// Compact output picker: shows the destination's icon; full name on hover and in the menu.
    private func destinationMenu(for app: AudioApp) -> some View {
        let current = routing.target(for: app)
        return Menu {
            Button { routing.setTarget(.none, for: app) } label: {
                if current == .none { Label(L("App's own output"), systemImage: "checkmark") } else { Text(L("App's own output")) }
            }
            Button { routing.setTarget(.systemOutput, for: app) } label: {
                if current == .systemOutput { Label(L("Mac output"), systemImage: "checkmark") } else { Text(L("Mac output")) }
            }
            Divider()
            ForEach(outputs) { device in
                Button { routing.setTarget(.device(device.uid), for: app) } label: {
                    if current == .device(device.uid) { Label(device.name, systemImage: "checkmark") }
                    else { Text(device.name) }
                }
            }
        } label: {
            Image(systemName: destinationSymbol(for: app))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(current == .none ? Color.primary : Color.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(current == .none ? Color.primary.opacity(0.1) : Color.accentColor))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(destinationName(for: app))
    }

    var body: some View {
        Divider()
        SectionHeader(L("Apps"), isExpanded: $isExpanded,
                      summary: routing.listedApps.isEmpty ? L("Nothing playing") : nil,
                      accessory: routing.isSyncedToMacOutput ? nil : AnyView(syncButton),
                      summaryView: routing.listedApps.isEmpty ? nil : AnyView(collapsedIcons))
        if isExpanded {
            if routing.listedApps.isEmpty {
                Text(L("Apps appear here while they play sound."))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
            VStack(spacing: 4) {
                ForEach(routing.listedApps) { app in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            let isMuted = routing.isMuted(app)
                            Button { routing.toggleMute(for: app) } label: {
                                Group {
                                    if let icon = app.icon {
                                        Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                                    } else {
                                        Image(systemName: "app").frame(width: 22)
                                    }
                                }
                                .opacity(isMuted ? 0.4 : 1)
                                .overlay(alignment: .bottomTrailing) {
                                    if isMuted {
                                        Image(systemName: "speaker.slash.fill")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(2)
                                            .background(Circle().fill(Color.red))
                                            .offset(x: 3, y: 3)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            // Name on hover keeps the row compact.
                            .help(isMuted ? L("%@ (muted). Click to unmute.", app.name) : L("%@. Click to mute.", app.name))
                            Slider(value: Binding(
                                get: { Double(routing.volume(for: app)) },
                                set: { routing.setVolume(Float($0), for: app) }
                            ), in: 0...Double(routing.maxVolume))
                            .controlSize(.small)
                            .tint(routing.volume(for: app) > 1.001 ? .orange : nil)
                            .opacity(routing.isMuted(app) ? 0.5 : 1)
                            .help(volumeHelp(for: app))
                            destinationMenu(for: app)
                        }
                        if let hint = stabilityHint(for: app) {
                            Text(hint).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let error = routing.errors[app.bundleID] {
                            Text(error).font(.caption).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
        }
    }

    /// Small icons of the listed apps, shown in the header while the section is collapsed.
    private var collapsedIcons: some View {
        let apps = routing.listedApps
        let shown = apps.prefix(7)
        return HStack(spacing: 3) {
            ForEach(Array(shown)) { app in
                Group {
                    if let icon = app.icon {
                        Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "app").font(.system(size: 12)).frame(width: 16, height: 16)
                    }
                }
                .opacity(routing.isMuted(app) ? 0.35 : 1)
            }
            if apps.count > shown.count {
                Text("+\(apps.count - shown.count)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .help(apps.map(\.name).joined(separator: ", "))
    }
}

/// MenuBarExtra windows grow when content gets taller but never shrink back (a SwiftUI bug),
/// leaving an empty frame. This resizes the hosting window to fit, keeping its top edge in place.
private struct WindowFitter: NSViewRepresentable {
    let trigger: String
    var isPanel = true

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = view.window, let content = window.contentView else { return }
            let fitting = content.fittingSize
            guard fitting.height > 0, abs(fitting.height - content.frame.height) > 1 else { return }
            var frame = window.frame
            let newFrameHeight = window.frameRect(forContentRect: NSRect(origin: .zero, size: fitting)).height
            frame.origin.y += frame.height - newFrameHeight
            frame.size.height = newFrameHeight
            window.setFrame(frame, display: true, animate: false)
            window.invalidateShadow()
        }
    }

}

/// Rounded panel like macOS 26's Control Center: Liquid Glass where available, otherwise a material.
struct PanelBackground: ViewModifier {
    let enabled: Bool
    private let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
    /// Room for the shadow inside the transparent window. It has to fade out completely before the window
    /// ends, or its cut-off edge shows as a faint grey rectangle. Less at the top, where the window
    /// reaches over the menu bar and the shadow is weakest.
    static let margins = EdgeInsets(top: 24, leading: 44, bottom: 44, trailing: 44)

    func body(content: Content) -> some View {
        if !enabled {
            content
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                .padding(Self.margins)
        } else {
            content.background(.regularMaterial, in: shape)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                .padding(Self.margins)
        }
    }
}

/// Section title that collapses its section, like Control Center's disclosure rows.
/// When collapsed it can show a short summary (e.g. the device in use).
private struct SectionHeader: View {
    let title: String
    @Binding var isExpanded: Bool
    var summary: String? = nil
    /// Optional small control shown before the chevron (e.g. Apps' "Sync all").
    var accessory: AnyView? = nil
    /// Optional custom summary for the collapsed state (e.g. Apps' row of playing-app icons).
    var summaryView: AnyView? = nil
    @State private var hovering = false
    init(_ title: String, isExpanded: Binding<Bool>, summary: String? = nil, accessory: AnyView? = nil,
         summaryView: AnyView? = nil) {
        self.title = title; _isExpanded = isExpanded; self.summary = summary; self.accessory = accessory
        self.summaryView = summaryView
    }
    var body: some View {
        // The accessory sits between the title and the chevron, so chevrons line up in every section.
        HStack(spacing: 6) {
            toggleButton {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    if !isExpanded, let summaryView {
                        summaryView
                    } else if !isExpanded, let summary {
                        Text(summary).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            if let accessory, isExpanded { accessory }
            toggleButton {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(hovering ? Color.primary.opacity(0.06) : .clear))
        .onHover { hovering = $0 }
        .help(isExpanded ? L("Collapse %@", title) : L("Expand %@", title))
    }

    private func toggleButton<L: View>(@ViewBuilder _ label: () -> L) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
        } label: {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Label on the left, small switch on the right.
private struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; _isOn = isOn }
    var body: some View {
        HStack {
            Text(title).lineLimit(2).fixedSize(horizontal: false, vertical: true) // some languages need two lines
            Spacer()
            Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
        .padding(.horizontal, 6)
    }
}

/// Full-width text row that highlights on hover, like a menu item.
private struct MenuRow: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering && isEnabled ? Color.primary.opacity(0.08) : .clear))
        }
        .buttonStyle(.plain)
        .foregroundStyle(isEnabled ? .primary : .secondary)
        .onHover { hovering = $0 }
    }
}

/// Small connection-type mark after a device name, like macOS's Sound menu. Built-in and virtual
/// devices get none (except the headphone jack). Port badges are drawn to share one style.
private struct ConnectionBadge: View {
    let transportType: UInt32
    var isHeadphoneJack = false
    private let line = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)

    var body: some View {
        Group {
            switch transportType {
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
                BluetoothGlyph().stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                    .frame(width: 7, height: 11)
                    .help("Bluetooth")
            case kAudioDeviceTransportTypeUSB:
                USBCGlyph().stroke(style: line).frame(width: 15, height: 5).help("USB")
            case kAudioDeviceTransportTypeBuiltIn where isHeadphoneJack:
                JackGlyph().stroke(style: line).frame(width: 15, height: 5).help(L("3.5 mm headphone jack"))
            case kAudioDeviceTransportTypeThunderbolt:
                Image(systemName: "bolt.fill").help("Thunderbolt")
            case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
                // The connector's own outline: HDMI's tapered plug, DisplayPort's single cut corner.
                PortGlyph(isHDMI: transportType == kAudioDeviceTransportTypeHDMI)
                    .stroke(style: line)
                    .frame(width: 15, height: 5)
                    .help(transportType == kAudioDeviceTransportTypeHDMI ? "HDMI" : "DisplayPort")
            case kAudioDeviceTransportTypeAirPlay:
                Image(systemName: "airplayaudio").help("AirPlay")
            default:
                EmptyView()
            }
        }
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(.secondary)
    }
}

private struct BluetoothGlyph: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        p.move(to: pt(0, 0.27))
        p.addLine(to: pt(1, 0.73))
        p.addLine(to: pt(0.5, 1))
        p.addLine(to: pt(0.5, 0))
        p.addLine(to: pt(1, 0.27))
        p.addLine(to: pt(0, 0.73))
        return p
    }
}

private struct PortGlyph: Shape {
    let isHDMI: Bool
    /// HDMI: about 3:1, both bottom corners chamfered. DisplayPort: one chamfered corner.
    /// Each has a contact bar inside so it reads as a port, not a plain shape.
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        if isHDMI {
            p.addLines([pt(0, 0), pt(1, 0), pt(1, 0.5), pt(0.88, 1), pt(0.12, 1), pt(0, 0.5)])
        } else {
            p.addLines([pt(0, 0), pt(1, 0), pt(1, 0.55), pt(0.86, 1), pt(0, 1)])
        }
        p.closeSubpath()
        let bar = isHDMI ? (0.2, 0.8) : (0.15, 0.72)
        p.move(to: pt(bar.0, 0.47))
        p.addLine(to: pt(bar.1, 0.47))
        return p
    }
}

/// USB-C socket: a fully rounded slot with its contact tongue.
private struct USBCGlyph: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: r, cornerRadius: r.height / 2)
        p.move(to: CGPoint(x: r.minX + r.width * 0.25, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.75, y: r.midY))
        return p
    }
}

/// 3.5 mm plug seen from the side: grip, then the shaft with its two rings and rounded tip.
private struct JackGlyph: Shape {
    func path(in r: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var p = Path(roundedRect: CGRect(origin: pt(0, 0), size: CGSize(width: r.width * 0.4, height: r.height)),
                     cornerRadius: r.height * 0.2)
        let top: CGFloat = 0.3, bottom: CGFloat = 0.7
        let tipR = r.height * (bottom - top) / 2
        p.move(to: pt(0.4, top))
        p.addLine(to: CGPoint(x: r.maxX - tipR, y: pt(0, top).y))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.midY), control: CGPoint(x: r.maxX, y: pt(0, top).y))
        p.addQuadCurve(to: CGPoint(x: r.maxX - tipR, y: pt(0, bottom).y), control: CGPoint(x: r.maxX, y: pt(0, bottom).y))
        p.addLine(to: pt(0.4, bottom))
        for x in [0.62, 0.8] as [CGFloat] {
            p.move(to: pt(x, top)); p.addLine(to: pt(x, bottom))
        }
        return p
    }
}

/// Output priority, most wanted first. Picking a device in Output moves it to the top; this list
/// lets you fine-tune the order. Devices that aren't connected are dimmed.
private struct PriorityList: View {
    @ObservedObject var audio: AudioManager

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(L("Output priority")).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
            ForEach(Array(audio.priorityUIDs.enumerated()), id: \.element) { index, uid in
                PriorityRow(index: index, count: audio.priorityUIDs.count,
                            name: audio.knownNames[uid] ?? audio.devices.first { $0.uid == uid }?.name ?? L("Unknown device"),
                            connected: audio.isConnected(uid: uid),
                            move: { audio.movePriority(uid, up: $0) },
                            remove: { audio.removeFromPriority(uid) })
            }
        }
        .padding(.leading, 6)
    }
}

private struct PriorityRow: View {
    let index: Int
    let count: Int
    let name: String
    let connected: Bool
    let move: (Bool) -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 12)
            Text(name).font(.callout).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(connected ? .primary : .secondary)
                .help(connected ? name : L("%@ (not connected)", name))
            Spacer(minLength: 4)
            if hovering {
                Button { move(true) } label: { Image(systemName: "chevron.up") }
                    .disabled(index == 0).help(L("Move up"))
                Button { move(false) } label: { Image(systemName: "chevron.down") }
                    .disabled(index == count - 1).help(L("Move down"))
                Button(action: remove) { Image(systemName: "xmark") }.help(L("Remove from the list"))
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.vertical, 2).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Color.primary.opacity(0.06) : .clear))
        .onHover { hovering = $0 }
    }
}

/// Compact battery readout like the Bluetooth menu: a battery glyph and the percentage.
private struct BatteryLabel: View {
    let percent: Int
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(percent <= 20 ? Color.red : Color.secondary)
            Text("\(percent)%").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }
    private var symbol: String {
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}
