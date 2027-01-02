import Foundation

/// What a device does to everything played on it. Nil in the code means: nothing.
struct SoundEffect: Equatable {
    var isMono = false
    /// Does nothing in mono, where both sides are the same.
    var crossfeed: Crossfeed?
    var eq: EQProfile?
    var isEmpty: Bool { !isMono && crossfeed == nil && eq == nil }
    /// Crossfeed and EQ can raise peaks. Mono can't.
    var raisesPeaks: Bool { (crossfeed != nil && !isMono) || eq != nil }
}

/// Applies a `SoundEffect` on the audio thread. A change fades over one audio cycle, so it never clicks.
/// Real-time safe: the main thread prepares each setting completely and only then hands it over.
final class EffectProcessor {
    private final class Setting {
        let isMono: Bool, preamp: Double, count: Int
        let crossfeed: Crossfeed.Filter?
        let coefficients, memory: UnsafeMutablePointer<Double> // 5 and 4 for each filter
        let crossed: UnsafeMutablePointer<Double> // crossfeed's memory, 3 for each side: low, high, last input
        /// Turns everything down so peaks stay below full scale; 1 without headroom.
        private(set) var headroom = 1.0
        init(_ effect: SoundEffect?, headroom hasHeadroom: Bool, rate: Double) {
            let needsHeadroom = hasHeadroom && effect?.raisesPeaks == true
            isMono = effect?.isMono ?? false
            crossfeed = isMono ? nil : effect?.crossfeed.map { Crossfeed.Filter($0, rate: rate) }
            let filters = effect?.eq?.bands.compactMap { EQProfile.coefficients($0, rate: rate) } ?? []
            preamp = effect?.eq.map { pow(10, $0.safePreamp(rate: rate) / 20) } ?? 1
            count = filters.count
            coefficients = .allocate(capacity: max(1, count * 5)); memory = .allocate(capacity: max(1, count * 4))
            memory.initialize(repeating: 0, count: max(1, count * 4))
            crossed = .allocate(capacity: 6); crossed.initialize(repeating: 0, count: 6)
            for (i, k) in filters.enumerated() { for j in 0..<5 { coefficients[i * 5 + j] = k[j] } }
            if needsHeadroom { headroom = min(EffectProcessor.standardHeadroom, 0.9999 / highestPeak(rate: rate)) }
        }

        /// The highest peak that sound within full scale can come out with, as a factor. That's the sum of everything
        /// one sample does to one ear afterwards, from both sides, with every part at its worst.
        private func highestPeak(rate: Double) -> Double {
            let block = Int(rate / 20)
            var total = 0.0, last = 0.0
            for n in 0..<40 { // 2 seconds; nearly every EQ is done in a tenth of that
                var sum = 0.0
                for f in 0..<block {
                    let (a, b) = step(n == 0 && f == 0 ? 1 : 0, 0)
                    sum += abs(a) + abs(b)
                }
                total += sum
                if sum < 1e-6 * total { break }
                // Still ringing at the end: add what the rest comes to if it goes on fading as it does.
                if n == 39, sum < last { total += sum * sum / (last - sum) }
                last = sum
            }
            memory.update(repeating: 0, count: max(1, count * 4)); crossed.update(repeating: 0, count: 6)
            return total
        }
        deinit { coefficients.deallocate(); memory.deallocate(); crossed.deallocate() }
        var isEmpty: Bool { !isMono && crossfeed == nil && count == 0 && preamp == 1 && headroom == 1 }

        @inline(__always) func run(_ left: Float32, _ right: Float32) -> (Float32, Float32) {
            let (a, b) = step(Double(left), Double(right))
            return (Float32(a * headroom), Float32(b * headroom))
        }

