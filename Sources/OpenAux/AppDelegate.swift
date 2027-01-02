import AppKit
import SwiftUI

/// Lives in the menu bar. Opening OpenAux again while it's running (Finder, Spotlight) shows it in a
/// normal window, since macOS hides menu bar icons when the bar is full.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Demo.isOn {
            window = Demo.showWindow()
            return
        }
        // Only one OpenAux at a time: two copies would both try to route the same apps.
        let me = NSRunningApplication.current
        if let bundleID = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains(where: { $0.processIdentifier != me.processIdentifier && !$0.isTerminated }) {
            NSApp.terminate(nil)
            return
        }
        WhatsNew.shared.start()
        statusItem = StatusItemController()
        UpdateChecker.shared.startDailyChecks()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { Demo.isOn }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    private func showWindow() {
        if window == nil {
            let room = MenuRoom()
            if let screen = NSScreen.main?.visibleFrame { room.height = screen.height - 60 } // the title bar and some air
            let hosting = NSHostingController(rootView: MenuView(audio: AudioManager.shared, isPanel: false, room: room))
            let w = NSWindow(contentViewController: hosting)
            w.title = AppInfo.name
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
            // The level meter only runs while someone can see it.
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak w] _ in
                LevelMeter.shared.setVisible(w?.isVisible == true && w?.occlusionState.contains(.visible) == true, in: .window)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
