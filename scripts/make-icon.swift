// Draws OpenAux's app icon. Run on a Mac:
//   swift scripts/make-icon.swift <style> <out.png> [size]     one icon (console | console-dark | graphite | blue | light)
//   swift scripts/make-icon.swift --iconset <style> <dir>      all macOS icon sizes for one style
//   swift scripts/make-icon.swift --preview <out.png> [styles…] styles side by side at 256/64/32 px, light and dark
import AppKit

/// Console styles: a little mixing-desk channel section with knobs, meters and coloured fader caps.
/// `dark` picks a charcoal body; otherwise a warm mid-grey one.
/// Console icon layout, built from one spacing unit so every margin, gutter and gap is a multiple of it.
/// All values are in 1024-pt icon space (y up). Apple's macOS grid: 824-pt body centred, ~185-pt corners.
struct ConsoleGrid {
    static let u: CGFloat = 8                       // spacing unit
    static let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    static let bodyRadius: CGFloat = 185
    static let margin = 7 * u                       // body edge to strips, all four sides
    static let gutter = 2 * u                       // between strips
    static let plate = body.insetBy(dx: margin, dy: margin)
    static let plateRadius = bodyRadius - margin    // strip group's outer corners: concentric with the icon
    static let stripRadius = 3 * u                  // inner corners of strips
    static let stripWidth = (plate.width - 3 * gutter) / 4
    static let knob = 9 * u
    // Knobs sit just below where the outer corner curve begins, so the outer knobs clear the
    // curve by about the same distance as they clear the strip sides. Same height in every strip.
    static let knobCenterY = plate.maxY - plateRadius + 2 * u
    static let splitY = 2 * knobCenterY - plate.maxY   // knob centred in its section
    static let gap = 7 * u
    static let trackTop = splitY - gap
    static let trackBottom = plate.minY + gap
    static let trackWidth = 2 * u
    static let cap = NSSize(width: 12 * u, height: 7 * u)
    static func strip(_ i: Int) -> NSRect {
        NSRect(x: plate.minX + CGFloat(i) * (stripWidth + gutter), y: plate.minY, width: stripWidth, height: plate.height)
    }
}

/// Rounded rect with its own radius per corner (tl, tr, br, bl), in already-scaled units.
func roundedRect(_ r: NSRect, tl: CGFloat, tr: CGFloat, br: CGFloat, bl: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: r.minX + bl, y: r.minY))
    p.line(to: NSPoint(x: r.maxX - br, y: r.minY))
    p.appendArc(withCenter: NSPoint(x: r.maxX - br, y: r.minY + br), radius: br, startAngle: 270, endAngle: 360)
    p.line(to: NSPoint(x: r.maxX, y: r.maxY - tr))
    p.appendArc(withCenter: NSPoint(x: r.maxX - tr, y: r.maxY - tr), radius: tr, startAngle: 0, endAngle: 90)
    p.line(to: NSPoint(x: r.minX + tl, y: r.maxY))
    p.appendArc(withCenter: NSPoint(x: r.minX + tl, y: r.maxY - tl), radius: tl, startAngle: 90, endAngle: 180)
    p.line(to: NSPoint(x: r.minX, y: r.minY + bl))
    p.appendArc(withCenter: NSPoint(x: r.minX + bl, y: r.minY + bl), radius: bl, startAngle: 180, endAngle: 270)
    p.close()
    return p
}

