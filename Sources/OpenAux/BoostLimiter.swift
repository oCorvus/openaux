import Foundation

/// Safety limiter for boosted apps (volume above 100%). It looks about 1.5 ms ahead, so it turns
/// peaks down smoothly before they reach full scale instead of clipping them. It's bypassed (no delay,
/// no processing) until the app is first boosted. After that the short delay stays, without any limiting
/// at 100% or below, because taking it in and out would click each time a slider passes 100%.
///
/// Method: required gain per sample -> minimum over the lookahead window -> slow release ->
/// moving average over the same window. The average reaches each peak's required gain exactly
/// when that (delayed) sample is output, so nothing passes the ceiling. The minimum comes from a
/// queue that keeps only the values that can still become the lowest, so the window isn't searched
/// for every sample. Real-time safe: all buffers are allocated up front.
final class BoostLimiter {
    static let ceiling: Float = 0.966 // -0.3 dBFS
    private static let maxLength = 1024

    private let length: Int
    private let releaseCoef: Float
    private let delayL, delayR, smoothed: UnsafeMutablePointer<Float32>
    /// Required gains still in the window, lowest first, and the sample number each was added at.
    private let queue: UnsafeMutablePointer<Float32>
    private let queuedAt: UnsafeMutablePointer<Int>
    private var head = 0
    private var count = 0
    private var clock = 0
    private var pos = 0
    private var envelope: Float = 1
    private var sum: Double = 0
    private var active = false
    /// Samples since it became active, up to the end of the fade from the direct to the delayed sound.
    private var age = 0
    /// Volume reached at the end of the last cycle; changes are spread over a cycle so they don't crackle.
    private var level: Float = -1
    /// How far peaks were turned down in the last cycle, as a factor: 1 is not at all, 2 is 6 dB.
    private(set) var reduction: Float = 1

    init(sampleRate: Double) {
        let rate = sampleRate > 0 ? sampleRate : 48_000
        length = max(2, min(Self.maxLength, Int(rate * 0.0015)))
        releaseCoef = Float(exp(-1 / (0.1 * rate))) // ~100 ms release
        delayL = .allocate(capacity: Self.maxLength)
        delayR = .allocate(capacity: Self.maxLength)
        smoothed = .allocate(capacity: Self.maxLength)
        queue = .allocate(capacity: Self.maxLength)
        queuedAt = .allocate(capacity: Self.maxLength)
        reset()
    }

    deinit {
        delayL.deallocate(); delayR.deallocate(); smoothed.deallocate()
        queue.deallocate(); queuedAt.deallocate()
    }

    private func reset() {
        delayL.update(repeating: 0, count: length)
        delayR.update(repeating: 0, count: length)
        smoothed.update(repeating: 1, count: length)
        envelope = 1
        sum = Double(length)
        pos = 0
        head = 0; count = 0; clock = 0
    }

    /// Applies `gain` to the stereo buffers in place, limiting only what's boosted above 1.
    func process(left: UnsafeMutablePointer<Float32>, right: UnsafeMutablePointer<Float32>,
                 frames: Int, gain: Float32) {
        guard frames > 0 else { return }
        reduction = 1
        let fadeEnd = 4 * length // the delayed sound is complete after `length` samples, then fades in until here
        if !active, gain > 1 {
            reset(); active = true
            age = level < 0 ? fadeEnd : 0 // at the very start there's no direct sound to fade from
        }
        // Until it has faded in, the direct sound is heard, which can't be limited. So the boost waits for it (6 ms).
        let goal = active && age < fadeEnd ? min(gain, 1) : gain
        var volume = level < 0 ? goal : level
        let step = (goal - volume) / Float(frames)
        level = goal
        guard active else {
            for f in 0..<frames {
                volume += step
                left[f] *= volume
                right[f] *= volume
            }
            return
        }
        let n = length
        var lowest: Float = 1
        for f in 0..<frames {
            volume += step
            let a = left[f] * volume, b = right[f] * volume
            let peak = max(abs(a), abs(b))
            let need: Float = volume > 1.0001 && peak > Self.ceiling ? Self.ceiling / peak : 1
            delayL[pos] = a
            delayR[pos] = b

            while count > 0, queuedAt[head] <= clock - n { // left the window
                head = head + 1 == n ? 0 : head + 1
                count -= 1
            }
            var end = head + count
            if end >= n { end -= n }
            while count > 0 { // values that can't be the lowest anymore
                let last = end == 0 ? n - 1 : end - 1
                guard queue[last] >= need else { break }
                end = last
                count -= 1
            }
            queue[end] = need
            queuedAt[end] = clock
            count += 1
            clock += 1
            let hold = queue[head]
            envelope = hold < envelope ? hold : hold + (envelope - hold) * releaseCoef

            sum += Double(envelope) - Double(smoothed[pos])
            smoothed[pos] = envelope
            let g = min(Float(sum / Double(n)), 1)
            lowest = min(lowest, g)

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
        reduction = 1 / max(lowest, 0.001)
    }
}
