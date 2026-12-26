import AppKit

/// The menu bar icon: mixer faders, so it's distinct from Apple's speaker. When nothing can be heard, all three
/// faders are down. Apple has no such symbol, so that one is drawn here with the measurements of `slider.vertical.3`.
enum MenuBarIcon {
    static let symbolName = "slider.vertical.3"

    static func image(silent: Bool) -> NSImage? {
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: AppInfo.name)
        guard silent, let symbol else { return symbol }
        let image = fadersDown(size: symbol.size)
        image.alignmentRect = symbol.alignmentRect
        image.accessibilityDescription = AppInfo.name
        return image
    }

    // In points, fitted to the symbol as the menu bar draws it on Retina screens: medium weight, a hair left of centre.
    private static let offset: CGFloat = -0.04, spacing: CGFloat = 4.37, lineWidth: CGFloat = 1.2
    private static let bottom: CGFloat = 0.96, height: CGFloat = 11.6
    private static let knob = CGSize(width: 3.2, height: 4.5), knobLine: CGFloat = 0.875
    /// Track showing under the knobs, as under the symbol's own lowest ones. With none, they look like lollipops.
    private static let gap: CGFloat = 1.7

    private static func fadersDown(size: NSSize) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.set()
            for column in -1...1 {
                let x = rect.midX + offset + CGFloat(column) * spacing
                let knobBottom = bottom + gap, knobTop = knobBottom + knob.height
                // Both pieces end inside the knob's line, so they join it and the knob stays hollow.
                for (from, to) in [(bottom, knobBottom + knobLine / 2), (knobTop - knobLine / 2, bottom + height)] {
                    NSBezierPath(roundedRect: NSRect(x: x - lineWidth / 2, y: from, width: lineWidth, height: to - from),
                                 xRadius: lineWidth / 2, yRadius: lineWidth / 2).fill()
                }
                let ring = NSRect(x: x - knob.width / 2, y: knobBottom, width: knob.width, height: knob.height)
                    .insetBy(dx: knobLine / 2, dy: knobLine / 2)
                let path = NSBezierPath(roundedRect: ring, xRadius: ring.width / 2, yRadius: ring.width / 2)
                path.lineWidth = knobLine
                path.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
