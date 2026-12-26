import AppKit

/// The menu bar icon: the four faders of the app icon, at the same heights. When nothing can be heard, they're all down.
enum MenuBarIcon {
    /// As tall as Apple's `slider.vertical.3` in the menu bar and aligned like it.
    private static let size = NSSize(width: 19, height: 14), alignment = NSRect(x: 0, y: 1.5, width: 19, height: 9)

    // In points from the top left. Everything falls on whole Retina pixels, and nearly everything on whole points, so it stays sharp.
    private static let columns: [CGFloat] = [2, 7, 12, 17]
    private static let track = (top: CGFloat(2), width: CGFloat(1), height: CGFloat(11.5))
    private static let cap = NSSize(width: 4, height: 2.5)
    private static let playing: [CGFloat] = [5, 3, 7, 4], silent: CGFloat = 9.5 // tops of the caps

    /// How macOS shows an icon that `appearsDisabled`.
    private static let dimmedOpacity: CGFloat = 0.4

    /// `down` goes from 0 (playing) to 1 (silent). With `dimmed`, the icon fades along with it.
    static func image(down: CGFloat, dimmed: Bool = false) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            let context = NSGraphicsContext.current?.cgContext
            context?.setAlpha(dimmed ? 1 - down * (1 - dimmedOpacity) : 1)
            context?.beginTransparencyLayer(auxiliaryInfo: nil) // caps and tracks fade as one
            defer { context?.endTransparencyLayer() }
            NSColor.black.setFill()
            for (x, top) in zip(columns, playing) {
                let y = top + (silent - top) * down
                NSBezierPath(roundedRect: NSRect(x: x - track.width / 2, y: track.top, width: track.width, height: track.height),
                             xRadius: track.width / 2, yRadius: track.width / 2).fill()
                NSBezierPath(roundedRect: NSRect(x: x - cap.width / 2, y: y, width: cap.width, height: cap.height),
                             xRadius: 0.3, yRadius: 0.3).fill()
            }
            return true
        }
        image.isTemplate = true
        image.alignmentRect = alignment
        image.accessibilityDescription = AppInfo.name
        return image
    }
}