/// fullBleed: art for an Icon Composer layer. The body fills the whole canvas and macOS draws the
/// rounded shape, edge and shadow itself, so ours are left out.
func drawConsole(dark: Bool, size: CGFloat, grid: Bool = false, fullBleed: Bool = false) -> NSImage {
    NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
        if fullBleed {
            let t = NSAffineTransform()
            t.scale(by: 1024 / ConsoleGrid.body.width)
            t.translateX(by: -ConsoleGrid.body.minX * size / 1024, yBy: -ConsoleGrid.body.minY * size / 1024)
            t.concat()
        }
        typealias G = ConsoleGrid
        let s = size / 1024
        func sc(_ rect: NSRect) -> NSRect { NSRect(x: rect.minX * s, y: rect.minY * s, width: rect.width * s, height: rect.height * s) }
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x * s, y: y * s, width: w * s, height: h * s) }
        func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: rect, xRadius: radius * s, yRadius: radius * s) }
        func shadowed(_ alpha: CGFloat, _ blur: CGFloat, _ dy: CGFloat, _ draw: () -> Void) {
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow(); sh.shadowColor = NSColor(white: 0, alpha: alpha)
            sh.shadowBlurRadius = blur * s; sh.shadowOffset = NSSize(width: 0, height: -dy * s); sh.set()
            draw()
            NSGraphicsContext.restoreGraphicsState()
        }

        // Body.
        // Full-bleed art fills the canvas square; macOS applies its own rounded mask.
        let shape = fullBleed ? NSBezierPath(rect: sc(G.body)) : rounded(sc(G.body), G.bodyRadius)
        let top = dark ? NSColor(white: 0.34, alpha: 1) : NSColor(calibratedRed: 0.80, green: 0.79, blue: 0.76, alpha: 1)
        let bottom = dark ? NSColor(white: 0.13, alpha: 1) : NSColor(calibratedRed: 0.55, green: 0.54, blue: 0.52, alpha: 1)
        if !fullBleed { shadowed(0.35, 28, 12) { bottom.setFill(); shape.fill() } }
        NSGradient(starting: top, ending: bottom)!.draw(in: shape, angle: -90)

        // Four equal channel strips. The group's outer corners follow the icon curve so the margin is even all round.
        let stripColor = dark ? NSColor(white: 0.17, alpha: 1) : NSColor(calibratedRed: 0.64, green: 0.63, blue: 0.60, alpha: 1)
        let panelColor = dark ? NSColor(white: 0.25, alpha: 1) : NSColor(calibratedRed: 0.72, green: 0.71, blue: 0.68, alpha: 1)
        for i in 0..<4 {
            let big = G.plateRadius * s, small = G.stripRadius * s
            let path = roundedRect(sc(G.strip(i)),
                                   tl: i == 0 ? big : small, tr: i == 3 ? big : small,
                                   br: i == 3 ? big : small, bl: i == 0 ? big : small)
            stripColor.setFill(); path.fill()
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            panelColor.setFill()
            sc(NSRect(x: G.strip(i).minX, y: G.splitY, width: G.stripWidth, height: G.plate.maxY - G.splitY)).fill()
            NSColor(white: 0, alpha: 0.22).setFill()
            sc(NSRect(x: G.strip(i).minX, y: G.splitY - 2, width: G.stripWidth, height: 4)).fill()
            NSGraphicsContext.restoreGraphicsState()
            // Faint inner edge so strips read as recessed modules.
            NSColor(white: 0, alpha: dark ? 0.35 : 0.18).setStroke()
            path.lineWidth = 2 * s; path.stroke()
        }

        // Glassy top highlight and thin light edge so it reads on dark backgrounds.
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSGradient(starting: NSColor(white: 1, alpha: 0.18), ending: NSColor(white: 1, alpha: 0))!
            .draw(in: r(100, 600, 824, 324), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        if !fullBleed {
            NSColor(white: 1, alpha: dark ? 0.22 : 0.35).setStroke()
            let edge = rounded(sc(G.body).insetBy(dx: 1.5 * s, dy: 1.5 * s), G.bodyRadius - 1.5); edge.lineWidth = 3 * s; edge.stroke()
        }

        let knobColors: [NSColor] = [
            NSColor(calibratedRed: 0.86, green: 0.20, blue: 0.20, alpha: 1), // red
            NSColor(calibratedRed: 0.20, green: 0.62, blue: 0.32, alpha: 1), // green
            NSColor(calibratedRed: 0.22, green: 0.42, blue: 0.80, alpha: 1), // blue
            NSColor(calibratedRed: 0.55, green: 0.38, blue: 0.24, alpha: 1), // brown
        ]
        let capColors: [NSColor] = [
            NSColor(white: 0.97, alpha: 1),
            NSColor(calibratedRed: 0.93, green: 0.26, blue: 0.22, alpha: 1),
            NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.18, alpha: 1),
            NSColor(white: dark ? 0.62 : 0.34, alpha: 1),
        ]
        let levels: [CGFloat] = [0.55, 0.72, 0.40, 0.62]

        for i in 0..<4 {
            let cx = G.strip(i).midX
            // Knob, centred in the strip's top section, with a pointer line.
            let knob = r(cx - G.knob / 2, G.knobCenterY - G.knob / 2, G.knob, G.knob)
            shadowed(0.35, 6, 3) { knobColors[i].setFill(); NSBezierPath(ovalIn: knob).fill() }
            NSColor(white: 1, alpha: 0.85).setStroke()
            let pointer = NSBezierPath()
            let angle = CGFloat.pi / 2 + (CGFloat(i) - 1.5) * 0.5
            pointer.move(to: NSPoint(x: knob.midX, y: knob.midY))
            pointer.line(to: NSPoint(x: knob.midX + cos(angle) * 0.38 * G.knob * s, y: knob.midY + sin(angle) * 0.38 * G.knob * s))
            pointer.lineWidth = 6 * s; pointer.lineCapStyle = .round; pointer.stroke()

            // Fader track and cap.
            NSColor(white: 0, alpha: dark ? 0.55 : 0.40).setFill()
            rounded(r(cx - G.trackWidth / 2, G.trackBottom, G.trackWidth, G.trackTop - G.trackBottom), G.trackWidth / 2).fill()
            let y = G.trackBottom + (G.trackTop - G.trackBottom) * levels[i]
            let cap = r(cx - G.cap.width / 2, y - G.cap.height / 2, G.cap.width, G.cap.height)
            shadowed(0.4, 10, 5) { capColors[i].setFill(); rounded(cap, 2 * G.u).fill() }
            NSColor(white: 0, alpha: 0.35).setFill()
            r(cx - G.cap.width / 2 + 12, y - 2, G.cap.width - 24, 4).fill() // cap centre line
        }

        if grid {
            // Unit grid, then the key lines: body, plate (margin), strips, knob row, split, track ends.
            NSColor(calibratedRed: 0, green: 0.6, blue: 1, alpha: 0.10).setFill()
            var v: CGFloat = 0
            while v <= 1024 { r(v, 0, 0.5, 1024).fill(); r(0, v, 1024, 0.5).fill(); v += G.u }
            let key = NSColor(calibratedRed: 1, green: 0.15, blue: 0.6, alpha: 0.9)
            key.setStroke()
            func line(_ p: NSBezierPath) { p.lineWidth = 1.5 * s; p.stroke() }
            line(rounded(sc(G.body), G.bodyRadius))
            line(rounded(sc(G.plate), G.plateRadius))
            for i in 0..<4 { line(NSBezierPath(rect: sc(G.strip(i)))) }
            for y in [G.knobCenterY + G.knob / 2, G.knobCenterY - G.knob / 2, G.splitY, G.trackTop, G.trackBottom] {
                let p = NSBezierPath(); p.move(to: NSPoint(x: 0, y: y * s)); p.line(to: NSPoint(x: size, y: y * s))
                p.setLineDash([6 * s, 6 * s], count: 2, phase: 0); line(p)
            }
            for i in 0..<4 {
                let p = NSBezierPath(); p.move(to: NSPoint(x: G.strip(i).midX * s, y: 0)); p.line(to: NSPoint(x: G.strip(i).midX * s, y: size))
                p.setLineDash([2 * s, 6 * s], count: 2, phase: 0); line(p)
            }
            let note = "unit \(Int(G.u))  margin \(Int(G.margin))  gutter \(Int(G.gutter))  strip \(Int(G.stripWidth))  gap \(Int(G.gap))" as NSString
            note.draw(at: NSPoint(x: 24 * s, y: 30 * s), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 22 * s, weight: .medium), .foregroundColor: key])
        }
        return true
    }
}

