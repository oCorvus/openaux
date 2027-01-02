import AppKit
import CoreAudio
import SwiftUI

struct MenuView: View {
    @ObservedObject var audio: AudioManager
    @ObservedObject private var routing = RoutingManager.shared
    @ObservedObject private var side = SideOutputs.shared
    @ObservedObject private var effects = DeviceEffects.shared
    @ObservedObject private var warnings = LevelWarnings.shared
    @AppStorage("levelMeter") private var savedMeter = false
    /// True in the menu bar panel (draws its own rounded glass), false in the regular window.
    var isPanel = true
    /// How tall the menu may get: the room on the screen it opens on.
    @ObservedObject var room = MenuRoom()
    @ObservedObject private var updates = UpdateChecker.shared
    @ObservedObject private var whatsNew = WhatsNew.shared
    @ObservedObject private var battery = BatteryMonitor.shared // keepListed follows its list of paired devices
    // Collapsed or expanded sections, remembered across launches.
    @AppStorage("section.output") private var outputOpen = true
    @AppStorage("section.input") private var inputOpen = true
    @AppStorage("section.apps") private var appsOpen = true
    /// Crossfeed and EQ, under the output in use.
    @AppStorage("section.effects") private var effectsOpen = false

    /// Quit only asks at first, so that a missed click on the button next to it can't quit.
    @State private var asksToQuit = false
    /// Set while Bypass DAW asks first, because the DAW would move to the speakers.
    @State private var speakerMove = Demo.asksToBypass ? RoutingManager.shared.speakerMoveOnBypass : nil
    @State private var warningHeight: CGFloat = 0

