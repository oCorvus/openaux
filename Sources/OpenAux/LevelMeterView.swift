import AppKit
import Combine
import SwiftUI

/// The line under the volume slider: two bars from the left margin, and the level as a number at their loud end, where
/// the eye already is. Or, in words, why there's no level to show.
struct LevelMeterRow: View {
    static let height: CGFloat = 14
    @ObservedObject private var meter = LevelMeter.shared

    var body: some View {
        Group {
            if meter.isBlocked {
                note(L("Recording audio isn't allowed")).help(RouteError.blocked.localizedDescription)
            } else {
                HStack(spacing: 6) {
                    LevelBars().accessibilityHidden(true)
                    number
                }
            }
        }
        .frame(height: Self.height)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var number: some View {
        let over = MeterLevel.zone(meter.number) == .over
        return HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(MeterLevel.text(meter.number)).font(.system(size: 10, weight: over ? .semibold : .medium)).monospacedDigit()
            Text(verbatim: "dB").font(.system(size: 9, weight: .medium)).opacity(0.75)
        }
            .foregroundStyle(over ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
            .lineLimit(1).fixedSize()
            .frame(width: 46, alignment: .trailing) // fits "+12.3 dB", so the bars always keep their length
            .accessibilityElement(children: .ignore)
            .help(over ? L("Above 0 dB, the sound can distort. Turning the volume down may not undo that.") : L("Level before the volume"))
            .accessibilityLabel(L("Level before the volume"))
            .accessibilityValue("\(MeterLevel.text(meter.number)) dB")
    }
}

/// Next to the volume slider.
struct MutedLabel: View {
    var body: some View { Text(L("Muted")).font(.caption).foregroundStyle(.secondary).fixedSize() }
}

/// Left above right. SwiftUI draws what never moves, and layers the rest: redrawing it all in SwiftUI took about a
/// tenth of a processor core.
private struct LevelBars: View {
    static let height: CGFloat = 4, spacing: CGFloat = 2, corner: CGFloat = 1.5
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            tracks { Color.black.opacity(scheme == .dark ? 0.35 : 0.16) }
            MovingBars(part: .levels, scheme: scheme)
            tracks { // 0 dB
                GeometryReader { Color.primary.opacity(0.35).frame(width: 1).offset(x: $0.size.width * MeterLevel.full) }
            }
            MovingBars(part: .peaks, scheme: scheme)
        }
        .frame(height: Self.height * 2 + Self.spacing)
    }

    private func tracks(@ViewBuilder _ content: () -> some View) -> some View {
        let track = content().frame(height: Self.height).clipShape(RoundedRectangle(cornerRadius: Self.corner))
        return VStack(spacing: Self.spacing) { track; track }
    }
}

private struct MovingBars: NSViewRepresentable {
    enum Part { case levels, peaks }
    let part: Part
    let scheme: ColorScheme

    func makeNSView(context: Context) -> Bars { Bars(part) }
    func updateNSView(_ view: Bars, context: Context) { view.isDark = scheme == .dark }

    /// Coloured layers that only change size and place. Unlike SwiftUI's colours, glass leaves them as they are.
    final class Bars: NSView {
        private struct Side { let clip = CALayer(), pieces = [CALayer(), CALayer(), CALayer()] }
        private let part: Part, sides = [Side(), Side()]
        private var reading = LevelMeter.Reading()
        private var following: AnyCancellable?
        var isDark = false { didSet { if isDark != oldValue { place() } } }

        private static let teal = [color(0.10, 0.56, 0.50), color(0.25, 0.72, 0.66)]
        private static let yellow = [color(0.88, 0.66, 0), color(1, 0.84, 0.04)]
        private static let red = [color(0.88, 0.16, 0.11), color(1, 0.27, 0.23)]
        private static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }

        init(_ part: Part) {
            self.part = part
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .never
            for side in sides {
                side.clip.cornerRadius = LevelBars.corner
                side.clip.cornerCurve = .continuous
                side.clip.masksToBounds = true
                side.pieces.forEach(side.clip.addSublayer)
                layer?.addSublayer(side.clip)
            }
            following = LevelMeter.shared.readings.sink { [weak self] in self?.reading = $0; self?.place() }
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() { super.layout(); place() }
        override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); place() }

        private func place() {
            guard bounds.width > 0 else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let shade = isDark ? 1 : 0, pixels = window?.backingScaleFactor ?? 2, width = bounds.width
            /// On whole pixels, so the edges stay sharp.
            func x(_ decibels: Double) -> CGFloat { snap(width * MeterLevel.position(decibels) + 0.0001) } // halves go up
            func snap(_ x: CGFloat) -> CGFloat { (x * pixels).rounded() / pixels }
            for (i, side) in sides.enumerated() {
                side.clip.frame = CGRect(x: 0, y: CGFloat(i) * (LevelBars.height + LevelBars.spacing), width: width, height: LevelBars.height)
                let level = i == 0 ? reading.left : reading.right, peak = i == 0 ? reading.leftPeak : reading.rightPeak
                func show(_ piece: Int, _ color: CGColor, from: CGFloat, to: CGFloat) {
                    side.pieces[piece].backgroundColor = color
                    side.pieces[piece].frame = CGRect(x: from, y: 0, width: max(0, to - from), height: LevelBars.height)
                }
                switch part {
                case .levels: // each colour up to where the next one starts, and never past the level
                    let high = x(MeterLevel.highFrom), full = x(0), end = x(level)
                    show(0, Self.teal[shade], from: 0, to: min(end, high))
                    show(1, Self.yellow[shade], from: high, to: min(end, full))
                    show(2, Self.red[shade], from: full, to: end)
                case .peaks:
                    let thickness = snap(1.5), start = snap(width * MeterLevel.position(peak) - thickness / 2)
                    let from = min(width - thickness, max(0, start)), zone = MeterLevel.zone(peak)
                    let color = zone == .over ? Self.red : zone == .high ? Self.yellow : Self.teal
                    show(0, color[shade], from: from, to: peak > -60 ? from + thickness : from)
                }
            }
            CATransaction.commit()
        }
    }
}
