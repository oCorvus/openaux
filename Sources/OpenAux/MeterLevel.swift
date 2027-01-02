import Foundation

/// How the level meter moves, apart from any sound: bars that jump up and sink back, and marks that hold the highest
/// peak for a while. In dB, where 0 is full scale.
struct MeterLevel: Equatable {
    static let silence = -120.0
    static let holdTime = 2.0, fall = 24.0 // seconds; dB per second

    private(set) var bar = silence
    private(set) var peak = silence
    private var heldUntil = 0.0

    /// `peak`: the highest sample since the last update, as a factor. `time` and `step`: now and since then, in seconds.
    mutating func update(_ sample: Float, time: Double, step: Double) {
        let new = Self.decibels(sample)
        bar = max(new, bar - Self.fall * step, Self.silence)
        if new >= peak {
            peak = new
            heldUntil = time + Self.holdTime
        } else if time > heldUntil {
            peak = max(bar, peak - Self.fall * step)
        }
    }

    static func decibels(_ factor: Float) -> Double { factor > 1e-6 ? 20 * log10(Double(factor)) : silence }

    /// How far along the bar a level is, 0 to 1. The loud end gets more room, as on studio meters, and there's a little
    /// left above 0 dB, so a bar only fills up when something is wrong.
    static func position(_ decibels: Double) -> Double {
        let scale: [(Double, Double)] = [(-60, 0), (-20, 0.42), (-10, 0.65), (0, full), (3, 1)]
        guard decibels > scale[0].0 else { return 0 }
        for (low, high) in zip(scale, scale.dropFirst()) where decibels <= high.0 {
            return low.1 + (high.1 - low.1) * (decibels - low.0) / (high.0 - low.0)
        }
        return 1
    }
    /// Where 0 dB is.
    static let full = 0.95

    /// Above this, the meter turns yellow. Above 0 it turns red. Rounded as shown, so a number is red exactly when it has a plus.
    static let highFrom = -2.0
    enum Zone { case normal, high, over }
    static func zone(_ decibels: Double) -> Zone {
        let shown = shown(decibels)
        return shown > 0 ? .over : shown > highFrom ? .high : .normal
    }

    /// "−15", "−3.5" or "+0.8": tenths only near 0, where they matter.
    static func text(_ decibels: Double, locale: Locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")) -> String {
        guard decibels > -100 else { return "−∞" }
        let shown = shown(decibels)
        let number = abs(shown).formatted(.number.precision(.fractionLength(shown <= -10 ? 0 : 1)).locale(locale))
        return (shown > 0 ? "+" : shown < 0 ? "−" : "") + number
    }
    /// Rounded the way `text` shows it.
    static func shown(_ decibels: Double) -> Double {
        let tenths = (decibels * 10).rounded() / 10
        return tenths <= -10 ? tenths.rounded(.toNearestOrEven) : tenths
    }
}
