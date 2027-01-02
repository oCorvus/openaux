import Foundation

/// Hides the short gaps (about 10-40 ms) that macOS makes in an app's sound when it moves the app to another
/// output. A gap is filled by carrying on the last bit of sound, like phone calls do for lost packets, so it
/// adds no delay. The piece to repeat is the one that matches best with what was just played.
/// Real-time safe: all buffers are allocated up front.
final class GapFiller {
    private static let capacity = 1 << 15 // frames; a power of two
    private static let mask = capacity - 1
    private let historyL, historyR: UnsafeMutablePointer<Float32>
    private var end = 0 // frames written to the history so far
    private var heard = 0 // frames of sound in the history since the start or the last long silence
    private var zeros = 0 // exact digital silence up to now, in frames

    private let minLag, maxLag, match, hold, fadeOut, blend, coarse: Int
    private let settle: Float // per-frame decay of the step where the filling starts

    private var lag = 0
    private var filled = 0 // frames filled in this gap; 0 = no gap
    private var start = 0 // history position where the gap began
    private var blended = 0 // frames since the sound came back
    private var stepL: Float = 0, stepR: Float = 0

    init(sampleRate: Double) {
        let rate = min(sampleRate > 0 ? sampleRate : 48_000, 192_000)
        func frames(_ ms: Double) -> Int { Int(rate * ms / 1000) }
        minLag = frames(8); maxLag = frames(30); match = frames(12)
        hold = frames(30); fadeOut = frames(50); blend = frames(8)
        coarse = max(1, Int(rate / 12_000))
        settle = Float(exp(-1 / (0.001 * rate)))
        historyL = .allocate(capacity: Self.capacity); historyR = .allocate(capacity: Self.capacity)
        historyL.initialize(repeating: 0, count: Self.capacity); historyR.initialize(repeating: 0, count: Self.capacity)
    }

    deinit { historyL.deallocate(); historyR.deallocate() }

    /// `fill` false: only remembers the sound (and finishes a gap already being filled).
    func process(left: UnsafeMutablePointer<Float32>, right: UnsafeMutablePointer<Float32>, frames: Int, fill: Bool) {
        var f = 0
        while f < frames {
            let isZero = left[f] == 0 && right[f] == 0
            if filled == 0 {
                if isZero, fill, heard >= 2 * maxLag + match, isGap(left, right, f, frames) { beginFilling() }
            } else if !isZero, blended == 0 { blended = 1 }

            if filled > 0 {
                let level = self.level
                var l: Float = 0, r: Float = 0
                if level > 0 {
                    (l, r) = repeated(filled - 1)
                    l = (l + stepL) * level; r = (r + stepR) * level
                    // The first step can add up to more than the sound ever had.
                    l = min(max(l, -1), 1); r = min(max(r, -1), 1)
                    stepL *= settle; stepR *= settle
                }
                filled += 1
                if blended > 0 {
                    let w = min(1, Float(blended) / Float(blend))
                    l += (left[f] - l) * w; r += (right[f] - r) * w
                    blended += 1
                    if blended > blend { filled = 0; blended = 0 }
                } else if level <= 0 { heard = 0 } // a real silence, not a gap
                left[f] = l; right[f] = r
            }
            // The history holds what was played, so a second gap right after carries on smoothly too.
            historyL[end & Self.mask] = left[f]; historyR[end & Self.mask] = right[f]
            end += 1
            if filled == 0 {
                zeros = isZero ? zeros + 1 : 0
                heard = zeros > match ? 0 : min(heard + 1, Self.capacity)
            }
            f += 1
        }
    }

    private var level: Float {
        filled <= hold ? 1 : max(0, 1 - Float(filled - hold) / Float(fadeOut))
    }

    /// Both channels stay exactly zero for a few frames: music practically never does that while playing.
    private func isGap(_ l: UnsafePointer<Float32>, _ r: UnsafePointer<Float32>, _ f: Int, _ frames: Int) -> Bool {
        let n = min(frames, f + 16)
        for i in f..<n where l[i] != 0 || r[i] != 0 { return false }
        return true
    }

    private func beginFilling() {
        start = end
        filled = 1
        blended = 0
        // Coarse search on every few frames, then exact around the best one.
        var best = minLag, bestScore = -Float.infinity
        var candidate = minLag
        while candidate <= maxLag {
            let s = score(candidate, stride: coarse)
            if s > bestScore { bestScore = s; best = candidate }
            candidate += coarse
        }
        let around = best
        bestScore = -.infinity
        for candidate in max(minLag, around - coarse)...min(maxLag, around + coarse) {
            let s = score(candidate, stride: 2)
            if s > bestScore { bestScore = s; best = candidate }
        }
        lag = best
        let (l, r) = repeated(0)
        // Expected next sample: carry on in the direction the sound was going.
        stepL = 2 * historyL[(start - 1) & Self.mask] - historyL[(start - 2) & Self.mask] - l
        stepR = 2 * historyR[(start - 1) & Self.mask] - historyR[(start - 2) & Self.mask] - r
    }

    /// How well the sound `lag` frames ago matches the latest sound (1 = same).
    private func score(_ lag: Int, stride step: Int) -> Float {
        var product: Float = 0, a: Float = 1e-9, b: Float = 1e-9
        var i = 1
        while i <= match {
            let p = (start - i) & Self.mask, q = (start - i - lag) & Self.mask
            product += historyL[p] * historyL[q] + historyR[p] * historyR[q]
            a += historyL[p] * historyL[p] + historyR[p] * historyR[p]
            b += historyL[q] * historyL[q] + historyR[q] * historyR[q]
            i += step
        }
        return product / (a * b).squareRoot()
    }

    /// The last `lag` frames over and over; the end of each round blends into what came before its start.
    private func repeated(_ n: Int) -> (Float, Float) {
        let i = n % lag
        let p = (start - lag + i) & Self.mask
        var l = historyL[p], r = historyR[p]
        let overlap = lag / 4
        if i >= lag - overlap {
            let w = Float(i - (lag - overlap) + 1) / Float(overlap + 1)
            let q = (start - 2 * lag + i) & Self.mask
            l += (historyL[q] - l) * w; r += (historyR[q] - r) * w
        }
        return (l, r)
    }
}
