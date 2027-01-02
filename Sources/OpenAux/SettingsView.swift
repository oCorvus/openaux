import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The Settings window: a normal macOS one with General, Devices, Effects, Advanced and About in its toolbar. It opens
/// from the gear in the menu and holds everything that isn't needed day to day, so the menu stays short.
final class SettingsWindow: NSObject {
    static let shared = SettingsWindow()

    enum Tab: Int, CaseIterable {
        case general, devices, effects, advanced, about
        var title: String {
            switch self {
            case .general: return L("General")
            case .devices: return L("Devices")
            case .effects: return L("Effects")
            case .advanced: return L("Advanced")
            case .about: return L("About")
            }
        }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .devices: return "headphones"
            case .effects: return "waveform"
            case .advanced: return "slider.horizontal.3"
            case .about: return "info.circle"
            }
        }
    }

    /// Called just before the window appears, so the menu can close.
    var willShow: (() -> Void)?
    private var window: NSWindow?
    private let tabs = SettingsTabs()

    /// Opens on `tab`, or where it was left. `whatsNew` also opens the notes in About.
    @MainActor
    func show(_ tab: Tab? = nil, whatsNew: Bool = false) {
        if whatsNew || window?.isVisible != true { WhatsNew.shared.isShown = whatsNew }
        willShow?()
        LoginItem.shared.refresh()
        BatteryMonitor.shared.refresh()
        if window == nil {
            let w = SettingsPanelWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable]
            w.toolbarStyle = .preference
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window = w
            tabs.fit(animated: false)
            w.center()
        }
        if let tab { tabs.selectedTabViewItemIndex = tab.rawValue }
        if Demo.isShot {
            window?.level = Demo.level
            window?.orderFrontRegardless()
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    var nsWindow: NSWindow? { window }
}

/// OpenAux has no menu bar menus of its own, so the usual Command-W and Esc are handled here.
private final class SettingsPanelWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

/// AppKit's own Settings tabs. The window follows the height of the tab in front, keeping its top edge in place.
private final class SettingsTabs: NSTabViewController {
    private var heights: [Int: CGFloat] = [:]

    override func viewDidLoad() {
        super.viewDidLoad()
        tabStyle = .toolbar
        transitionOptions = []
        for tab in SettingsWindow.Tab.allCases {
            let page = SettingsPage(tab: tab) { [weak self] height in
                guard let self, self.heights[tab.rawValue] != height else { return }
                self.heights[tab.rawValue] = height
                DispatchQueue.main.async { if self.selectedTabViewItemIndex == tab.rawValue { self.fit(animated: false) } }
            }
            let controller = NSHostingController(rootView: page)
            controller.sizingOptions = []
            controller.title = tab.title // becomes the window's title
            let item = NSTabViewItem(viewController: controller)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            addTabViewItem(item)
        }
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        fit(animated: view.window?.isVisible == true)
    }

    func fit(animated: Bool) {
        guard let window = view.window, tabViewItems.indices.contains(selectedTabViewItemIndex),
              let page = tabViewItems[selectedTabViewItemIndex].viewController?.view else { return }
        // Before its first layout a page hasn't reported its height yet, so ask.
        let height = heights[selectedTabViewItemIndex] ?? page.fittingSize.height
        guard height > 0 else { return }
        let size = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: SettingsPage.width, height: height)).size
        var frame = window.frame
        guard abs(frame.height - size.height) > 0.5 || abs(frame.width - size.width) > 0.5 else { return }
        frame.origin.y += frame.height - size.height
        frame.size = size
        window.setFrame(frame, display: true, animate: animated)
    }
}

private struct SettingsPage: View {
    static let width: CGFloat = 440
    let tab: SettingsWindow.Tab
    let heightChanged: (CGFloat) -> Void