func drawIcon(style: String, size: CGFloat) -> NSImage {
    if style == "console" { return drawConsole(dark: false, size: size) }
    if style == "console-dark" { return drawConsole(dark: true, size: size) }
    return NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
        let s = size / 1024
        // macOS icon grid: 824pt rounded square centred in 1024 with ~185pt corner radius.
        let rect = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
        let shape = NSBezierPath(roundedRect: rect, xRadius: 185 * s, yRadius: 185 * s)

        let colors: (NSColor, NSColor, NSColor, NSColor, NSColor) // bgTop, bgBottom, track, knob, accent
        switch style {
        case "blue":
            colors = (NSColor(calibratedRed: 0.33, green: 0.62, blue: 1, alpha: 1),
                      NSColor(calibratedRed: 0.10, green: 0.33, blue: 0.86, alpha: 1),
                      NSColor(white: 1, alpha: 0.35), .white, .white)
        case "light":
            colors = (NSColor(white: 0.99, alpha: 1), NSColor(white: 0.86, alpha: 1),
                      NSColor(white: 0, alpha: 0.18), NSColor(white: 0.18, alpha: 1),
                      NSColor(calibratedRed: 1, green: 0.55, blue: 0.1, alpha: 1))
        default: // graphite
            colors = (NSColor(white: 0.30, alpha: 1), NSColor(white: 0.09, alpha: 1),
                      NSColor(white: 1, alpha: 0.22), NSColor(white: 0.96, alpha: 1),
                      NSColor(calibratedRed: 1, green: 0.62, blue: 0.16, alpha: 1))
        }

        // Soft drop shadow, then the gradient body.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.35)
        shadow.shadowBlurRadius = 28 * s
        shadow.shadowOffset = NSSize(width: 0, height: -12 * s)
        shadow.set()
        colors.1.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: colors.0, ending: colors.1)!.draw(in: shape, angle: -90)

        // Subtle top highlight for a glassy edge.
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSGradient(starting: NSColor(white: 1, alpha: 0.18), ending: NSColor(white: 1, alpha: 0))!
            .draw(in: NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2), angle: -90)
        NSGraphicsContext.restoreGraphicsState()

        // Three faders at different levels; the middle cap uses the accent colour.
        let xs: [CGFloat] = [362, 512, 662]
        let levels: [CGFloat] = [0.62, 0.38, 0.74]
        let trackBottom = 270 * s, trackTop = 754 * s
        for (i, x) in xs.enumerated() {
            let cx = x * s
            colors.2.setFill()
            NSBezierPath(roundedRect: NSRect(x: cx - 11 * s, y: trackBottom, width: 22 * s, height: trackTop - trackBottom),
                         xRadius: 11 * s, yRadius: 11 * s).fill()
            let y = trackBottom + (trackTop - trackBottom) * levels[i]
            let cap = NSRect(x: cx - 62 * s, y: y - 30 * s, width: 124 * s, height: 60 * s)
            NSGraphicsContext.saveGraphicsState()
            let capShadow = NSShadow()
            capShadow.shadowColor = NSColor(white: 0, alpha: 0.3)
            capShadow.shadowBlurRadius = 10 * s
            capShadow.shadowOffset = NSSize(width: 0, height: -4 * s)
            capShadow.set()
            (i == 1 ? colors.4 : colors.3).setFill()
            NSBezierPath(roundedRect: cap, xRadius: 18 * s, yRadius: 18 * s).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        return true
    }
}