    /// The volume and the footer always stay visible; the lists between them scroll when they don't fit.
    static let barHeight: CGFloat = 50
    /// The meter adds a line under the slider.
    private var showsMeter: Bool { Demo.isOn ? Demo.showsMeter : savedMeter }
    private var topHeight: CGFloat { Self.barHeight + (showsMeter ? LevelMeterRow.height + 3 : 0) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                volumeRow
                if showsMeter { LevelMeterRow() }
            }
            .padding(.horizontal, 20)
            .frame(height: topHeight)
            Divider().padding(.horizontal, 20) // as wide as the text and icons, like macOS's menus
            FittingScroll(maxHeight: room.height - topHeight - Self.barHeight - 2 - (showsWhatsNew ? WhatsNewRow.height + 1 : 0)
                              - (speakerMove == nil ? 0 : warningHeight),
                          flash: room.openings) { sections }
            Divider().padding(.horizontal, 20) // as wide as the text and icons, like macOS's menus
            if showsWhatsNew {
                WhatsNewRow(open: { SettingsWindow.shared.show(.about, whatsNew: true) }, close: whatsNew.markRead)
                    .padding(.horizontal, 14)
                Divider().padding(.horizontal, 20)
            }
            if let speakerMove {
                SpeakerMoveWarning(move: speakerMove)
                    .padding(.horizontal, 20).padding(.top, 12)
                    .background {
                        GeometryReader { warning in
                            Color.clear.onChange(of: warning.size.height, initial: true) { warningHeight = warning.size.height }
                        }
                    }
            }
            footer
                .padding(.horizontal, 20)
        }
        .frame(width: 320) // fits "AirPods Max 2"-length names next to the battery and the rate pill
        .modifier(PanelBackground(enabled: isPanel))
        .background(WindowFitter(trigger: fitTrigger, isPanel: isPanel))
    }

    /// When there's already a newer version, the dot on the gear leads to that one's notes instead.
    private var showsWhatsNew: Bool { whatsNew.isUnread && updates.availableUpdate == nil }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) {
            outputSection.modifier(SectionSpacing())
            Divider().padding(.horizontal, 6)
            inputSection.modifier(SectionSpacing())
            Divider().padding(.horizontal, 6)
            AppsSection(routing: routing, outputs: audio.devices.filter { !$0.isVirtual && !audio.isHidden($0) },
                        allOutputs: audio.devices, mainOutput: audio.defaultDevice,
                        isExpanded: $appsOpen)
                .modifier(SectionSpacing())
        }
        .padding(.horizontal, 14)
    }

    /// Settings on the left, Quit on the right, lined up with the circles and pills in the lists.
    private var footer: some View {
        Group { if asksToQuit { quitQuestion } else if speakerMove != nil { bypassQuestion } else { mainButtons } }
            .frame(height: Self.barHeight)
            .onChange(of: room.openings) { asksToQuit = false; speakerMove = nil }
            .task(id: asksToQuit) {
                // The buttons come back by themselves, but VoiceOver needs time to read the question.
                guard asksToQuit, !NSWorkspace.shared.isVoiceOverEnabled else { return }
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { asksToQuit = false }
            }
    }

    private var mainButtons: some View {
        HStack(spacing: 0) {
            gear
            Spacer(minLength: 6)
            if effects.showsMono, let device = audio.defaultDevice {
                let isOn = effects.isMono(device)
                FooterButton(help: L("Mono for %@", device.name), isOn: isOn) { effects.toggleMono(device) } label: {
                    Text(L("Mono")).font(.system(size: 12, weight: .medium)).fixedSize()
                        .padding(.horizontal, 12).frame(height: 26)
                }
                .accessibilityAddTraits(isOn ? .isSelected : [])
                Spacer(minLength: 6)
            }
            if routing.showsBypass {
                bypassButton
                Spacer(minLength: 6)
            }
            FooterButton(help: L("Quit %@", AppInfo.name)) { asksToQuit = true } label: {
                Text(L("Quit")).font(.system(size: 12, weight: .medium)).fixedSize()
                    .padding(.horizontal, 12).frame(height: 26)
            }
        }
    }

    private var bypassButton: some View {
        let isOn = routing.skipping.isBypassing, canBypass = isOn || routing.canBypass
        let help = isOn ? L("Your DAW skips %@. Click to bring it back.", AppInfo.name)
            : canBypass ? L("Lets your DAW skip %@ while you record, for low latency.", AppInfo.name) : L("Open your DAW first.")
        return FooterButton(help: help, isOn: isOn) {
            if !isOn, let move = routing.speakerMoveOnBypass { speakerMove = move } else { routing.setBypass(!isOn) }
        } label: {
            Text(L("Bypass DAW")).font(.system(size: 12, weight: .medium)).fixedSize()
                .padding(.horizontal, 12).frame(height: 26)
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .disabled(!canBypass)
        .opacity(canBypass ? 1 : 0.4)
    }

    /// Below the speaker warning. Cancel covers the spot where Quit was, as in `quitQuestion`.
    private var bypassQuestion: some View {
        HStack(spacing: 0) {
            FooterButton(help: L("Bypass Anyway")) { speakerMove = nil; routing.setBypass(true) } label: {
                Text(L("Bypass Anyway")).font(.system(size: 12, weight: .medium)).fixedSize()
                    .padding(.horizontal, 12).frame(height: 26)
            }
            Spacer(minLength: 6)
            FooterButton(help: L("Cancel")) { speakerMove = nil } label: {
                ZStack {
                    Text(L("Quit")).hidden() // never narrower than Quit
                    Text(L("Cancel"))
                }
                .font(.system(size: 12, weight: .medium)).fixedSize()
                .padding(.horizontal, 12).frame(height: 26)
            }
        }
    }

    /// Takes the place of the buttons after a click on Quit. Cancel covers the spot where Quit was, so a double-click
    /// there doesn't quit either.
    private var quitQuestion: some View {
        HStack(spacing: 0) {
            FooterButton(help: L("Quit %@", AppInfo.name), isRed: true) {
                NSApplication.shared.terminate(nil)
            } label: {
                Text(L("Quit %@", AppInfo.name)).font(.system(size: 12, weight: .semibold)).fixedSize()
                    .padding(.horizontal, 12).frame(height: 26)
            }
            Spacer(minLength: 6)
            FooterButton(help: L("Cancel")) { asksToQuit = false } label: {
                ZStack {
                    Text(L("Quit")).hidden() // never narrower than Quit
                    Text(L("Cancel"))
                }
                .font(.system(size: 12, weight: .medium)).fixedSize()
                .padding(.horizontal, 12).frame(height: 26)
            }
        }
    }

    private var gear: some View {
        FooterButton(help: updates.availableUpdate.map { L("Version %@ is available.", $0.version) } ?? L("Settings")) {
            // The update's Install button is in About, so the dot leads straight to it.
            SettingsWindow.shared.show(updates.availableUpdate == nil ? nil : .about)
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 26)
                .accessibilityLabel(L("Settings"))
        }
        .overlay(alignment: .topTrailing) {
            if updates.availableUpdate != nil {
                Circle().fill(Color.accentColor).frame(width: 8, height: 8).allowsHitTesting(false)
            }
        }
    }

    /// How far crossfeed or EQ went over, if it did; 0 is less than 0.1 dB.
    private func headroomSuggestion(for device: AudioDevice) -> Double? {
        guard !warnings.dismissed.contains(device.uid), !effects.hasHeadroom, effects.effect(for: device.uid)?.raisesPeaks == true else { return nil }
        return warnings.suggestions[device.uid]
    }
    private var suggestionText: String? {
        audio.defaultDevice.flatMap { device in
            headroomSuggestion(for: device).map { HeadroomSuggestion.text(device, over: $0, effects) }
        }
    }

    @ViewBuilder private var outputSection: some View {
        SectionHeader(L("Output"), isExpanded: $outputOpen,
                      warning: audio.defaultDevice.flatMap { warnings.over(on: $0.uid) },
                      sign: suggestionText,
                      summary: audio.defaultDevice?.name,
                      summaryView: audio.defaultDevice.flatMap { device in
                          let status = EffectStatus(device, effects)
                          return status.isEmpty ? nil : AnyView(EffectSummary(name: device.name, status: status))
                      })
        if outputOpen {
        VStack(spacing: 0) { // rows 32 pt apart, like macOS's
            ForEach(audio.visibleDevices) { device in
                let isSelected = device.id == (audio.switchingTo ?? audio.defaultID)
                let status = isSelected ? EffectStatus(device, effects) : EffectStatus()
                DeviceRow(device: device, isSelected: isSelected, isHidden: false, effects: status,
                          setRate: { audio.setSampleRate(device, $0) },
                          keepListed: keepListed(device),
                          select: { audio.select(device) },
                          toggleHidden: { audio.setHidden(device, true) })
                    .overlay(alignment: .leading) {
                        // In the margin, like the arrows in Finder's lists, so the name keeps its room.
                        if !status.isEmpty { EffectsArrow(isOpen: $effectsOpen, isOn: status.isOn, name: device.name).offset(x: -12) }
                    }
                if !status.isEmpty, effectsOpen { EffectRows(device: device, status: status, effects: effects) }
                if isSelected, let over = headroomSuggestion(for: device) { HeadroomSuggestion(device: device, over: over, effects: effects) }
            }
            disconnectedRows(audio.disconnectedOutputs, asInput: false)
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
                Notice(status)
                if audio.offerReset {
                    Spacer(minLength: 0)
                    Button(L("Reset Audio")) { audio.resetAudio() }
                        .controlSize(.small)
                        .disabled(audio.isResetting)
                        .help(L("Restarts macOS's audio service. Use this when nothing plays even though the right device is selected."))
                }
            }
            .padding(.horizontal, 6)
        }
        if let device = audio.defaultDevice, let error = effects.problem(for: device.uid) {
            Notice(error)
                .padding(.horizontal, 6)
        }
    }

    @ViewBuilder private var inputSection: some View {
        SectionHeader(L("Input"), isExpanded: $inputOpen,
                      summary: audio.inputDevices.first { $0.id == audio.defaultInputID }?.name)
        if inputOpen {
        VStack(spacing: 0) { // rows 32 pt apart, like macOS's
            ForEach(audio.visibleInputDevices) { device in
                DeviceRow(device: device, isSelected: device.id == audio.defaultInputID, isHidden: false,
                          symbolOverride: device.isBluetooth ? nil : (device.transportType == kAudioDeviceTransportTypeBuiltIn ? "laptopcomputer" : "mic"),
                          setRate: { audio.setSampleRate(device, $0) },
                          keepMicOn: audio.keepMicOnUIDs.contains(device.uid),
                          toggleKeepMic: { audio.setKeepMicOn(device, !audio.keepMicOnUIDs.contains(device.uid)) },
                          keepListed: keepListed(device),
                          select: { audio.selectInput(device) },
                          toggleHidden: { audio.setHidden(device, true) })
            }
            disconnectedRows(audio.disconnectedInputs, asInput: true)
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
                .padding(.horizontal, 6)
        }
        }
    }

    /// The "keep in list" setting of a connected Bluetooth device, for its right-click menu.
    private func keepListed(_ device: AudioDevice) -> Binding<Bool>? {
        guard let address = device.bluetoothAddress,
              let known = audio.pinChoices.first(where: { $0.address == address }) else { return nil }
        return Binding(get: { audio.isPinned(address) }, set: { audio.setPinned(known, $0) })
    }

    private func disconnectedRows(_ pins: [PinnedDevice], asInput: Bool) -> some View {
        ForEach(pins) { pin in
            DisconnectedRow(pin: pin, isConnecting: audio.connectingAddress == pin.address,
                            isBusy: audio.connectingAddress != nil,
                            connect: { audio.connect(pin, asInput: asInput) },
                            remove: { audio.setPinned(pin, false) })
        }
    }

    /// Changes whenever the content height can change, so the window re-fits.
    private var fitTrigger: String {
        "\(showsMeter)\(suggestionText ?? "")\(speakerMove == nil ? 0 : warningHeight)\(routing.skipping)\(showsWhatsNew)\(outputOpen)\(effectsOpen)\(audio.defaultDevice.map { EffectStatus($0, effects).count } ?? 0)\(inputOpen)\(appsOpen)\(room.height)-\(audio.showHiddenDevices)-\(audio.visibleDevices.count)-\(audio.hiddenDevices.count)-\(audio.status ?? "")\(audio.offerReset)\(audio.defaultDevice.flatMap { effects.problem(for: $0.uid) } ?? "")-\(side.outputs.map(\.id))-\(routing.listedApps.count)-\(routing.listedApps.filter(\.isDAW).map(\.outputDeviceIDs))-\(routing.errors)-\(routing.targets.count)-\(routing.muted.count)-\(audio.visibleInputDevices.count)-\(audio.keepMicOnUIDs.count)-\(routing.allowBoost)-\(audio.defaultInputID ?? 0)-\(audio.disconnectedOutputs.count)-\(audio.disconnectedInputs.count)"
    }

    /// One wave for each third of the slider and none at zero. The slash is only for mute.
    private var speakerSymbol: String {
        // Outputs without a volume control (HDMI, many interfaces) report 0 but play at full volume.
        Self.speakerSymbol(volume: audio.canSetVolume ? audio.volume : 1, isMuted: audio.isMuted)
    }

    fileprivate static func speakerSymbol(volume: Float, isMuted: Bool) -> String {
        if isMuted { return "speaker.slash.fill" }
        switch volume {
        case ...0: return "speaker.fill"
        case ..<(1 / 3): return "speaker.wave.1.fill"
        case ..<(2 / 3): return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    private var volumeRow: some View {
        HStack(spacing: 6) { // the slider starts where the app sliders do
            Button {
                audio.toggleMute()
            } label: {
                // As large as Control Center's. The width is fixed for the widest icon and the speaker stays at
                // the left, so neither it nor the slider moves when the waves change.
                Image(systemName: speakerSymbol)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 24, height: 22, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(audio.defaultDevice.map { audio.isMuted ? L("%@ (muted). Click to unmute.", $0.name) : L("%@. Click to mute.", $0.name) } ?? "")
            Slider(
                value: Binding(get: { Double(audio.shownVolume) }, set: { audio.setVolume(Float($0)) }),
                in: 0...1
            )
            .disabled(!audio.canSetVolume)
            if audio.isMuted { MutedLabel() }
        }
    }
}

/// The room a menu has, set by whoever shows it. Unlimited until then.
final class MenuRoom: ObservableObject {
    @Published var height: CGFloat = .greatestFiniteMagnitude
    /// Counts openings, so the scroll bar can show itself for a moment each time.
    @Published var openings = 0
}

/// The same space around and inside every section.
private struct SectionSpacing: ViewModifier {
    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 8) { content }.padding(.vertical, 12)
    }
}

