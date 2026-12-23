import Foundation

/// Safety limiter for boosted apps (volume above 100%). It looks about 1.5 ms ahead, so it turns
/// peaks down smoothly before they reach full scale instead of clipping them. At 100% or below
/// it's bypassed: no delay, no processing.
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

    /// Applies `gain` to the stereo buffers in place, limiting only when gain > 1.
    func process(left: UnsafeMutablePointer<Float32>, right: UnsafeMutablePointer<Float32>,
                 frames: Int, gain: Float32) {
        guard gain > 1 else {
            active = false
            for f in 0..<frames { left[f] *= gain; right[f] *= gain }
            return
        }
        if !active { reset(); active = true }

        let n = length
        for f in 0..<frames {
            let a = left[f] * gain, b = right[f] * gain
            let peak = max(abs(a), abs(b))
            required[pos] = peak > Self.ceiling ? Self.ceiling / peak : 1
            delayL[pos] = a
            delayR[pos] = b

            var hold: Float = 1
            for i in 0..<n where required[i] < hold { hold = required[i] }
            envelope = hold < envelope ? hold : hold + (envelope - hold) * releaseCoef

            sum += Double(envelope) - Double(smoothed[pos])
            smoothed[pos] = envelope
            let g = min(Float(sum / Double(n)), 1)

            let oldest = pos + 1 == n ? 0 : pos + 1 // written n-1 samples ago
            left[f] = delayL[oldest] * g
            right[f] = delayR[oldest] * g
            pos = oldest
        }
    }
}