        @inline(__always) private func step(_ left: Double, _ right: Double) -> (Double, Double) {
            var a = left, b = right
            if isMono { a = (a + b) * 0.5; b = a }
            if let c = crossfeed {
                let l = crossed, r = crossed + 3
                l[0] = c.lowA0 * a + c.lowB1 * l[0] + 1e-25; r[0] = c.lowA0 * b + c.lowB1 * r[0] + 1e-25
                l[1] = c.highA0 * a + c.highA1 * l[2] + c.highB1 * l[1] + 1e-25; r[1] = c.highA0 * b + c.highA1 * r[2] + c.highB1 * r[1] + 1e-25
                l[2] = a; r[2] = b
                a = l[1] + r[0]; b = r[1] + l[0]
            }
            a *= preamp; b *= preamp
            for i in 0..<count {
                let k = coefficients + i * 5, z = memory + i * 4
                let x = k[0] * a + z[0]
                z[0] = k[1] * a - k[3] * x + z[1] + 1e-25; z[1] = k[2] * a - k[4] * x; a = x // 1e-25: no slow denormals in silence
                let y = k[0] * b + z[2]
                z[2] = k[1] * b - k[3] * y + z[3] + 1e-25; z[3] = k[2] * b - k[4] * y; b = y
            }
            return (a, b)
        }
    }

    /// 3 dB. Enough for every crossfeed, so all of them play at the same level. An EQ can need a little more.
    static let standardHeadroom = pow(10, -3.0 / 20)
    /// How long a pause has to be, in seconds, and what counts as one: below -80 dBFS.
    private static let pause = 2.0, silence: Float32 = 0.0001

    private let rate: Double
    private var kept: [Setting] // all of them (under 1 KB each), as the audio thread may still use an old one
    private let wanted: UnsafeMutablePointer<Unmanaged<Setting>>
    private var active: Unmanaged<Setting> // audio thread only
    private var quiet = 0 // frames of silence so far; audio thread only
    /// 1 once the sound has paused since the last change. Written on the audio thread.
    private let settled: UnsafeMutablePointer<Float32>

    init(_ effect: SoundEffect?, headroom: Bool, rate: Double) {
        self.rate = rate
        let first = Setting(effect, headroom: headroom, rate: rate)
        settled = .allocate(capacity: 1); settled.initialize(to: 0)
        kept = [first]
        active = .passUnretained(first)
        wanted = .allocate(capacity: 1)
        wanted.initialize(to: active)
    }
    deinit { wanted.deallocate(); settled.deallocate() }

    /// Main thread. The sound has paused since the last change, so ending the route now wouldn't be heard.
    var hasPaused: Bool { settled.pointee != 0 }

    /// Call on the main thread.
    func set(_ effect: SoundEffect?, headroom: Bool) {
        let new = Setting(effect, headroom: headroom, rate: rate)
        kept.append(new)
        OSMemoryBarrier()
        wanted.pointee = .passUnretained(new)
    }

    func process(left: UnsafeMutablePointer<Float32>, right: UnsafeMutablePointer<Float32>, frames: Int) {
        let next = wanted.pointee
        let isSame = next.toOpaque() == active.toOpaque()
        // How long it has been silent, before the sound is changed.
        if !isSame { quiet = 0; settled.pointee = 0 }
        if quiet < Int(rate * Self.pause) {
            quiet += frames
            for f in 0..<frames where abs(left[f]) > Self.silence || abs(right[f]) > Self.silence { quiet = frames - f - 1 }
        }
        if isSame, quiet >= Int(rate * Self.pause) { settled.pointee = 1 }
        defer { active = next }

        if isSame {
            active._withUnsafeGuaranteedRef { s in
                guard !s.isEmpty else { return }
                for f in 0..<frames { (left[f], right[f]) = s.run(left[f], right[f]) }
            }
            return
        }
        active._withUnsafeGuaranteedRef { old in
            next._withUnsafeGuaranteedRef { new in
                for f in 0..<frames {
                    let w = Float32(f + 1) / Float32(frames)
                    let a = old.run(left[f], right[f]), b = new.run(left[f], right[f])
                    left[f] = a.0 + (b.0 - a.0) * w; right[f] = a.1 + (b.1 - a.1) * w
                }
            }
        }
    }
}
