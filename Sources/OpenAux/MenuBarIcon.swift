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

    // In points, measured from the symbol at its size in the menu bar.
    private static let spacing: CGFloat = 4.3, height: CGFloat = 11.5, lineWidth: CGFloat = 1.2
    private static let knob = CGSize(width: 3.4, height: 4), knobLine: CGFloat = 1

    private static func fadersDown(size: NSSize) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.set()
            let bottom = rect.midY - height / 2
            for column in -1...1 {
                let x = rect.midX + CGFloat(column) * spacing
                let track = NSRect(x: x - lineWidth / 2, y: bottom + knob.height - knobLine / 2,
                                   width: lineWidth, height: height - knob.height + knobLine / 2)
                NSBezierPath(roundedRect: track, xRadius: lineWidth / 2, yRadius: lineWidth / 2).fill()
                let ring = NSBezierPath(ovalIn: NSRect(x: x - knob.width / 2, y: bottom, width: knob.width, height: knob.height)
                    .insetBy(dx: knobLine / 2, dy: knobLine / 2))
                ring.lineWidth = knobLine
                ring.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
