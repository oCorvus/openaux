import Foundation

/// Safety limiter for boosted apps (volume above 100%). It looks about 1.5 ms ahead, so it turns
/// peaks down smoothly before they reach full scale instead of clipping them. It's bypassed (no delay,
/// no processing) until the app is first boosted. After that the short delay stays, without any limiting
/// at 100% or below, because taking it in and out would click each time a slider passes 100%.
///
/// Method: required gain per sample -> minimum over the lookahead window -> slow release ->
/// moving average over the same window. The average reaches each peak's required gain exactly
/// when that (delayed) sample is output, so nothing passes the ceiling. Real-time safe: all
/// buffers are allocated up front.
final class BoostLimiter {
    static let ceiling: Float = 0.966 // -0.3 dBFS
    private static let maxLength = 1024

    private let length: Int
    private let releaseCoef: Float
    private let delayL, delayR, required, smoothed: UnsafeMutablePointer<Float32>
    private var pos = 0
    private var envelope: Float = 1
    private var sum: Double = 0
    private var active = false
    /// Samples since it became active, up to the end of the fade from the direct to the delayed sound.
    private var age = 0
    /// Volume reached at the end of the last cycle; changes are spread over a cycle so they don't crackle.
    private var level: Float = -1

    init(sampleRate: Double) {
        let rate = sampleRate > 0 ? sampleRate : 48_000
        length = max(2, min(Self.maxLength, Int(rate * 0.0015)))
        releaseCoef = Float(exp(-1 / (0.1 * rate))) // ~100 ms release
        delayL = .allocate(capacity: Self.maxLength)
        delayR = .allocate(capacity: Self.maxLength)
        required = .allocate(capacity: Self.maxLength)
        smoothed = .allocate(capacity: Self.maxLength)
        reset()
    }

    deinit {
        delayL.deallocate(); delayR.deallocate(); required.deallocate(); smoothed.deallocate()
    }

    private func reset() {
        delayL.update(repeating: 0, count: length)
        delayR.update(repeating: 0, count: length)
        required.update(repeating: 1, count: length)
        smoothed.update(repeating: 1, count: length)
        envelope = 1
        sum = Double(length)
        pos = 0
    }

    /// Applies `gain` to the stereo buffers in place, limiting only what's boosted above 1.
    func process(left: UnsafeMutablePointer<Float32>, right: UnsafeMutablePointer<Float32>,
                 frames: Int, gain: Float32) {
        guard frames > 0 else { return }
        var volume = level < 0 ? gain : level
        let step = (gain - volume) / Float(frames)
        level = gain
        guard active || gain > 1 else {
            for f in 0..<frames {
                volume += step
                left[f] *= volume
                right[f] *= volume
            }
            return
        }
        if !active { reset(); active = true; age = 0 }

        let n = length
        let fadeEnd = 4 * n // the delayed sound is complete after n samples, then fades in until here
        for f in 0..<frames {
            volume += step
            let a = left[f] * volume, b = right[f] * volume
            let peak = max(abs(a), abs(b))
            required[pos] = volume > 1.0001 && peak > Self.ceiling ? Self.ceiling / peak : 1
            delayL[pos] = a
            delayR[pos] = b

            var hold: Float = 1
            for i in 0..<n where required[i] < hold { hold = required[i] }
            envelope = hold < envelope ? hold : hold + (envelope - hold) * releaseCoef

            sum += Double(envelope) - Double(smoothed[pos])
            smoothed[pos] = envelope
            let g = min(Float(sum / Double(n)), 1)

            let oldest = pos + 1 == n ? 0 : pos + 1 // written n-1 samples ago
            if age < fadeEnd {
                let wet = Float(max(0, age - n)) / Float(fadeEnd - n)
                left[f] = a * (1 - wet) + delayL[oldest] * g * wet
                right[f] = b * (1 - wet) + delayR[oldest] * g * wet
                age += 1
            } else {
                left[f] = delayL[oldest] * g
                right[f] = delayR[oldest] * g
            }
            pos = oldest
        }
    }
}