    var body: some View {
        // Long device lists scroll instead of making the window taller than a small screen.
        HeightLimit(max: 560) {
            Form {
                switch tab {
                case .general: GeneralSettings()
                case .devices: DeviceSettings(audio: .shared)
                case .effects: EffectSettings(audio: .shared)
                case .advanced: AdvancedSettings()
                case .about: AboutSettings()
                }
            }
            .formStyle(.grouped)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: Self.width)
        .background {
            GeometryReader { page in
                Color.clear.onChange(of: page.size.height, initial: true) { heightChanged(page.size.height) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct GeneralSettings: View {
    @ObservedObject private var audio = AudioManager.shared
    @ObservedObject private var routing = RoutingManager.shared
    @ObservedObject private var meter = LevelMeter.shared
    @ObservedObject private var login = LoginItem.shared

    var body: some View {
        Section {
            SettingSwitch(L("Open at login"), isOn: Binding(get: { login.isOn }, set: { login.set($0) }))
                .help(L("Start %1$@ automatically when you log in. Works best with %1$@ in your Applications folder.", AppInfo.name))
        }
        Section(L("Volume")) {
            SettingSwitch(L("Allow volume boost"), note: L("App sliders can go up to 200%."), guide: .boost, isOn: $routing.allowBoost)
                .help(L("Let app sliders go up to 200%. Off keeps them at 100% or below, so nothing gets boosted by accident."))
            SettingSwitch(L("Level meter"), note: L("Shows how loud the sound is, under the volume slider."), guide: .levelMeter, isOn: $meter.isShown)
        }
        Section(L("Troubleshooting")) {
            SettingRow(L("Reset Audio"), note: L("Use this when nothing plays on the right device.")) {
                Button(audio.isResetting ? L("Restarting audio…") : L("Reset…")) { audio.resetAudio() }
                    .disabled(audio.isResetting)
                    .help(L("Restarts macOS's audio service. Use this when nothing plays even though the right device is selected."))
            }
            SettingRow(L("Mac sound settings")) {
                Button(L("Open")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }
}

private struct DeviceSettings: View {
    @ObservedObject var audio: AudioManager
    @ObservedObject private var battery = BatteryMonitor.shared // knows the paired devices

    var body: some View {
        let choices = audio.pinChoices
        Section {
            SettingSwitch(L("Keep my chosen devices"), note: L("Use the highest-ranked output that's connected."),
                          isOn: $audio.keepChosenOutput)
                .help(L("Use your highest-ranked output that's connected, and keep the input you picked, whenever devices connect or macOS changes them."))
            if audio.keepChosenOutput, audio.priorityUIDs.count > 1 {
                PriorityList(audio: audio)
            }
        }
        if !choices.isEmpty {
            Section {
                ForEach(choices) { device in
                    SettingSwitch(device.name, isOn: Binding(get: { audio.isPinned(device.address) },
                                                             set: { audio.setPinned(device, $0) }))
                }
            } header: {
                Text(L("Keep in list when disconnected"))
                    .help(L("Click a disconnected device in the list to bring it over to this Mac, for example from your phone."))
            }
        }
        Section(L("Device list")) {
            SettingSwitch(L("Hide virtual devices"), note: L("Software outputs like BlackHole and Teams Audio."),
                          isOn: $audio.hideVirtualDevices)
        }
    }
}

/// What can change the sound itself. The switches only add controls to the menu; those change the sound.
/// What belongs to crossfeed and EQ is hidden while its switch is off, and kept.
private struct EffectSettings: View {
    @ObservedObject var audio: AudioManager
    @ObservedObject private var effects = DeviceEffects.shared
    /// What went wrong with the last import, and for which device.
    @State private var problem: (uid: String, text: String)?
    @State private var renaming: (uid: String, id: UUID)?
    @State private var newName = ""
    @State private var showsGuide = false

    private struct Output: Identifiable { let id, name: String }

    /// The outputs in the menu, then others that have profiles, for example headphones that aren't connected.
    private var outputs: [Output] {
        let shown = audio.visibleDevices.map { Output(id: $0.uid, name: $0.name) }
        let others = effects.settings.filter { uid, setting in !setting.profiles.isEmpty && !shown.contains { $0.id == uid } }
            .map { uid, setting in Output(id: uid, name: audio.devices.first { $0.uid == uid }?.name ?? setting.name) }
        return shown + others.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Section {
            SettingSwitch(L("Mono"), note: L("Adds a Mono button to the menu."), guide: .mono, isOn: $effects.showsMono)
        }
        CrossfeedSettings(effects: effects)
            // So the new controls already show when the menu is opened next.
            .onChange(of: effects.showsCrossfeed) { if effects.showsCrossfeed { UserDefaults.standard.set(true, forKey: "section.effects") } }
            .onChange(of: effects.showsEQ) { if effects.showsEQ { UserDefaults.standard.set(true, forKey: "section.effects") } }
        Section(L("EQ")) {
            SettingSwitch(L("EQ"), note: L("Adds an arrow beside the output in use, once you've imported an EQ for it. Click it to show or hide EQ."), guide: .eq, isOn: $effects.showsEQ)
            if effects.showsEQ {
                LabeledContent {
                    HelpLink { showsGuide = true }
                        .controlSize(.small)
                        .accessibilityLabel(L("How to get an EQ"))
                        .popover(isPresented: $showsGuide, arrowEdge: .trailing) { EQGuide() }
                } label: {
                    Text(L("Need an EQ for your headphones?"))
                    Text(LocalizedStringKey(L("We like %@. Files from other places work too.", EQGuide.link)))
                }
                ForEach(outputs) { output in
                    importRow(output)
                    ForEach(effects.profiles(for: output.id)) { row($0, uid: output.id) }
                }
            }
        }
        .alert(L("Rename profile"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(L("Name"), text: $newName)
            Button(L("Rename")) { if let renaming { effects.rename(renaming.id, uid: renaming.uid, to: newName) } }
            Button(L("Cancel"), role: .cancel) {}
        }
        Section(L("Level")) {
            SettingSwitch(L("Headroom for crossfeed and EQ"), note: L("Plays at least 3 dB quieter while either is on, so they can't cause overs."),
                          guide: .headroom, isOn: $effects.hasHeadroom)
        }
    }

    private func importRow(_ output: Output) -> some View {
        LabeledContent {
            Button(L("Import…")) { importFiles(for: output) }
                .help(L("Import a ParametricEQ.txt file, the format of Equalizer APO."))
        } label: {
            Text(output.name).lineLimit(1).truncationMode(.middle)
            if let problem, problem.uid == output.id {
                Text(problem.text).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else if effects.profiles(for: output.id).isEmpty {
                Text(L("No profile"))
            }
        }
    }

    private func row(_ saved: DeviceEffects.SavedProfile, uid: String) -> some View {
        let isChosen = effects.chosenID(for: uid) == saved.id
        return HStack(spacing: 8) {
            Button { effects.choose(saved.id, uid: uid) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor).opacity(isChosen ? 1 : 0)
                    Text(saved.profile.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            Menu {
                Button(L("Rename…")) { newName = saved.profile.name; renaming = (uid, saved.id) }
                Button(L("Remove"), role: .destructive) { effects.remove(saved.id, uid: uid) }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(L("Options for %@", saved.profile.name))
        }
    }

    private func importFiles(for output: Output) {
        ProfileImport.choose(over: SettingsWindow.shared.nsWindow) { profiles, error in
            var error = error
            if !profiles.isEmpty {
                do { try effects.add(profiles, uid: output.id, name: output.name) } catch let failure { error = error ?? failure }
            }
            problem = error.map { (output.id, $0.localizedDescription) }
        }
    }
}

/// Extras most people don't need, mainly for recording.
private struct AdvancedSettings: View {
    @ObservedObject private var routing = RoutingManager.shared

    var body: some View {
        Section(L("Recording")) {
            SettingSwitch(L("Bypass DAW"), note: L("Adds a button that lets your DAW skip %@ while you record, for low latency.", AppInfo.name), guide: .bypass, isOn: $routing.showsBypass)
        }
        ExcludedApps(routing: routing) // its guide says Bypass DAW is above
        Section(L("Delay")) {
            SettingRow(L("Buffer size"), note: L("Larger buffers prevent clicks on a busy Mac, but add delay.")) {
                HStack(spacing: 8) {
                    GuideButton(guide: .bufferSize)
                    Picker(L("Buffer size"), selection: $routing.bufferSize) {
                        ForEach(BufferSize.allCases) { Text($0.name).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            SettingRow(L("Sound passing through %@", AppInfo.name), note: L("When it happens, and what it changes.")) { GuideButton(guide: .passingThrough) }
        }
    }
}

/// Apps that skip OpenAux, always or together with the DAW.
private struct ExcludedApps: View {
    @ObservedObject var routing: RoutingManager
    /// Asked first, because the app would move to the speakers.
    @State private var question: Question?

    private struct Question { let id: String, when: SkipRules.When, move: RoutingManager.SpeakerMove }
    private struct Entry: Identifiable { let id, name: String, when: SkipRules.When }

    private var entries: [Entry] {
        routing.skipping.apps.map { Entry(id: $0.key, name: Self.name(of: $0.key), when: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Section(L("Excluded apps")) {
            SettingRow(L("Apps that skip %@", AppInfo.name), note: L("Their volume, output, EQ, crossfeed and Mono are left alone.")) { GuideButton(guide: .excluded) }
            ForEach(entries) { row($0) }
            HStack {
                Spacer()
                addMenu
            }
        }
        .alert(question.map { L("%@ will play from the speakers", Self.name(of: $0.id)) } ?? "",
               isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { asked in
            Button(L("Exclude Anyway")) { routing.setExcluded(asked.id, asked.when) }
            Button(L("Cancel"), role: .cancel) {}
        } message: { Text($0.move.text) }
    }

    private func row(_ entry: Entry) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: Self.icon(of: entry.id, size: 20))
            Text(entry.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Menu(Self.title(entry.when)) {
                choice(.always, entry)
                // The button bypasses a DAW anyway, and does nothing while it isn't in the menu.
                if entry.when == .withBypass || (routing.showsBypass && !AudioApp.isDAW(entry.id)) { choice(.withBypass, entry) }
                Divider()
                Button(L("Remove from List")) { routing.setExcluded(entry.id, nil) }
            }
            .fixedSize()
            .accessibilityLabel(L("Options for %@", entry.name))
        }
    }

    private func choice(_ when: SkipRules.When, _ entry: Entry) -> some View {
        // A toggle, because macOS can leave a label's checkmark out of a menu.
        Toggle(Self.title(when), isOn: Binding(get: { entry.when == when }, set: { _ in if entry.when != when { exclude(entry.id, when) } }))
    }

    private var addMenu: some View {
        Menu(L("Add App…")) {
            let open = routing.apps.filter { routing.skipping.apps[$0.bundleID] == nil }
            if !open.isEmpty {
                Section(L("Open now")) {
                    ForEach(open) { app in
                        Button { exclude(app.bundleID, .always) } label: {
                            Label { Text(app.name) } icon: { Image(nsImage: Self.icon(of: app.bundleID, size: 16)) }
                                .labelStyle(.titleAndIcon)
                        }
                    }
                }
            }
            Button(L("Choose from Applications…")) { chooseFile() }
        }
        .fixedSize()
    }

    private func exclude(_ id: String, _ when: SkipRules.When) {
        if let move = routing.speakerMove(excluding: id, when) { question = Question(id: id, when: when, move: move) } else {
            routing.setExcluded(id, when)
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier, id != AppInfo.bundleID,
                  routing.skipping.apps[id] == nil else { return }
            exclude(id, .always)
        }
        if let window = SettingsWindow.shared.nsWindow { panel.beginSheetModal(for: window, completionHandler: done) } else {
            panel.begin(completionHandler: done)
        }
    }

    private static func title(_ when: SkipRules.When) -> String {
        when == .always ? L("Always") : L("With Bypass DAW")
    }

    /// Also for apps that aren't open. One that was deleted shows its ID.
    private static func name(of id: String) -> String {
        if let app = RoutingManager.shared.apps.first(where: { $0.bundleID == id }) { return app.name }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// Menus draw an icon at its own size.
    private static func icon(of id: String, size: CGFloat) -> NSImage {
        let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path
        let icon = (path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .application)).copy() as! NSImage
        icon.size = NSSize(width: size, height: size)
        return icon
    }
}

/// Crossfeed's switch, and while it's on, the built-in strengths and the user's own. Which one a device uses is picked in the menu.
private struct CrossfeedSettings: View {
    @ObservedObject var effects: DeviceEffects

    var body: some View {
        Section(L("Crossfeed")) {
            LabeledContent {
                HStack(spacing: 8) {
                    GuideButton(guide: .crossfeed)
                    Toggle(L("Crossfeed"), isOn: $effects.showsCrossfeed).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }
            } label: {
                HStack(spacing: 6) { Text(L("Crossfeed")); CrossfeedIcon().accessibilityHidden(true) } // so its icon in the menu is known
                Text(L("Adds an arrow beside your headphones in the menu, while they're in use. Click it to show or hide crossfeed."))
            }
            if effects.showsCrossfeed {
                ForEach(CrossfeedPreset.builtIn) { row($0) }
                ForEach(effects.ownCrossfeeds) { preset in
                    HStack(spacing: 8) {
                        row(preset)
                        Menu {
                            Button(L("Edit…")) { effects.editCrossfeed(preset) }
                            Button(L("Remove"), role: .destructive) { effects.removeCrossfeed(preset.id) }
                        } label: {
                            Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(L("Options for %@", preset.name))
                    }
                }
                HStack {
                    Spacer()
                    Button(L("Add Your Own…")) { effects.editCrossfeed() }
                }
            }
        }
        // Closing it in any way ends the preview.
        .sheet(isPresented: Binding(get: { effects.draft != nil }, set: { if !$0 { effects.cancelDraft() } })) {
            if let draft = effects.draft { CrossfeedEditor(effects: effects, draft: draft) }
        }
    }

    private func row(_ preset: CrossfeedPreset) -> some View {
        HStack(spacing: 8) {
            Text(preset.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(preset.numbers).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Makes or changes a crossfeed, with two sliders and what each ear gets.
private struct CrossfeedEditor: View {
    @ObservedObject var effects: DeviceEffects
    let draft: CrossfeedDraft
    @State private var name: String

    init(effects: DeviceEffects, draft: CrossfeedDraft) {
        self.effects = effects; self.draft = draft
        _name = State(initialValue: draft.preset.name)
    }

    private var crossfeed: Crossfeed { draft.preset.crossfeed }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section(L("Your own crossfeed")) {
                    TextField(L("Name"), text: $name)
                    slider(L("Cutoff"), L("%@ Hz", CrossfeedPreset.number(crossfeed.cutoff)), cutoff,
                           L("Sound above this crosses over less and less, 6 dB per octave."))
                    slider(L("Level"), L("%@ dB", CrossfeedPreset.number(crossfeed.level)), level,
                           L("How much quieter the crossed sound is than the direct sound, in the bass. Drag right for stronger."))
                }
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        CrossfeedGraph(crossfeed: crossfeed).frame(height: 140)
                        HStack(spacing: 14) { key(.accentColor, L("Same ear")); key(.orange, L("Other ear")) }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(L("Cancel"), role: .cancel) { effects.cancelDraft() }.keyboardShortcut(.cancelAction)
                Button(L("Save")) { effects.saveDraft(name: name) }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .frame(width: 420)
    }

    /// What to expect to hear, or why there's nothing.
    private var note: String {
        guard let uid = draft.uid, AudioManager.shared.defaultDevice?.uid == uid else { return L("Switch to headphones to hear it.") }
        if let problem = effects.problems[uid] { return problem }
        if effects.showsMono, effects.settings[uid]?.isMono == true { return L("Turn off Mono to hear it.") }
        return L("You hear changes as you drag.")
    }

    /// Even steps for the ear, so by octaves, to the nearest 10 Hz.
    private var cutoff: Binding<Double> {
        let low = Crossfeed.cutoffs.lowerBound, span = log(Crossfeed.cutoffs.upperBound / low)
        return Binding(get: { log(crossfeed.cutoff / low) / span },
                       set: { effects.setDraft(Crossfeed(cutoff: (low * exp($0 * span) / 10).rounded() * 10, level: crossfeed.level)) })
    }
    /// Stronger to the right, so the dB go down.
    private var level: Binding<Double> {
        let low = Crossfeed.levels.lowerBound, high = Crossfeed.levels.upperBound
        return Binding(get: { (high - crossfeed.level) / (high - low) },
                       set: { effects.setDraft(Crossfeed(cutoff: crossfeed.cutoff, level: ((high - $0 * (high - low)) * 2).rounded() / 2)) })
    }

    private func slider(_ title: String, _ value: String, _ position: Binding<Double>, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title); Spacer(); Text(value).monospacedDigit() }
            Slider(value: position).labelsHidden().accessibilityLabel(title).accessibilityValue(value)
            Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 12, height: 3)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// What a sound on one side becomes in each ear, 20 Hz to 20 kHz, 0 to -30 dB.
private struct CrossfeedGraph: View {
    let crossfeed: Crossfeed

    var body: some View {
        Canvas { context, size in
            let left = 30.0, right = size.width - 4, top = 6.0, bottom = size.height - 18
            func x(_ hz: Double) -> Double { left + (right - left) * log(hz / 20) / log(1000) }
            func y(_ db: Double) -> Double { top + (bottom - top) * -db / 30 }
            func label(_ text: String, _ point: CGPoint, _ anchor: UnitPoint) {
                context.draw(Text(verbatim: text).font(.system(size: 10)).foregroundStyle(.secondary), at: point, anchor: anchor)
            }
            func line(_ from: CGPoint, _ to: CGPoint) -> Path { Path { $0.move(to: from); $0.addLine(to: to) } }
            for db in [0.0, -10, -20, -30] {
                context.stroke(line(CGPoint(x: left, y: y(db)), CGPoint(x: right, y: y(db))), with: .color(.primary.opacity(0.12)))
                label("\(Int(db))", CGPoint(x: left - 6, y: y(db)), .trailing)
            }
            for (hz, text) in [(100.0, "100"), (1000, "1k"), (10_000, "10k")] {
                context.stroke(line(CGPoint(x: x(hz), y: top), CGPoint(x: x(hz), y: bottom)), with: .color(.primary.opacity(0.08)))
                label(text, CGPoint(x: x(hz), y: size.height), .bottom)
            }
            label("Hz", CGPoint(x: right, y: size.height), .bottomTrailing)
            label("dB", CGPoint(x: left - 6, y: size.height), .bottomTrailing)
            context.stroke(line(CGPoint(x: x(crossfeed.cutoff), y: top), CGPoint(x: x(crossfeed.cutoff), y: bottom)),
                           with: .color(.primary.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            var same = Path(), other = Path()
            for i in 0...160 {
                let hz = 20 * pow(1000, Double(i) / 160), level = crossfeed.response(at: hz)
                let a = CGPoint(x: x(hz), y: y(level.same)), b = CGPoint(x: x(hz), y: y(level.other))
                if i == 0 { same.move(to: a); other.move(to: b) } else {
                    same.addLine(to: a)
                    if level.other > -30 { other.addLine(to: b) }
                }
            }
            context.stroke(same, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            context.stroke(other, with: .color(.orange), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

/// What a ? button opens: a title and a few short paragraphs, each starting with a few words in bold.
private struct Guide: View {
    let title: String
    let points: [String]
    let footer: String?
    init(_ title: String, _ points: [String], footer: String? = nil) { self.title = title; self.points = points; self.footer = footer }

    /// A long guide scrolls on a small screen.
    private static var maxHeight: CGFloat { ((SettingsWindow.shared.nsWindow?.screen ?? NSScreen.main)?.visibleFrame.height ?? 800) - 40 }

    var body: some View {
        HeightLimit(max: Self.maxHeight) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(title).font(.headline)
                    ForEach(points, id: \.self) { Text(LocalizedStringKey($0)) }
                    if let footer { Text(footer).font(.callout).foregroundStyle(.secondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 320, alignment: .leading)
                .padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: 352)
        // The row's button side would otherwise make this grey and align it right.
        .multilineTextAlignment(.leading)
        .foregroundStyle(Color.primary)
    }
}

/// A ? button that opens a guide. Exactly what a setting does to the sound, for people who won't use one they can't explain.
private struct GuideButton: View {
    let guide: Guide
    @State private var isShown = false

    var body: some View {
        HelpLink { isShown = true }
            .controlSize(.small)
            .accessibilityLabel(guide.title)
            .popover(isPresented: $isShown, arrowEdge: .trailing) { guide }
    }
}

private extension BufferSize {
    /// The guide below gives each size's samples and its delay, measured at 48 kHz.
    var name: String {
        switch self {
        case .standard: return L("Standard")
        case .large: return L("Large")
        case .largest: return L("Maximum")
        }
    }
}

private extension Guide {
    static var passingThrough: Guide {
        Guide(L("How sound passes through %@", AppInfo.name), [
            L("**When.** %@ leaves an app's sound alone until you choose an output for it, change its volume, mute it, or turn on Mono, crossfeed or EQ for its device.", AppInfo.name),
            L("**Delay (latency).** It arrives a little later: see **Buffer size** for the numbers. Using several of these at once doesn't add to it."),
            L("**Channels.** An app you send or adjust plays in stereo, on outputs 1 and 2."),
            L("**Level.** At 100%%, with Mono, crossfeed and EQ off, %@ doesn't change the level. If two devices run on different clocks or sample rates, it resamples the sound to keep them together.", AppInfo.name),
            L("**Recordings and exports.** They stay the same. Only what you hear changes."),
            L("**Afterward.** When you undo a change, sound can keep passing through for a while, to avoid a gap. The user manual explains when it stops."),
        ])
    }
    static var boost: Guide {
        Guide(L("What volume boost does"), [
            L("**The boost.** App sliders can go up to 200%, which is +6 dB. This switch changes nothing by itself. It only unlocks the upper half of the sliders."),
            L("**The limiter is there only to prevent overs.** Above 100%, it turns the app down at moments when a peak would pass -0.3 dBFS. If no peak would, you get the boost and nothing else."),
            L("**How it works.** Look-ahead is 1.5 ms and release is about 0.1 seconds. Left and right are linked, so both turn down together and the stereo image stays put. It measures sample peaks, not true peaks."),
            L("**You can see it.** While an app is being limited, the menu bar icon turns orange, **Limiting** appears next to Apps, and the app's icon gets an orange dot. Hold the pointer over that icon to see by how many dB. The warning stays for 2 seconds after the last peak."),
            L("**At 100%% or below, it never limits.** An app you've never boosted skips it completely. After a boost, its 1.5 ms delay stays until the app's sound stops passing through %@.", AppInfo.name),
            L("**Each app has its own limiter.** Several loud apps together can still add up to an over. macOS adds them together, with or without %@.", AppInfo.name),
        ])
    }
    static var levelMeter: Guide {
        Guide(L("What the level meter shows"), [
            L("**Level.** How loud your Mac's sound is before the volume, so it doesn't move with the volume slider. App volumes, Mono, crossfeed, EQ and headroom are included. 0 dB is digital full scale."),
            L("**Bars and marks.** Left is on top, right below. Both turn yellow above -2 dB and red above 0 dB. The thin marks hold the highest peak for 2 seconds, and the number is the higher of the two. The faint line is 0 dB."),
            L("**Red means an over.** Above 0 dB, the sound can distort, and turning the volume down may not undo that. Several loud apps at once, EQ or crossfeed can cause it."),
            L("**The menu bar icon is less strict.** It turns red only when crossfeed or EQ pushes sound 0.5 dB or more over. Smaller overs are common in loud music and very short, so the icon would nearly always be red. Those only show in the menu, under the output in use. That's why the meter can be red while the icon isn't."),
            L("**What it measures.** Everything playing on the Mac's output, as sample peaks, not true peaks. Between samples, the real signal can be slightly higher."),
            L("**It doesn't change the sound.** It listens to a copy, only while the menu is open, and adds no delay. Nothing is recorded."),
        ])
    }
    static var mono: Guide {
        Guide(L("What Mono does"), [
            L("**What it does.** Adds left and right together, turns the sum down 6 dB and plays it on both sides: (L + R) ÷ 2. Centered sound, such as a lead vocal, keeps its level."),
            L("**Why the sum is turned down.** Centered sound is the same on both sides, so adding them makes it 6 dB louder. Turning the sum down 6 dB puts it back. It also means Mono can't cause overs."),
            L("**What gets quieter.** Sound on only one side plays on both, 6 dB lower on each. Wide sound, such as stereo reverb, drops by about 3 dB. Sound with opposite polarity on the two sides cancels out, which is what a mono check helps you find."),
            L("**Meanwhile.** Crossfeed pauses while Mono is on."),
        ])
    }
    /// Exactly what crossfeed does to the sound, for people who won't use a setting they can't explain.
    static var crossfeed: Guide {
        Guide(L("What crossfeed does"), [
            L("**Why.** With speakers, each ear hears both sides. With headphones, each ear hears only its own. Crossfeed puts some of each side back into the other ear."),
            L("**What crosses over.** Mostly sound below the cutoff. Above it, sound fades by 6 dB per octave. With the three built-in strengths, bass arrives about a quarter of a millisecond late, similar to a speaker. The delay is shorter for higher sounds, and with a higher cutoff."),
            L("**The numbers.** 700 Hz, 4.5 dB means: the cutoff is 700 Hz, and in the bass the crossed sound is 4.5 dB quieter than the direct sound. A lower dB number is stronger."),
            L("**What else changes.** With the three built-in strengths, sound in the center loses 1 to 2 dB of treble. Sound on one side loses 2.5 to 4 dB of bass in that ear, and the other ear gains some. No reverb or room sound is added."),
            L("**Peaks.** Steady sound never gets louder, but peaks can: by up to 2.7 dB with Strong, in the worst case. Headroom makes room for that."),
            L("**Use only one.** Turn off crossfeed on your DAC or headphone amp, and Spatialize Stereo in Control Center."),
        ], footer: L("This is Bauer's method (bs2b). Light is close to Jan Meier's crossfeed, Medium to Chu Moy's, and Strong to speakers 30° to each side, 3 meters away."))
    }
    static var eq: Guide {
        Guide(L("What EQ does"), [
            L("**What it does.** Applies the filters in your file to left and right equally: peaks, low shelves and high shelves. Nothing else is added."),
            L("**Level.** %@ uses the file's preamp, or a lower one if the boosts need it. Headroom can turn it down further. So match the volume before you compare EQ on and off.", AppInfo.name),
            L("**Phase.** The filters shift phase where they change the level, as most EQs do. They aren't linear phase."),
            L("**Sample rate.** The filters are worked out for the device's current rate. Any filter at half that rate or above is skipped."),
        ])
    }
    static var bufferSize: Guide {
        Guide(L("What buffer size does"), [
            L("**What it does.** Sets how much sound %@ captures and plays at a time, like the buffer size in a DAW. If your Mac is too busy to fill a buffer in time, you hear a click or a short gap. Larger buffers give it more time.", AppInfo.name),
            L("**Delay.** Standard (256 samples) adds about 22 ms, Large (512) 42 ms and Maximum (1024) 82 ms, measured at 48 kHz on a Mac's built-in speakers. For comparison, sound takes roughly 27 ms to reach those speakers without %@.", AppInfo.name),
            L("**When to change it.** Only if you hear clicks that stop when you set the app to **Set by the app**. Try Large first, then Maximum."),
            L("**What it can't fix.** Clicks that start in the DAW itself. If your DAW shows a CPU or buffer warning, raise the buffer there instead."),
        ])
    }
    static var bypass: Guide {
        Guide(L("What Bypass DAW does"), [
            L("**What it does.** Adds a button to the menu. While it's on, your DAW's sound skips %@ completely, so %@ adds no delay. The DAW's own buffer and your interface still add theirs.", AppInfo.name, AppInfo.name),
            L("**Turn it on when** you hear yourself through the DAW while you record or play a software instrument, or when you edit sound to a video. Even a short delay throws off your timing there, and the DAW can't correct for this one."),
            L("**Leave it off when** you mix or listen back, and want the output, EQ, crossfeed or Mono you chose in %@.", AppInfo.name),
            L("**You don't need it if** the DAW is set to **Set by the app** at 100%%, with Mono, crossfeed and EQ off. It already skips %@ then.", AppInfo.name),
            L("**What changes.** Your DAW plays to the output chosen in its own settings. Its volume and mute in %@ don't apply, so it can get louder. If it would move to your speakers, %@ asks first.", AppInfo.name, AppInfo.name),
            L("**Switching.** Do it between takes, because you can hear a click or a short gap. It also turns off when you quit the DAW. Then your settings come back."),
        ])
    }
    static var excluded: Guide {
        Guide(L("What excluding an app does"), [
            L("**What it does.** The app skips %@, so it gets no added delay and none of your settings here. It plays on its own output and can sound louder.", AppInfo.name),
            L("**Add an app when** delay matters, as in a game, a video call, a software instrument or a video editor, or when you never want your EQ on it."),
            L("**You may not need it.** An app you haven't changed already skips %@, unless Mono, crossfeed or EQ is on for its device.", AppInfo.name),
            L("**For a DAW,** use Bypass DAW instead if you also mix. It's one click in the menu: on to record, off to mix."),
            L("**If your recording app isn't recognized,** turn on **Bypass DAW** above, add the app here and choose **With Bypass DAW**. The button then works for it too."),
        ])
    }
    static var headroom: Guide {
        Guide(L("What headroom does"), [
            L("**Why.** Crossfeed and EQ can push peaks past full scale, where they can clip. Even an EQ that only cuts can do it, because filters also shift phase."),
            L("**What it does.** While crossfeed or EQ is on, it turns the sound down by 3 dB. If your EQ could need more, %@ works out how much and uses that instead. It only changes the level: there's no limiter and no extra delay.", AppInfo.name),
            L("**Comparing.** When you turn crossfeed and EQ off, the full level comes back right away. So off sounds louder, which can make it seem better. Match the volume before you compare."),
            L("**With this switch off.** Crossfeed and EQ play at full level, and nothing catches the overs they cause. The menu tells you about every one, however small, and suggests turning headroom on. From 0.5 dB, the menu bar icon also turns red and **Over** appears next to Output."),
            L("**It also helps with** peaks between samples, which the level meter doesn't show. The lower level leaves some room for those too."),
            L("**What it can't prevent.** Overs from somewhere else, such as several loud apps at once, or resampling."),
        ])
    }
}

/// Where to get an EQ file and which kind to pick. The names in bold are the website's own, in English in every language.
private struct EQGuide: View {
    /// Not ours and not the only one, so only suggested: a free site with EQs made from headphone measurements.
    static let link = "[autoeq.app](https://autoeq.app)"
    private static let project = "[GitHub](https://github.com/jaakkopasanen/AutoEq)"

    private var steps: [String] {
        [L("On %@, pick your headphones at the top of the page.", Self.link),
         L("Under **Select equalizer app**, choose **EqualizerAPO ParametricEq**. For **Sample rate**, we recommend starting with 48000. If you work at a higher rate, such as 96 kHz, enter that instead (96000). Press Return."),
         L("Click the download arrow below the table. Then click **Import…** next to your headphones in this window and choose the file.")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("How to get an EQ")).font(.headline)
            Text(LocalizedStringKey(L("%1$@ can use **ParametricEQ.txt** files from any source. We recommend %2$@, a great free resource. To get an EQ there:", AppInfo.name, Self.link)))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 6, verticalSpacing: 8) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    GridRow {
                        Text(verbatim: "\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                        Text(LocalizedStringKey(step))
                    }
                }
            }
            Text(LocalizedStringKey(L("If you like autoeq.app, support it with a star on %1$@. It's a separate project, not part of %2$@. The user manual shows how to write your own EQ.", Self.project, AppInfo.name)))
                .font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 300, alignment: .leading)
        .padding(16)
        // The row's button side would otherwise make this grey and align it right.
        .multilineTextAlignment(.leading)
        .foregroundStyle(Color.primary)
    }
}

private struct AboutSettings: View {
    @ObservedObject private var updates = UpdateChecker.shared
    @ObservedObject private var whatsNew = WhatsNew.shared

    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppInfo.name).font(.title2.weight(.semibold))
                    Text(L("Version %@", AppInfo.version)).font(.callout).foregroundStyle(.secondary)
                    Text(L("Free and open source")).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        Section {
            SettingRow(L("Updates"), note: updateNote) { updateControl }
            // One set of notes at a time: the available update's, or else the installed version's.
            if updates.availableUpdate == nil, !whatsNew.notes.isEmpty {
                SettingRow(L("What's New")) {
                    Button(whatsNew.isShown ? L("Hide") : L("Show")) { whatsNew.isShown.toggle() }
                }
            }
            if whatsNew.isShown {
                ForEach(updates.availableUpdate?.notes ?? whatsNew.notes) { NotesView(notes: $0) }
            }
            SettingRow(L("User Manual")) {
                Button(L("Open")) {
                    if let url = Bundle.main.url(forResource: "\(AppInfo.name) User Manual", withExtension: "pdf") {
                        NSWorkspace.shared.open(url)
                    } else {
                        NSWorkspace.shared.open(AppInfo.repositoryURL.appendingPathComponent("blob/main/docs/manual/UserManual.pdf"))
                    }
                }
                .help(L("Opens the guide to every feature"))
            }
            SettingRow(L("%@ on GitHub", AppInfo.name)) {
                Button(L("Open")) { NSWorkspace.shared.open(AppInfo.repositoryURL) }
                    .help(AppInfo.repositoryURL.absoluteString)
            }
        }
        Section(L("Feedback")) {
            SettingRow(L("Report a problem or share an idea"), note: L("No account needed. Opens a short form in your browser.")) {
                Button(L("Open")) { NSWorkspace.shared.open(AppInfo.feedbackFormURL) }
                    .help(L("Fills in only this, and you can change it before sending: %@", AppInfo.versions))
            }
            SettingRow(L("Report a problem on GitHub"), note: L("Public, so others can help. Needs a GitHub account.")) {
                Button(L("Open")) { NSWorkspace.shared.open(AppInfo.newIssueURL) }
                    .help(L("Fills in only this, and you can change it before sending: %@", AppInfo.versions))
            }
        }
    }

    @ViewBuilder private var updateControl: some View {
        switch updates.state {
        case .available(_, let page):
            HStack {
                Button(L("What's New")) {
                    if updates.availableUpdate?.notes.isEmpty == false { whatsNew.isShown.toggle() } else { NSWorkspace.shared.open(page) }
                }
                Button(L("Install Update")) { updates.install() }
                    .buttonStyle(.borderedProminent)
                    .help(L("%@ closes and reopens by itself. Sound can pause for a moment.", AppInfo.name))
            }
        case .downloading(let done?):
            ProgressView(value: done).frame(width: 120)
        case .downloading, .installing:
            ProgressView().controlSize(.small)
        case .installFailed:
            Button(L("Download")) { NSWorkspace.shared.open(UpdateChecker.downloadPage) }
                .help(L("Opens the download page on GitHub"))
        default:
            Button(L("Check Now")) { updates.check() }
                .disabled(updates.state == .checking)
        }
    }

    private var updateNote: String {
        switch updates.state {
        case .checking: return L("Checking for Updates…")
        case .upToDate: return L("You're up to date.")
        case .available(let version, _): return L("Version %@ is available.", version)
        case .downloading: return L("Downloading the update…")
        case .installing: return L("Installing the update…")
        case .failed(let message), .installFailed(let message): return message
        case .idle: return L("Checked automatically once a day.")
        }
    }
}

/// One version's changes, as a row in the form.
private struct NotesView: View {
    let notes: ReleaseNotes

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Version %@", notes.version)).font(.subheadline).foregroundStyle(.secondary)
            ForEach(Array(notes.items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).fontWeight(.semibold)
                    Text(item.text).font(.callout).foregroundStyle(.secondary)
                    if let picture = item.picture { NotesPicture(name: picture) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }
}

/// A picture in the notes, by its name in WhatsNew.json. Drawn by the app, so it's sharp and follows Dark Mode.
private struct NotesPicture: View {
    let name: String

    var body: some View {
        if name == "menuBarIcon" {
            HStack(spacing: 48) {
                icon(silent: false, L("Sound on"))
                icon(silent: true, L("Muted"))
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
            .padding(.top, 6)
        }
    }

    private func icon(silent: Bool, _ label: String) -> some View {
        VStack(spacing: 6) {
            Image(nsImage: MenuBarIcon.image(down: silent ? 1 : 0, scale: 2.5)).foregroundStyle(.primary)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A setting's name with an optional line of explanation, and its control on the right.
private struct SettingRow<Control: View>: View {
    let title: String
    let note: String?
    @ViewBuilder let control: Control
    init(_ title: String, note: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title; self.note = note; self.control = control()
    }
    var body: some View {
        LabeledContent {
            control
        } label: {
            Text(title)
            if let note { Text(note) } // the form shows a second text smaller and grey
        }
    }
}

private struct SettingSwitch: View {
    let title: String
    let note: String?
    /// Behind a ? next to the switch.
    let guide: Guide?
    @Binding var isOn: Bool
    init(_ title: String, note: String? = nil, guide: Guide? = nil, isOn: Binding<Bool>) {
        self.title = title; self.note = note; self.guide = guide; _isOn = isOn
    }
    var body: some View {
        SettingRow(title, note: note) {
            HStack(spacing: 8) {
                if let guide { GuideButton(guide: guide) }
                Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            }
        }
    }
}

/// Output priority, most wanted first; drag to reorder. Picking a device in the menu moves it to the top.
/// Devices that aren't connected are dimmed.
private struct PriorityList: View {
    @ObservedObject var audio: AudioManager
    /// While dragging: the order so far, saved only when the row is dropped.
    @State private var dragged: Drag?

    private struct Drag { let uid: String; let grab: CGFloat; var y: CGFloat; var order: [String] }
    private static let rowHeight: CGFloat = 28
    private static let space = "priority"

    var body: some View {
        let order = dragged?.order ?? audio.priorityUIDs
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Output priority")).font(.subheadline).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(Array(order.enumerated()), id: \.element) { index, uid in
                    PriorityRow(index: index, count: order.count,
                                name: audio.knownNames[uid] ?? audio.devices.first { $0.uid == uid }?.name ?? L("Unknown device"),
                                connected: audio.isConnected(uid: uid),
                                isDragged: dragged?.uid == uid,
                                move: { audio.movePriority(uid, up: $0) },
                                remove: { audio.removeFromPriority(uid) })
                        .frame(height: Self.rowHeight)
                        .offset(y: dragged.flatMap { $0.uid == uid ? $0.y - $0.grab - CGFloat(index) * Self.rowHeight : nil } ?? 0)
                        .zIndex(dragged?.uid == uid ? 1 : 0)
                        .gesture(drag(uid, from: index))
                }
            }
            .coordinateSpace(.named(Self.space))
        }
    }

    private func drag(_ uid: String, from index: Int) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
            .onChanged { value in
                var now = dragged ?? Drag(uid: uid, grab: value.startLocation.y - CGFloat(index) * Self.rowHeight,
                                          y: value.location.y, order: audio.priorityUIDs)
                guard now.uid == uid, let from = now.order.firstIndex(of: uid) else { return }
                // Keeps the row inside the list.
                let bottom = CGFloat(now.order.count - 1) * Self.rowHeight
                now.y = min(max(value.location.y - now.grab, 0), bottom) + now.grab
                let to = Int(((now.y - now.grab) / Self.rowHeight).rounded())
                if to != from { now.order.insert(now.order.remove(at: from), at: to) }
                withAnimation(.easeOut(duration: 0.12)) { dragged = now }
            }
            .onEnded { _ in
                if let dragged { audio.setPriority(dragged.order) }
                withAnimation(.easeOut(duration: 0.12)) { dragged = nil }
            }
    }
}

private struct PriorityRow: View {
    let index: Int
    let count: Int
    let name: String
    let connected: Bool
    let isDragged: Bool
    let move: (Bool) -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Text("\(index + 1)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 16)
            Text(name).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(connected ? .primary : .secondary)
                .help(connected ? name : L("%@ (not connected)", name))
            Spacer(minLength: 4)
            if hovering, !isDragged {
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(L("Remove from the list"))
            }
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary).help(L("Drag to reorder"))
        }
        .padding(.trailing, 2)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(isDragged ? 0.12 : 0)).padding(.horizontal, -4))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L("Move up")) { move(true) }.disabled(index == 0)
            Button(L("Move down")) { move(false) }.disabled(index == count - 1)
            Button(L("Remove from the list"), action: remove)
        }
        // The same three without a mouse.
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: L("Move up")) { move(true) }
        .accessibilityAction(named: L("Move down")) { move(false) }
        .accessibilityAction(named: L("Remove from the list"), remove)
    }
}