/// As tall as its content, up to `maxHeight`; then it scrolls, and fades out where there's more to see.
struct FittingScroll<Content: View>: View {
    let maxHeight: CGFloat
    /// Shows the scroll bar briefly whenever this changes, as a hint that there's more.
    var flash = 0
    @ViewBuilder let content: Content
    @State private var more = Edges(top: false, bottom: false)

    private struct Edges: Equatable { var top, bottom: Bool }

    var body: some View {
        HeightLimit(max: maxHeight) {
            ScrollView(.vertical) {
                content
                    .background {
                        GeometryReader { content in
                            let visible = content.bounds(of: .scrollView) ?? CGRect(origin: .zero, size: content.size)
                            let now = Edges(top: visible.minY > 1, bottom: visible.maxY < content.size.height - 1)
                            Color.clear.onChange(of: now, initial: true) { more = now }
                        }
                    }
                    .background(OverlayScroller())
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(trigger: flash)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [more.top ? .clear : .black, .black], startPoint: .top, endPoint: .bottom).frame(height: 22)
                    Color.black
                    LinearGradient(colors: [.black, more.bottom ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: 22)
                }
            }
        }
    }
}

/// Gives its one child the height it would like, up to a maximum. Worked out in a single layout pass, so the
/// window never opens at the wrong height first.
struct HeightLimit: Layout {
    let max: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, Swift.max(max, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Keeps the scroll bar floating over the content. The kind macOS shows with a mouse takes up width, which would
/// make the lists narrower than the rows above and below them.
private struct OverlayScroller: NSViewRepresentable {
    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }
        func apply() {
            DispatchQueue.main.async { [weak self] in
                guard let scroll = self?.enclosingScrollView, scroll.scrollerStyle != .overlay else { return }
                scroll.scrollerStyle = .overlay
            }
        }
    }
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.apply() }
}

extension Image {
    /// One colour as a picture, because glass blends plain colours with what's behind it: orange turned pale yellow
    /// in Dark Mode, and red coral.
    static func swatch(_ color: NSColor) -> Image {
        Image(nsImage: NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        }).renderingMode(.original).resizable()
    }
}

/// For buttons that open a menu. The plain style's pressed look could stay on after the menu closed.
private struct MenuButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Grey capsule or circle in the footer, a little darker under the pointer.
private struct FooterButton<Label: View>: View {
    let help: String
    /// Blue, for buttons that switch something on and off.
    var isOn = false
    /// Apple's own red, for the one that quits.
    var isRed = false
    private static var red: Image { .swatch(.systemRed) }
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label.foregroundStyle(isOn || isRed ? Color.white : Color.primary)
                .background {
                    if isRed { Self.red.clipShape(Capsule()) }
                    else { Capsule().fill(isOn ? Color.accentColor : Color.primary.opacity(hovering ? 0.18 : 0.1)) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Whether crossfeed and EQ are on for a device. Each is there only if it was added in Settings › Effects, crossfeed
/// only for a device that can be headphones, and EQ only for one with a profile.
private struct EffectStatus {
    enum State { case on, off, paused }
    var crossfeed, eq: State?

    init() {}
    init(_ device: AudioDevice, _ effects: DeviceEffects) {
        if effects.showsCrossfeed, device.canCrossfeed {
            crossfeed = !effects.isCrossfeedOn(device) ? .off : effects.isCrossfeedPaused(device) ? .paused : .on
        }
        if effects.showsEQ, effects.settings[device.uid]?.chosen != nil { eq = effects.isEQOn(device) ? .on : .off }
    }

    var count: Int { (crossfeed == nil ? 0 : 1) + (eq == nil ? 0 : 1) }
    var isEmpty: Bool { count == 0 }
    var isOn: Bool { crossfeed == .on || eq == .on }

    /// "Crossfeed on · EQ off", with what's on in blue.
    var text: AttributedString {
        var text = AttributedString()
        for (name, state) in [(L("Crossfeed"), crossfeed), (L("EQ"), eq)] {
            guard let state else { continue }
            if !text.characters.isEmpty { text += AttributedString(" · ") }
            switch state {
            case .on:
                var part = AttributedString(L("%@ on", name))
                part.swiftUI.foregroundColor = Color.accentColor
                part.swiftUI.font = Font.system(size: 10, weight: .semibold)
                text += part
            case .off: text += AttributedString(L("%@ off", name))
            case .paused: text += AttributedString(L("%@ paused", name))
            }
        }
        return text
    }
}

/// The output in use while the section is closed, after a mark for crossfeed and EQ: blue is on, faded is off.
private struct EffectSummary: View {
    let name: String
    let status: EffectStatus

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                if let crossfeed = status.crossfeed {
                    CrossfeedIcon().scaleEffect(0.875).frame(width: 14, height: 14).modifier(Mark(isOn: crossfeed == .on))
                }
                if let eq = status.eq { Text(L("EQ")).font(.caption.weight(.semibold)).fixedSize().modifier(Mark(isOn: eq == .on)) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(status.text))
            Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }

    private struct Mark: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View {
            content.foregroundStyle(isOn ? Color.accentColor : Color.primary).opacity(isOn ? 1 : 0.35)
        }
    }
}

/// Opens and closes crossfeed and EQ under the output in use. Blue while either is on.
private struct EffectsArrow: View {
    @Binding var isOpen: Bool
    let isOn: Bool
    let name: String
    @State private var hovering = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .foregroundStyle(isOn ? Color.accentColor : Color.primary.opacity(hovering ? 0.9 : 0.55))
                .frame(width: 18, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(L("Crossfeed and EQ for %@", name))
        .accessibilityLabel(L("Crossfeed and EQ for %@", name))
        .accessibilityValue(isOpen ? L("Expanded") : L("Collapsed"))
    }
}

/// Crossfeed and EQ for the output in use, each with a switch and a list to pick from. Lined up with the device's name.
private struct EffectRows: View {
    let device: AudioDevice
    let status: EffectStatus
    @ObservedObject var effects: DeviceEffects

