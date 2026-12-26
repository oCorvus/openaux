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
            audio.setVolume(min(max(audio.volume + (event.isDirectionInvertedFromDevice ? -delta : delta), 0), 1))
            return nil
        }
        let audio = AudioManager.shared
        audio.$volume.combineLatest(audio.$isMuted, audio.$canSetVolume)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] volume, muted, canSet in
                // Outputs without a volume control (HDMI, many interfaces) report 0 but aren't silent.
                self?.updateIcon(dimmed: muted || (canSet && volume == 0))
            }
            .store(in: &cancellables)
    }

    /// Menu bar icon: mixer faders, so it's distinct from Apple's speaker. Dimmed when muted.
    static let iconName = "slider.vertical.3"

    private func updateIcon(dimmed: Bool) {
        let image = NSImage(systemSymbolName: Self.iconName, accessibilityDescription: AppInfo.name)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = dimmed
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
            guard let self else { return }
            // A click on our icon ends the session by itself. Closing here too would make that click open it again.
            if self.hasSessions, buttonWindow.frame.contains(NSEvent.mouseLocation) { return }
            self.close()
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
