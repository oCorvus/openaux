import AppKit
import Combine
import SwiftUI

/// Our own menu bar item and panel. SwiftUI's MenuBarExtra draws a rectangular system background
/// we can't remove, so we host the menu in a borderless, transparent panel and draw the rounded
/// glass ourselves, the way Control Center looks on macOS 26.
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel: MenuPanel
    private let room = MenuRoom()
    private var clickMonitor: Any?
    private var shadowMonitor: Any?
    private var scrollMonitor: Any?
    private var cancellables: Set<AnyCancellable> = []

    override init() {
        let hosting = NSHostingView(rootView: MenuView(audio: AudioManager.shared, isPanel: true, room: room))
        panel = MenuPanel(contentRect: NSRect(origin: .zero, size: hosting.fittingSize))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear
        panel.contentView = hosting
        super.init()
        panel.onCancel = { [weak self] in self?.close() }
        SettingsWindow.shared.willShow = { [weak self] in self?.close() } // like choosing a menu item

        if let button = statusItem.button {
            if hasSessions {
                // macOS 27 and later: the system opens and closes the menu, and highlights the icon meanwhile.
                statusItem.setValue(self, forKey: "expandedInterfaceDelegate")
            } else {
                button.target = self
                button.action = #selector(toggle)
            }
            button.toolTip = L("%@: scroll to change volume", AppInfo.name)
        }
        // Scroll over the menu bar icon to change the volume.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let button = self.statusItem.button, event.window == button.window else { return event }
            let audio = AudioManager.shared
            guard audio.canSetVolume else { return nil }
            let delta = event.hasPreciseScrollingDeltas ? Float(event.scrollingDeltaY) * 0.002 : Float(event.scrollingDeltaY) * 0.02
            audio.setVolume(min(max(audio.shownVolume + (event.isDirectionInvertedFromDevice ? -delta : delta), 0), 1))
            return nil
        }
        let audio = AudioManager.shared
        audio.$volume.combineLatest(audio.$isMuted, audio.$canSetVolume)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] volume, muted, canSet in
                // Outputs without a volume control (HDMI, many interfaces) report 0 but aren't silent.
                self?.updateIcon(silent: muted || (canSet && volume == 0))
            }
            .store(in: &cancellables)
        LevelWarnings.shared.$kind.receive(on: DispatchQueue.main).sink { [weak self] kind in
            guard let self, kind != self.warning else { return }
            self.warning = kind
            if let faders = self.faders { self.showFaders(at: faders) }
        }
        .store(in: &cancellables)
    }

    // MARK: Icon

    private var warning: LevelWarnings.Kind?

    private var faders: CGFloat? // where they are now: 0 up, 1 down; nil before the first update
    private var fadersGoal: CGFloat?
    private var glide: Timer?

    /// Dimmed, with the faders down, when muted or at zero. They glide there, unless Reduce Motion is on.
    private func updateIcon(silent: Bool) {
        let goal: CGFloat = silent ? 1 : 0
        guard goal != fadersGoal else { return }
        fadersGoal = goal
        glide?.invalidate()
        guard let from = faders, from != goal, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            return showFaders(at: goal)
        }
        // Turned around halfway, they go back from where they are, in as much less time.
        let start = CACurrentMediaTime(), duration = 0.25 * abs(goal - from)
        let timer = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            let time = min((CACurrentMediaTime() - start) / duration, 1)
            if time == 1 { timer.invalidate() }
            self.showFaders(at: time == 1 ? goal : from + (goal - from) * time * time * (3 - 2 * time))
        }
        RunLoop.main.add(timer, forMode: .common) // also while a slider is dragged
        glide = timer
    }

    private func showFaders(at position: CGFloat) {
        faders = position
        statusItem.button?.image = MenuBarIcon.image(down: position, warning: fadersGoal == 1 ? nil : warning) // muted, there's nothing to hear
    }

    /// Space between the menu bar icon and the menu, the same as for macOS's own menus (Wi-Fi, Battery).
    static let menuBarGap: CGFloat = 4

    // MARK: Expanded interface session (macOS 27)
    // `highlight(true)` draws nothing on macOS 27. Its replacement is `NSStatusItem.expandedInterfaceDelegate`,
    // looked up at run time so older SDKs can still build the app. These are the delegate's two methods.

    private var hasSessions: Bool { statusItem.responds(to: NSSelectorFromString("setExpandedInterfaceDelegate:")) }

    @objc(statusItem:didBeginExpandedInterfaceSession:)
    func statusItem(_ statusItem: NSStatusItem, didBegin session: NSObject) {
        if !panel.isVisible { open() }
    }

    @objc(statusItemDidEndExpandedInterfaceSession:animated:)
    func statusItemDidEndSession(_ statusItem: NSStatusItem, animated: Bool) {
        hide()
    }

    @objc private func toggle() {
        panel.isVisible ? close() : open()
    }

    private func open() {
        guard let button = statusItem.button, let buttonWindow = button.window else { return }
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        AudioManager.shared.rereadVolume()
        // Never taller than this screen (above the Dock), with 6 pt left below.
        let height = buttonFrame.minY - screen.minY - Self.menuBarGap - 6
        if room.height != height { room.height = height }
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = panel.contentView?.fittingSize ?? panel.frame.size
        var x = buttonFrame.midX - size.width / 2
        // The visible panel sits inside its shadow margins, 6 pt from the screen edges.
        let margins = PanelBackground.margins
        x = min(max(x, screen.minX - margins.leading + 6), screen.maxX - size.width + margins.trailing - 6)
        let y = buttonFrame.minY - size.height + margins.top - Self.menuBarGap
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        LevelMeter.shared.setVisible(true, in: .menu)
        room.openings += 1
        BatteryMonitor.shared.refresh()
        LoginItem.shared.refresh()
        if !hasSessions {
            // After this click is over: AppKit removes the highlight when the mouse button comes up.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.panel.isVisible else { return }
                self.statusItem.button?.highlight(true)
            }
        }

        // Close when clicking anywhere else, like a real menu.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.close() // on macOS 27 also for clicks on our own icon, which don't end the session by themselves
        }
        // Clicks on the shadow land in our own window, which the global monitor doesn't see.
        shadowMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            let size = self.panel.frame.size
            let visible = NSRect(x: margins.leading, y: margins.bottom,
                                 width: size.width - margins.leading - margins.trailing,
                                 height: size.height - margins.top - margins.bottom)
            if visible.contains(event.locationInWindow) { return event }
            self.close()
            return nil
        }
    }

    private func close() {
        if hasSessions, let session = statusItem.value(forKey: "expandedInterfaceSession") as? NSObject {
            session.perform(NSSelectorFromString("cancel")) // the system then removes the highlight
        }
        hide()
    }

    private func hide() {
        panel.orderOut(nil)
        LevelMeter.shared.setVisible(false, in: .menu)
        if !hasSessions { statusItem.button?.highlight(false) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        if let shadowMonitor { NSEvent.removeMonitor(shadowMonitor) }
        shadowMonitor = nil
    }
}

/// Borderless, transparent panel that can still take keyboard focus (for pickers and switches).
final class MenuPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        // The system window shadow/border is rectangular and shows as a square outline behind
        // the rounded glass, so it's off; the glass draws its own rounded edge.
        hasShadow = false
        level = .statusBar
        isMovable = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }

    /// Esc closes, through the controller so the icon's highlight and the click monitor are cleaned up too.
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}