    var body: some View {
        VStack(spacing: 0) {
            if let crossfeed = status.crossfeed {
                let chosen = effects.crossfeed(for: device.uid)
                EffectRow(title: L("Crossfeed"), value: chosen.name, isOn: crossfeed == .on,
                          help: crossfeed == .paused ? L("Crossfeed is paused while Mono is on.")
                              : L("Crossfeed for %1$@: %2$@", device.name, "\(chosen.name), \(chosen.numbers)"),
                          menuHelp: L("Crossfeed strength for %@", device.name), toggle: { effects.toggleCrossfeed(device) }) {
                    if crossfeed == .paused { Section(L("Crossfeed is paused while Mono is on.")) { crossfeedChoices } } else { crossfeedChoices }
                    Divider()
                    Button(L("Add Your Own…")) {
                        SettingsWindow.shared.show(.effects)
                        effects.editCrossfeed()
                    }
                }
                .opacity(crossfeed == .paused ? 0.6 : 1)
            }
            if let eq = status.eq, let profile = effects.settings[device.uid]?.chosen {
                EffectRow(title: L("EQ"), value: profile.name, isOn: eq == .on, help: L("EQ for %1$@: %2$@", device.name, profile.name),
                          menuHelp: L("EQ profiles for %@", device.name), toggle: { effects.toggleEQ(device) }) {
                    eqChoices
                    Divider()
                    Button(L("Import Profile…")) { ProfileImport.chooseAndUse(uid: device.uid, name: device.name) }
                }
            }
        }
        .padding(.top, 2).padding(.bottom, 4)
    }

    private var crossfeedChoices: some View {
        ForEach(effects.crossfeeds) { preset in
            choice("\(ShortName.shorten(preset.name)) (\(preset.numbers))",
                   isChosen: effects.crossfeed(for: device.uid).id == preset.id) { effects.chooseCrossfeed(preset.id, for: device) }
        }
    }

    @ViewBuilder private var eqChoices: some View {
        let profiles = effects.profiles(for: device.uid), short = ShortName.map(profiles.map(\.profile.name))
        ForEach(profiles) { saved in
            choice(short[saved.profile.name] ?? saved.profile.name, isChosen: effects.chosenID(for: device.uid) == saved.id) {
                effects.choose(saved.id, uid: device.uid, turnOn: true)
            }
            .accessibilityLabel(saved.profile.name)
        }
    }

    private func choice(_ title: String, isChosen: Bool, choose: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isChosen }, set: { _ in choose() }))
    }
}

/// Under the output in use, once crossfeed or EQ has gone over. Also while their rows are closed.
private struct HeadroomSuggestion: View {
    let device: AudioDevice
    let over: Double
    @ObservedObject var effects: DeviceEffects
    @State private var overButton = false
    @State private var overHide = false

    static func text(_ device: AudioDevice, over: Double, _ effects: DeviceEffects) -> String {
        let effect = effects.effect(for: device.uid), decibels = LevelWarnings.text(over), isTiny = over < 0.1
        if effect?.eq == nil {
            return isTiny ? L("Crossfeed pushed peaks less than 0.1 dB over.") : L("Crossfeed pushed peaks up to %@ dB over.", decibels)
        }
        if effect?.crossfeed == nil {
            return isTiny ? L("EQ pushed peaks less than 0.1 dB over.") : L("EQ pushed peaks up to %@ dB over.", decibels)
        }
        return isTiny ? L("Crossfeed and EQ pushed peaks less than 0.1 dB over.") : L("Crossfeed and EQ pushed peaks up to %@ dB over.", decibels)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                WarningSign().accessibilityHidden(true)
                Notice(Self.text(device, over: over, effects))
            }
            HStack(spacing: 10) {
                Button { effects.hasHeadroom = true } label: {
                    Text(L("Turn On Headroom")).font(.caption.weight(.medium)).fixedSize()
                        .foregroundStyle(overButton ? Color.white : .primary)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(overButton ? Color.accentColor : Color.primary.opacity(0.1)))
                        .contentShape(Capsule())
                }
                .onHover { overButton = $0 }
                .help(L("Plays at least 3 dB quieter while either is on, so they can't cause overs."))
                Button { LevelWarnings.shared.dismissSuggestion(for: device.uid) } label: {
                    Text(L("Dismiss")).font(.caption).fixedSize()
                        .foregroundStyle(overHide ? .primary : .secondary)
                        .contentShape(Rectangle())
                }
                .onHover { overHide = $0 }
                .help(L("Hides this for %@ until %@ restarts.", device.name, AppInfo.name))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 40).padding(.trailing, 6).padding(.top, 2).padding(.bottom, 6)
    }
}

