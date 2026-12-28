import Foundation

/// Crossfeed for headphones, by Bauer's method (bs2b): each ear also gets the other side, quieter, without its highs
/// and slightly late, as from speakers. Written from the formulas published at bs2b.sourceforge.net.
struct Crossfeed: Codable, Equatable {
    /// In Hz. Above it, less and less crosses over (6 dB per octave).
    var cutoff: Double
    /// How many dB quieter the crossed sound is than the direct sound, in the bass. Lower is stronger.
    var level: Double

    static let cutoffs = 300.0...2000, levels = 1.0...15

    /// One-pole filters: `low` is what crosses over, `high` is the direct sound, with its bass lowered to make room.
    /// Together they leave the bass of a centred sound as it was.
    struct Filter {
        let lowA0, lowB1, highA0, highA1, highB1: Double

        init(_ c: Crossfeed, rate: Double) {
            // Also keeps a damaged settings file from making noise.
            let cutoff = min(max(c.cutoff, Crossfeed.cutoffs.lowerBound), Crossfeed.cutoffs.upperBound)
            let level = min(max(c.level, Crossfeed.levels.lowerBound), Crossfeed.levels.upperBound)
            let lowDB = -level * 5 / 6 - 3, low = pow(10, lowDB / 20), high = 1 - pow(10, (level / 6 - 3) / 20)
            let highCutoff = cutoff * pow(2, (lowDB - 20 * log10(high)) / 12)
            let x = exp(-2 * .pi * cutoff / rate), y = exp(-2 * .pi * highCutoff / rate)
            let gain = 1 / (1 - high + low)
            lowA0 = gain * low * (1 - x); lowB1 = x
            highA0 = gain * (1 - high * (1 - y)); highA1 = -gain * y; highB1 = y
        }
    }

    /// What one side's sound becomes in the same and in the other ear, in dB.
    func response(at frequency: Double, rate: Double = 48_000) -> (same: Double, other: Double) {
        let f = Filter(self, rate: rate), w = 2 * Double.pi * frequency / rate
        func size(_ a: Double, _ b: Double) -> Double { (a * a + b * b + 2 * a * b * cos(w)).squareRoot() }
        return (20 * log10(size(f.highA0, f.highA1) / size(1, -f.highB1)), 20 * log10(f.lowA0 / size(1, -f.lowB1)))
    }
}

/// A crossfeed with a name: one of the three built in, or one of the user's own.
struct CrossfeedPreset: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var crossfeed: Crossfeed

    /// Close to Jan Meier's crossfeed, to Chu Moy's, and to speakers 30° to each side, 3 metres away.
    static let builtIn = [
        CrossfeedPreset(id: "light", name: L("Light"), crossfeed: Crossfeed(cutoff: 650, level: 9.5)),
        CrossfeedPreset(id: "medium", name: L("Medium"), crossfeed: Crossfeed(cutoff: 700, level: 6)),
        CrossfeedPreset(id: "strong", name: L("Strong"), crossfeed: Crossfeed(cutoff: 700, level: 4.5)),
    ]
    /// Used until someone picks another.
    static let standard = builtIn[1]

    /// "700 Hz, 4.5 dB"
    var numbers: String { L("%1$@ Hz, %2$@ dB", Self.number(crossfeed.cutoff), Self.number(crossfeed.level)) }

    /// "4.5", or "4,5" where the app's language writes it that way.
    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)
            .locale(Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")))
    }

    /// `name`, or "name 2" and so on if another of these has it. An empty one becomes `fallback`.
    static func freeName(_ name: String, fallback: String, among others: [CrossfeedPreset]) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines), name = trimmed.isEmpty ? fallback : trimmed
        let taken = Set(others.map { $0.name.lowercased() })
        var free = name, n = 2
        while taken.contains(free.lowercased()) { free = "\(name) \(n)"; n += 1 }
        return free
    }
}
