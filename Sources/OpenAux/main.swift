import AppKit

// Plain AppKit entry point. A SwiftUI `App` needs at least one scene, and the only "empty" one
// (Settings) showed up as a blank window, so the app is started directly instead.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