/// A name, and a capsule in two parts: what's chosen, which switches it on and off, and an arrow, which opens the list.
/// Blue while it's on. It keeps its size, so the pointer stays on the switch when comparing.
private struct EffectRow<Items: View>: View {
    let title, value: String
    let isOn: Bool
    let help, menuHelp: String
    let toggle: () -> Void
    @ViewBuilder let menu: Items
    @State private var overToggle = false
    @State private var overArrow = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title).fixedSize()
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                Button(action: toggle) {
                    Text(ShortName.shorten(value, to: 130)).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        .opacity(isOn ? 1 : 0.6)
                        .padding(.leading, 10).padding(.trailing, 7).frame(height: 22)
                        .background(overToggle && !isOn ? Color.primary.opacity(0.08) : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { overToggle = $0 }
                .help(help)
                .accessibilityLabel(help)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                Rectangle().fill(isOn ? Color.white.opacity(0.4) : Color.primary.opacity(0.2)).frame(width: 1, height: 12)
                Menu { menu } label: {
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .padding(.leading, 7).padding(.trailing, 9).frame(height: 22)
                        .background(overArrow && !isOn ? Color.primary.opacity(0.08) : .clear)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(MenuButtonStyle())
                .menuIndicator(.hidden)
                .fixedSize()
                .onHover { overArrow = $0 }
                .help(menuHelp)
                .accessibilityLabel(menuHelp)
            }
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .background(isOn ? Color.accentColor : Color.primary.opacity(0.1))
            .clipShape(Capsule())
        }
        .padding(.leading, 40).padding(.trailing, 6)
        .frame(height: 28)
    }
}

/// Headphones with an arrow going each way.
struct CrossfeedIcon: View {
    static let size: CGFloat = 16

    var body: some View {
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: 1.5, y: 9.6))
                p.addArc(center: CGPoint(x: 8, y: 8), radius: 6.5, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                p.addLine(to: CGPoint(x: 14.5, y: 9.6))
            }
            .stroke(style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round))
            Path { p in
                for x in [2.4, 13.6] { p.move(to: CGPoint(x: x, y: 9.7)); p.addLine(to: CGPoint(x: x, y: 13.3)) }
            }
            .stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            Path { p in
                p.addLines([CGPoint(x: 5.4, y: 9.1), CGPoint(x: 10.4, y: 9.1)])
                p.addLines([CGPoint(x: 8.9, y: 7.5), CGPoint(x: 10.6, y: 9.1), CGPoint(x: 8.9, y: 10.7)])
                p.addLines([CGPoint(x: 10.6, y: 12.9), CGPoint(x: 5.6, y: 12.9)])
                p.addLines([CGPoint(x: 7.1, y: 11.3), CGPoint(x: 5.4, y: 12.9), CGPoint(x: 7.1, y: 14.5)])
            }
            .stroke(style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round))
        }
        .frame(width: Self.size, height: Self.size)
        .accessibilityElement()
    }
}

/// The system volume of an output that apps play to besides the Mac's own.
private struct SideOutputRow: View {
    let output: SideOutputs.Output
    @ObservedObject private var warnings = LevelWarnings.shared

    var body: some View {
        let name = output.device.name
        VStack(spacing: 2) {
            HStack(spacing: 8) {
                Text(name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let over = warnings.over(on: output.device.uid) { SolidText(text: over.text, color: over.color).help(over.help) }
                if output.isMuted { Text(L("Muted")).foregroundStyle(.secondary).fixedSize() }
                else if output.isAtZero { Notice(L("Volume is at zero")).fixedSize() }
            }
            .font(.caption)
            HStack(spacing: 8) { // lined up with the app sliders
                Button { SideOutputs.shared.toggleMute(output) } label: {
                    Image(systemName: MenuView.speakerSymbol(volume: output.isAtZero ? 0 : output.volume, isMuted: output.isMuted))
                        .font(.system(size: 10, weight: .medium))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.1)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(output.isMuted ? L("%@ (muted). Click to unmute.", name) : L("%@. Click to mute.", name))
                Slider(value: Binding(get: { Double(output.volume) },
                                      set: { SideOutputs.shared.setVolume(Float($0), of: output) }), in: 0...1)
                    .controlSize(.small)
                    .opacity(output.isMuted ? 0.5 : 1)
                    .help(L("%1$@ volume: %2$@%%", name, Int((output.volume * 100).rounded())))
                    .accessibilityLabel(name)
            }
        }
        .padding(.horizontal, 6)
    }
}

/// The line above the footer after an update, until it's clicked or closed. Laid out like the device rows.
private struct WhatsNewRow: View {
    static let height: CGFloat = 44
    let open: () -> Void
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: open) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.1)))
                    Text(L("What's New in %1$@ %2$@", AppInfo.name, AppInfo.version)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
                    .accessibilityLabel(L("Dismiss"))
            }
            .buttonStyle(.plain)
            .help(L("Dismiss"))
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Color.primary.opacity(0.08) : .clear))
        .onHover { hovering = $0 }
        .frame(height: Self.height)
    }
}

private struct DeviceRow: View {
    let device: AudioDevice
    @ObservedObject private var battery = BatteryMonitor.shared
    let isSelected: Bool
    let isHidden: Bool
    /// What to say under the name.
    var effects = EffectStatus()
    var symbolOverride: String? = nil
    var setRate: ((Double) -> Void)? = nil
    var keepMicOn: Bool? = nil
    var toggleKeepMic: (() -> Void)? = nil
    var keepListed: Binding<Bool>? = nil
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
                .buttonStyle(MenuButtonStyle())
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
                    VStack(alignment: .leading, spacing: -1) {
                        HStack(spacing: 8) {
                            Text(device.name).lineLimit(1).truncationMode(.middle)
                            ConnectionBadge(transportType: device.transportType, isHeadphoneJack: device.isHeadphoneJack)
                                .help(device.name) // full name on hover when it's cut off
                        }
                        if !effects.isEmpty {
                            Text(effects.text).font(.system(size: 10)).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .frame(height: 26) // two lines fit in the row's 32 points
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if keepMicOn == nil, let battery = battery.level(for: device), let percent = battery.shown { // outputs only
                BatteryLabel(percent: percent).help(battery.detail)
            }
            if keepMicOn == true, isSelected { // only the selected mic is held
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
            if let keepListed { Toggle(L("Keep in List When Disconnected"), isOn: keepListed) }
            if !isSelected {
                Button(isHidden ? L("Show in List") : L("Hide from List"), action: toggleHidden)
            }
        }
    }
}

/// A Bluetooth device kept in the list while it isn't connected: dimmed icon, crossed-out
/// Bluetooth mark and a Connect pill.
/// Clicking it brings it over to this Mac and switches to it.
private struct DisconnectedRow: View {
    let pin: PinnedDevice
    let isConnecting: Bool
    let isBusy: Bool
    let connect: () -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: connect) {
            HStack(spacing: 8) {
                Image(systemName: AudioDevice(disconnected: pin).symbolName)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 26, height: 26)
                    .background(Circle().strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2.5])))
                    .opacity(isConnecting ? 0.85 : 0.55)
                Text(pin.name).lineLimit(1).truncationMode(.middle)
                BluetoothOffGlyph().stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(.secondary)
                    .frame(width: 13, height: 13)
                    .accessibilityLabel(L("Not connected"))
                Spacer(minLength: 0)
                if isConnecting {
                    ProgressView().controlSize(.mini)
                    Text(L("Connecting…")).font(.caption).foregroundStyle(.primary).fixedSize()
                } else {
                    Text(L("Connect")).font(.caption.weight(.medium)).fixedSize()
                        .foregroundStyle(hovering && !isBusy ? Color.white : .primary)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(hovering && !isBusy ? Color.accentColor : Color.primary.opacity(0.1)))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!isBusy) // not .disabled, which would dim it even more while connecting
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 5).fill(hovering && !isBusy ? Color.primary.opacity(0.08) : .clear))
        .onHover { hovering = $0 }
        .help(L("Connect %@ to this Mac and switch to it", pin.name))
        .contextMenu { Button(L("Hide from List"), action: remove) }
    }
}