func png(_ image: NSImage, pixels: Int, height: Int? = nil) -> Data {
    let h = height ?? pixels
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: h, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: h)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: h))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let args = CommandLine.arguments
if args.count >= 3, args[1] == "--preview" {
    let styles = args.count >= 4 ? Array(args[3...]) : ["console", "console-dark"]
    let width = CGFloat(styles.count) * 500
    let sheet = NSImage(size: NSSize(width: width, height: 700), flipped: false) { _ in
        for (row, bg) in [NSColor(white: 0.93, alpha: 1), NSColor(white: 0.12, alpha: 1)].enumerated() {
            bg.setFill(); NSRect(x: 0, y: CGFloat(row) * 350, width: width, height: 350).fill()
            for (i, style) in styles.enumerated() {
                let x = CGFloat(i) * 500 + 30
                drawIcon(style: style, size: 256).draw(in: NSRect(x: x, y: CGFloat(row) * 350 + 60, width: 256, height: 256))
                drawIcon(style: style, size: 64).draw(in: NSRect(x: x + 280, y: CGFloat(row) * 350 + 160, width: 64, height: 64))
                drawIcon(style: style, size: 32).draw(in: NSRect(x: x + 360, y: CGFloat(row) * 350 + 176, width: 32, height: 32))
                let names = ["console": "Light", "console-dark": "Dark"]
                let label = "\(i + 1)  \(names[style] ?? style.capitalized)" as NSString
                label.draw(at: NSPoint(x: x + 280, y: CGFloat(row) * 350 + 100),
                           withAttributes: [.font: NSFont.systemFont(ofSize: 26, weight: .semibold),
                                            .foregroundColor: row == 0 ? NSColor.black : NSColor.white])
            }
        }
        return true
    }
    try! png(sheet, pixels: Int(width), height: 700).write(to: URL(fileURLWithPath: args[2]))
} else if args.count >= 4, args[1] == "--layer" {
    // Full-bleed 1024 art for an Icon Composer (.icon) layer: --layer <light|dark> <out.png>
    try! png(drawConsole(dark: args[2] == "dark", size: 1024, fullBleed: true), pixels: 1024)
        .write(to: URL(fileURLWithPath: args[3]))
} else if args.count >= 3, args[1] == "--grid" {
    // Large light + dark renders side by side with the layout grid drawn on top.
    let sheet = NSImage(size: NSSize(width: 2048, height: 1024), flipped: false) { _ in
        NSColor(white: 0.93, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 1024, height: 1024).fill()
        NSColor(white: 0.12, alpha: 1).setFill(); NSRect(x: 1024, y: 0, width: 1024, height: 1024).fill()
        drawConsole(dark: false, size: 1024, grid: true).draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
        drawConsole(dark: true, size: 1024, grid: true).draw(in: NSRect(x: 1024, y: 0, width: 1024, height: 1024))
        return true
    }
    try! png(sheet, pixels: 2048, height: 1024).write(to: URL(fileURLWithPath: args[2]))
} else if args.count >= 4, args[1] == "--iconset" {
    // Writes every macOS icon size for one style: <dir>/icon_<n>x<n>[@2x].png
    let style = args[2], dir = args[3]
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
            try! png(drawIcon(style: style, size: 1024), pixels: base * scale)
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
    }
} else if args.count >= 3 {
    let size = args.count >= 4 ? Int(args[3]) ?? 1024 : 1024
    try! png(drawIcon(style: args[1], size: 1024), pixels: size).write(to: URL(fileURLWithPath: args[2]))
} else {
    print("usage: make-icon.swift <graphite|blue|light> <out.png> [pixels] | --preview <out.png> | --grid <out.png>")
}
