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

    /// As macOS shows an icon that `appearsDisabled` in a dark menu bar. We dim it ourselves, because
    /// macOS's own dimming varies with the background, so the icon would jump at the end of a glide.
    private static let dimmedOpacity: CGFloat = 0.28

    /// The whole icon in one colour, caps and rails. Orange is darker on a light menu bar, where Apple's is hard to see.
    private static func color(_ warning: LevelWarnings.Kind) -> NSColor {
        switch warning {
        case .limiting: return NSColor(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? NSColor(srgbRed: 0.94, green: 0.47, blue: 0, alpha: 1) : .systemOrange
        }
        case .over: return .systemRed
        }
    }

    /// `down` goes from 0 (playing) to 1 (silent). The icon dims along with it. `scale` draws it larger, for What's New.
    static func image(down: CGFloat, warning: LevelWarnings.Kind? = nil, scale: CGFloat = 1) -> NSImage {
        let image = NSImage(size: NSSize(width: size.width * scale, height: size.height * scale), flipped: true) { _ in
            NSAffineTransform(transform: AffineTransform(scale: scale)).concat()
            let context = NSGraphicsContext.current?.cgContext
            context?.setAlpha(1 - down * (1 - dimmedOpacity))
            context?.beginTransparencyLayer(auxiliaryInfo: nil) // caps and tracks fade as one
            defer { context?.endTransparencyLayer() }
            (warning.map(color) ?? .black).setFill()
            for (x, top) in zip(columns, playing) {
                let y = top + (silent - top) * down
                NSBezierPath(roundedRect: NSRect(x: x - track.width / 2, y: track.top, width: track.width, height: track.height),
                             xRadius: track.width / 2, yRadius: track.width / 2).fill()
                NSBezierPath(roundedRect: NSRect(x: x - cap.width / 2, y: y, width: cap.width, height: cap.height),
                             xRadius: 0.3, yRadius: 0.3).fill()
            }
            return true
        }
        image.isTemplate = warning == nil // macOS colours a template by itself
        if scale == 1 { image.alignmentRect = alignment }
        switch warning {
        case nil: image.accessibilityDescription = AppInfo.name
        case .limiting: image.accessibilityDescription = "\(AppInfo.name), \(L("Limiting"))"
        case .over: image.accessibilityDescription = "\(AppInfo.name), \(L("Over"))"
        }
        return image
    }
}