/// Per-app output routing, e.g. sending a DAW to AirPods without touching its own audio settings.
private struct AppsSection: View {
    @ObservedObject var routing: RoutingManager
    @ObservedObject private var side = SideOutputs.shared
    @ObservedObject private var warnings = LevelWarnings.shared
    let outputs: [AudioDevice]
    /// Including hidden and virtual ones: an app can still be routed to a device hidden later.
    let allOutputs: [AudioDevice]
    /// Passed in, so the icons are redrawn once macOS has really switched. Asking macOS for it here isn't enough:
    /// the routes change just before the switch, and nothing else in this section does after it.
    let mainOutput: AudioDevice?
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

    /// The device the app is playing to by itself, if that's certain: nothing while it's silent or uses several.
    private func knownOwnDevice(for app: AudioApp) -> AudioDevice? {
        if routing.target(for: app) == .none { return routing.ownDevice(of: app) }
        return app.outputDeviceIDs.count == 1 ? AudioDevice(id: app.outputDeviceIDs[0]) : nil
    }

    /// Same, for the icon, which always needs something to show: else the main output.
    private func ownDevice(for app: AudioApp) -> AudioDevice? {
        knownOwnDevice(for: app) ?? app.outputDeviceIDs.lazy.compactMap { AudioDevice(id: $0) }.first
            ?? mainOutput
    }

    /// The device an app that skips OpenAux plays to.
    private func skippingOutput(of app: AudioApp) -> AudioDevice? {
        app.outputDeviceIDs.lazy.compactMap { AudioDevice(id: $0) }.first ?? mainOutput
    }

    private func destinationName(for app: AudioApp) -> String {
        switch routing.target(for: app) {
        case .none:
            return knownOwnDevice(for: app).map { L("Set by the app (%@). Click to send it elsewhere.", $0.name) }
                ?? L("Set by the app. Click to send it elsewhere.")
        case .systemOutput: return mainOutput.map { L("Follows the main output (%@)", $0.name) } ?? L("Follows the main output")
        case .device(let uid):
            return allOutputs.first { $0.uid == uid }.map { L("Sent to %@", $0.name) } ?? L("Sent to a disconnected device")
        }
    }

    /// Shows where the sound actually goes: grey circle when the app picks its own output,
    /// accent circle when OpenAux sends it somewhere (matching the device lists).
    private func destinationSymbol(for app: AudioApp) -> String {
        switch routing.target(for: app) {
        case .none: return ownDevice(for: app)?.symbolName ?? "speaker.wave.2"
        case .systemOutput: return mainOutput?.symbolName ?? "speaker.wave.2"
        case .device(let uid): return allOutputs.first { $0.uid == uid }?.symbolName ?? "exclamationmark.triangle"
        }
    }

