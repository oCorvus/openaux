import Foundation

/// The highest level seen while a warning is lit, and when to put the light out: 2 seconds after the last peak, so it
/// doesn't flicker. Used on the audio thread.
struct HeldPeak {
    /// Anything smaller isn't worth a warning: 0.1 dB for the limiter.
    static let smallest: Float = 1.0116
    /// 0.5 dB for the red icon. Loud music with crossfeed often goes over by less, for a few samples, so it would nearly
    /// always be red. The menu tells about those instead: see `LevelWarnings.suggestions`.
    static let smallestOver: Float = 1.0593
    /// Any over at all: only rounding in the calculations is less than this, 0.001 dB.
    static let rounding: Float = 1.0001
    static let holdTime = 2.0

    private let hold: Int, smallest: Float
    private var left = 0
    /// How far over, as a factor. 1 when nothing is lit.
    private(set) var value: Float = 1

    init(sampleRate: Double, from smallest: Float = HeldPeak.smallest) {
        hold = Int((sampleRate > 0 ? sampleRate : 48_000) * Self.holdTime)
        self.smallest = smallest
    }

    mutating func reset() { left = 0; value = 1 }

    mutating func update(_ factor: Float, frames: Int) {
        if factor >= smallest {
            value = max(value, factor)
            left = hold
        } else if left > 0 {
            left -= frames
            if left <= 0 { left = 0; value = 1 }
        }
    }
}