    /// One click sends every app back to the main output (instead of re-picking each one).
    private var syncButton: some View {
        Button { routing.syncAllToMacOutput() } label: {
            Text(L("Sync All"))
                .font(.caption.weight(.medium))
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .help(mainOutput.map { L("Send every app to %@", $0.name) } ?? L("Send every app to the main output"))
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
        let own = knownOwnDevice(for: app)?.name, main = mainOutput?.name
        let short = ShortName.map(outputs.map(\.name) + [own, main].compactMap { $0 })
        let byApp = own.map { L("Set by the app (%@)", short[$0] ?? $0) } ?? L("Set by the app")
        let followMain = main.map { L("Follow main output (%@)", short[$0] ?? $0) } ?? L("Follow main output")
        return Menu {
            Button { routing.setTarget(.none, for: app) } label: {
                if current == .none { Label(byApp, systemImage: "checkmark") } else { Text(byApp) }
            }
            .accessibilityLabel(own.map { L("Set by the app (%@)", $0) } ?? byApp)
            Button { routing.setTarget(.systemOutput, for: app) } label: {
                if current == .systemOutput { Label(followMain, systemImage: "checkmark") } else { Text(followMain) }
            }
            .accessibilityLabel(main.map { L("Follow main output (%@)", $0) } ?? followMain)
            Divider()
            Section(L("Always send to:")) {
                ForEach(outputs) { device in
                    Button { routing.setTarget(.device(device.uid), for: app) } label: {
                        let name = short[device.name] ?? device.name
                        if current == .device(device.uid) { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                    .accessibilityLabel(device.name)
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
        .buttonStyle(MenuButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help(destinationName(for: app))
    }

    var body: some View {
        SectionHeader(L("Apps"), isExpanded: $isExpanded, warning: limitedApps,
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
                    if routing.skipState(of: app) != .none {
                        SkippingAppRow(app: app, isExcluded: routing.skipState(of: app) == .excluded, output: skippingOutput(of: app))
                            .padding(.horizontal, 6)
                    } else { VStack(alignment: .leading, spacing: 2) {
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
                                .overlay(alignment: .topTrailing) { if warnings.limited[app.bundleID] != nil { WarningDot().offset(x: 3, y: -3) } }
                            }
                            .buttonStyle(.plain)
                            // Name on hover keeps the row compact.
                            .help((isMuted ? L("%@ (muted). Click to unmute.", app.name) : L("%@. Click to mute.", app.name))
                                  + (warnings.limiting(app.bundleID).map { "\n" + $0 } ?? ""))
                            AppVolumeSlider(volume: routing.volume(for: app), boost: routing.allowBoost,
                                            set: { routing.setVolume($0, for: app) })
                            .opacity(routing.isMuted(app) ? 0.5 : 1)
                            .help(volumeHelp(for: app))
                            destinationMenu(for: app)
                        }
                        if let hint = stabilityHint(for: app) {
                            Text(hint).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let error = routing.errors[app.bundleID] {
                            Notice(error)
                        }
                    }
                    .padding(.horizontal, 6)
                    }
                }
            }
        }
        // Also with the section collapsed: this may be why an app is silent.
        ForEach(side.outputs) { SideOutputRow(output: $0) }
    }

    /// Which apps are being limited, and by how much.
    private var limitedApps: SectionHeader.Warning? {
        let lines = routing.listedApps.compactMap { app in warnings.limiting(app.bundleID).map { "\(app.name): \($0)" } }
        return lines.isEmpty ? nil : .init(text: L("Limiting"), color: .systemOrange, help: lines.joined(separator: "\n"))
    }

    private func isFaded(_ app: AudioApp) -> Bool {
        switch routing.skipState(of: app) {
        case .none: return routing.isMuted(app)
        case .bypassed: return false
        case .excluded: return true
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
                .opacity(isFaded(app) ? 0.35 : 1)
                .overlay(alignment: .topTrailing) { if warnings.limited[app.bundleID] != nil { WarningDot(size: 6).offset(x: 2, y: -2) } }
            }
            if apps.count > shown.count {
                Text("+\(apps.count - shown.count)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .help(apps.map(\.name).joined(separator: ", "))
    }
}

/// An app that skips OpenAux, so it has no slider and no output to pick. Blue is for now, while Bypass DAW is on.
/// Faded is until it's taken off the list in Settings; a click opens that.
private struct SkippingAppRow: View {
    let app: AudioApp
    let isExcluded: Bool
    let output: AudioDevice?

    var body: some View {
        if isExcluded {
            Button { SettingsWindow.shared.show(.advanced) } label: { row.opacity(0.5).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help(L("%1$@ always skips %2$@. Click to change that in Settings.", app.name, AppInfo.name))
        } else {
            row.help(output.map { L("%1$@ skips %2$@ and plays to %3$@.", app.name, AppInfo.name, $0.name) }
                     ?? L("Your DAW skips %@. Click to bring it back.", AppInfo.name))
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            Group {
                if let icon = app.icon {
                    Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                } else {
                    Image(systemName: "app").frame(width: 22)
                }
            }
            HStack(spacing: 4) {
                if isExcluded { Text(L("Excluded")) } else {
                    Text(L("Bypassed")).fontWeight(.medium).foregroundStyle(Color.accentColor).fixedSize()
                    if let output {
                        Text(verbatim: "·").foregroundStyle(.secondary)
                        Text(output.name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            .font(.system(size: 12))
            Spacer(minLength: 0)
            Image(systemName: output?.symbolName ?? "speaker.wave.2")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.1)))
        }
        .frame(height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(app.name), \(isExcluded ? L("Excluded") : L("Bypassed"))")
    }
}

/// Why Bypass DAW asks first.
private struct SpeakerMoveWarning: View {
    let move: RoutingManager.SpeakerMove

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                Text(L("Your DAW will play from the speakers"))
            }
            .font(.system(size: 13, weight: .semibold))
            Text(move.text).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension RoutingManager.SpeakerMove {
    var text: String {
        L("By itself, it plays to %1$@. With a mic on, that can cause feedback. To stay on %2$@, choose it in the app's own settings first.", speakers, now)
    }
}

/// An app's volume. With boost on it goes up to 200%: a small mark in the middle shows 100%, the bar is blue up to
/// it and orange beyond, and the knob clicks into place there. Clicking the mark, which lights up under the pointer,
/// or double-clicking anywhere on the slider, goes back to 100%.
private struct AppVolumeSlider: View {
    let volume: Float
    let boost: Bool
    let set: (Float) -> Void
    @State private var isOverMark = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    /// Of a small slider: how far the knob's centre stays from the ends, and half its width.
    static let knobInset: CGFloat = 8, knobRadius: CGFloat = 8
    private static let orange = Image.swatch(.systemOrange)
    /// The mark: grey, and white (black in Light Mode, where white would disappear) under the pointer.
    private static let markDark = Image.swatch(NSColor(white: 0.62, alpha: 1)), markLight = Image.swatch(NSColor(white: 0.45, alpha: 1))
    private static let markDarkOver = Image.swatch(.white), markLightOver = Image.swatch(NSColor(white: 0.1, alpha: 1))

    var body: some View {
        Slider(value: Binding(get: { Double(volume) }, set: { set(Float($0)) }),
               in: 0...Double(boost ? RoutingManager.maxBoost : 1))
            .controlSize(.small)
            // While dragged, a slider draws its knob where it thinks it is, which could differ from the volume the
            // bar and the mark show. With boost on BoostMouse handles the mouse, so all three always agree.
            .allowsHitTesting(!boost)
            .overlay {
                if boost {
                    // Drawn over the bar: a slider has one colour, and giving it a tint also takes away its glass look.
                    GeometryReader { bar in
                        let middle = bar.size.width / 2
                        let knob = Self.knobInset + CGFloat(volume / RoutingManager.maxBoost) * (bar.size.width - 2 * Self.knobInset)
                        if volume > 1.001 {
                            let length = max(knob - Self.knobRadius - middle, 0)
                            Self.orange
                                .frame(width: length, height: 4)
                                .position(x: middle + length / 2, y: bar.size.height / 2)
                        }
                        // In front of the bar but behind the knob, so the knob's shape is cut out of it.
                        mark(in: bar.size)
                            .mask {
                                Path { path in
                                    path.addRect(CGRect(origin: .zero, size: bar.size).insetBy(dx: 0, dy: -8))
                                    path.addEllipse(in: CGRect(x: knob - Self.knobRadius, y: bar.size.height / 2 - Self.knobRadius,
                                                               width: 2 * Self.knobRadius, height: 2 * Self.knobRadius))
                                }
                                .fill(style: FillStyle(eoFill: true))
                            }
                    }
                    .allowsHitTesting(false)
                }
            }
            .background {
                if boost {
                    GeometryReader { bar in mark(in: bar.size) } // the part seen through the glass knob
                }
            }
            .compositingGroup() // so a muted app's slider dims as one
            .overlay {
                if boost {
                    BoostMouse(volume: volume, set: set, isOverMark: $isOverMark)
                        .padding(.vertical, -3) // the knob is taller than the slider's frame
                }
            }
            .onChange(of: boost) { isOverMark = false }
    }

    private func mark(in size: CGSize) -> some View {
        let width: CGFloat = isOverMark ? 4 : 2
        let left = ((size.width - width) / 2 * displayScale).rounded() / displayScale // on whole pixels, so it's sharp
        let image = colorScheme == .dark ? (isOverMark ? Self.markDarkOver : Self.markDark)
                                         : (isOverMark ? Self.markLightOver : Self.markLight)
        return image
            .frame(width: width, height: isOverMark ? 16 : 12)
            .clipShape(Capsule())
            .position(x: left + width / 2, y: size.height / 2)
            .animation(.easeOut(duration: 0.12), value: isOverMark)
    }
}

/// Handles the mouse for a slider that goes to 200%.
private struct BoostMouse: NSViewRepresentable {
    let volume: Float
    let set: (Float) -> Void
    @Binding var isOverMark: Bool

    func makeNSView(context: Context) -> MouseView { MouseView() }

    func updateNSView(_ view: MouseView, context: Context) {
        view.volume = volume
        view.set = set
        view.hover = { isOverMark = $0 }
    }

    final class MouseView: NSView {
        var volume: Float = 1
        var set: (Float) -> Void = { _ in }
        var hover: (Bool) -> Void = { _ in }
        /// Where on the knob it was grabbed, so it doesn't jump to the pointer.
        private var grab: CGFloat = 0
        /// Set after a click that went to 100%: the pointer has to leave this spot before it drags the knob.
        private var holdX: CGFloat?
        private var isOverMark = false

        /// How close to 100% the knob clicks into place: about 6 pt to either side.
        private static let snap: Float = 0.06
        /// How close to the mark a click counts as on it, and how far a hand may shake during a click.
        private static let markReach: CGFloat = 6, shake: CGFloat = 4

        private var length: CGFloat { max(bounds.width - 2 * AppVolumeSlider.knobInset, 1) }
        private var knobX: CGFloat { AppVolumeSlider.knobInset + CGFloat(volume / RoutingManager.maxBoost) * length }
        private func x(_ event: NSEvent) -> CGFloat { convert(event.locationInWindow, from: nil).x }
        private func isOnKnob(_ x: CGFloat) -> Bool { abs(x - knobX) <= AppVolumeSlider.knobRadius }
        private func isOnMark(_ x: CGFloat) -> Bool { abs(x - bounds.midX) <= Self.markReach && !isOnKnob(x) }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            let x = x(event)
            grab = 0
            holdX = nil
            // Every second click, so clicking on after a double-click works too.
            if event.clickCount > 0, event.clickCount.isMultiple(of: 2) || isOnMark(x) {
                holdX = x
                change(to: 1)
            } else if isOnKnob(x) {
                grab = x - knobX
            } else {
                move(to: x)
            }
            updateHover(x)
        }

        override func mouseDragged(with event: NSEvent) {
            let x = x(event)
            if let holdX {
                guard abs(x - holdX) > Self.shake else { return }
                self.holdX = nil
            }
            move(to: x - grab)
        }

        override func mouseUp(with event: NSEvent) { updateHover(x(event)) }

        private func move(to x: CGFloat) {
            let value = Float(min(max((x - AppVolumeSlider.knobInset) / length, 0), 1)) * RoutingManager.maxBoost
            change(to: abs(value - 1) < Self.snap ? 1 : value)
        }

        private func change(to value: Float) {
            guard value != volume else { return }
            if value == 1 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            volume = value // the next event can come before SwiftUI's update
            set(value)
        }

        // MARK: Highlighting the mark

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self))
        }

        override func mouseEntered(with event: NSEvent) { updateHover(x(event)) }
        override func mouseMoved(with event: NSEvent) { updateHover(x(event)) }
        override func mouseExited(with event: NSEvent) { setHover(false) }

        private func updateHover(_ x: CGFloat) { setHover(bounds.minX...bounds.maxX ~= x && isOnMark(x)) }

        private func setHover(_ isOver: Bool) {
            guard isOver != isOverMark else { return }
            isOverMark = isOver
            hover(isOver)
        }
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
    /// The same corners as macOS 26's own menu bar menus (Wi-Fi, Battery), measured from screenshots.
    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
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

/// A few words in a colour that glass can't change: see `Image.swatch`.
private struct SolidText: View {
    let text: String
    let color: NSColor

    var body: some View {
        let label = Text(text).font(.system(size: 11, weight: .semibold))
        label.hidden().overlay { Image.swatch(color).mask { label } }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }
}

/// Orange that stays readable: Apple's is too pale for small text on a light menu.
private func noticeColor(_ scheme: ColorScheme) -> NSColor {
    scheme == .dark ? .systemOrange : NSColor(srgbRed: 0.76, green: 0.34, blue: 0, alpha: 1)
}

/// A line that something needs attention, in an orange that glass can't change. Wraps if it has to.
private struct Notice: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    init(_ text: String) { self.text = text }

    var body: some View {
        let label = Text(text).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        label.hidden().overlay { Image.swatch(noticeColor(scheme)).mask { label } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }
}

/// Before a notice, and next to the title of a closed section that has one.
private struct WarningSign: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let sign = Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10, weight: .medium))
        sign.hidden().overlay { Image.swatch(noticeColor(scheme)).mask { sign } }
    }
}

/// On the icon of an app that's being limited.
private struct WarningDot: View {
    var size: CGFloat = 8
    var body: some View {
        Image.swatch(.systemOrange).frame(width: size, height: size).clipShape(Circle()).accessibilityLabel(L("Limiting"))
    }
}

private extension LevelWarnings {
    func limiting(_ bundleID: String) -> String? {
        limited[bundleID].map { L("Limiting: peaks turned down by up to %@ dB", Self.text($0)) }
    }
    func over(on uid: String) -> SectionHeader.Warning? {
        overs[uid].map { .init(text: L("Over"), color: .systemRed,
                               help: L("Crossfeed or EQ pushes peaks up to %@ dB past full scale. To prevent it, turn on Headroom in Settings › Effects.", Self.text($0))) }
    }
}

/// Section title that collapses its section, like Control Center's disclosure rows.
/// When collapsed it can show a short summary (e.g. the device in use).
private struct SectionHeader: View {
    /// A word next to the title, also while the section is closed.
    struct Warning { let text: String, color: NSColor, help: String }

    let title: String
    @Binding var isExpanded: Bool
    var warning: Warning?
    /// What a notice inside the section says. A sign stands for it while the section is closed.
    var sign: String? = nil
    var summary: String? = nil
    /// Optional small control shown before the chevron (e.g. Apps' "Sync all").
    var accessory: AnyView? = nil
    /// Optional custom summary for the collapsed state (e.g. Apps' row of playing-app icons).
    var summaryView: AnyView? = nil
    @State private var hovering = false
    init(_ title: String, isExpanded: Binding<Bool>, warning: Warning? = nil, sign: String? = nil, summary: String? = nil, accessory: AnyView? = nil,
         summaryView: AnyView? = nil) {
        self.title = title; _isExpanded = isExpanded; self.warning = warning; self.sign = sign; self.summary = summary; self.accessory = accessory
        self.summaryView = summaryView
    }
    var body: some View {
        // The accessory sits between the title and the chevron, so chevrons line up in every section.
        HStack(spacing: 6) {
            toggleButton {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    if let warning { SolidText(text: warning.text, color: warning.color).help(warning.help) }
                    else if !isExpanded, let sign { WarningSign().help(sign).accessibilityElement().accessibilityLabel(sign) }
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

/// The Bluetooth mark with a line through it, for kept devices that aren't connected.
/// One shape, so the line and the mark get exactly the same shade on glass.
private struct BluetoothOffGlyph: Shape {
    func path(in r: CGRect) -> Path {
        var p = BluetoothGlyph().path(in: CGRect(x: r.midX - 3.5, y: r.midY - 5.5, width: 7, height: 11))
        p.move(to: CGPoint(x: r.minX + 1, y: r.minY + 1))
        p.addLine(to: CGPoint(x: r.maxX - 1, y: r.maxY - 1))
        return p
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
