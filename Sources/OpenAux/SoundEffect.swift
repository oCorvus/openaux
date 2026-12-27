import Foundation

/// What a device does to everything played on it. Nil in the code means: nothing.
struct SoundEffect: Equatable {
    var isMono = false
    var eq: EQProfile?
    var isEmpty: Bool { !isMono && eq == nil }
}

/// Applies a `SoundEffect` on the audio thread. A change fades over one audio cycle, so it never clicks.
/// Real-time safe: the main thread prepares each setting completely and only then hands it over.
final class EffectProcessor {
    private final class Setting {
        let isMono: Bool, preamp: Double, count: Int
        let coefficients, memory: UnsafeMutablePointer<Double> // 5 and 4 for each filter
        init(_ effect: SoundEffect?, rate: Double) {
            isMono = effect?.isMono ?? false
            let filters = effect?.eq?.bands.compactMap { EQProfile.coefficients($0, rate: rate) } ?? []
            preamp = effect?.eq.map { pow(10, $0.safePreamp(rate: rate) / 20) } ?? 1
            count = filters.count
            coefficients = .allocate(capacity: max(1, count * 5)); memory = .allocate(capacity: max(1, count * 4))
            memory.initialize(repeating: 0, count: max(1, count * 4))
            for (i, k) in filters.enumerated() { for j in 0..<5 { coefficients[i * 5 + j] = k[j] } }
        }
        deinit { coefficients.deallocate(); memory.deallocate() }
        var isEmpty: Bool { !isMono && count == 0 && preamp == 1 }

        @inline(__always) func run(_ left: Float32, _ right: Float32) -> (Float32, Float32) {
            var a = Double(left), b = Double(right)
            if isMono { a = (a + b) * 0.5; b = a }
            a *= preamp; b *= preamp
            for i in 0..<count {
                let k = coefficients + i * 5, z = memory + i * 4
                let x = k[0] * a + z[0]
                z[0] = k[1] * a - k[3] * x + z[1] + 1e-25; z[1] = k[2] * a - k[4] * x; a = x // 1e-25: no slow denormals in silence
                let y = k[0] * b + z[2]
                z[2] = k[1] * b - k[3] * y + z[3] + 1e-25; z[3] = k[2] * b - k[4] * y; b = y
            }
            return (Float32(a), Float32(b))
        }
    }

    private let rate: Double
    private var kept: [Setting] // all of them (under 1 KB each), as the audio thread may still use an old one
    private let wanted: UnsafeMutablePointer<Unmanaged<Setting>>
    private var active: Unmanaged<Setting> // audio thread only

    init(_ effect: SoundEffect?, rate: Double) {
        self.rate = rate
        let first = Setting(effect, rate: rate)
        kept = [first]
        active = .passUnretained(first)
        wanted = .allocate(capacity: 1)
        wanted.initialize(to: active)
    }
    deinit { wanted.deallocate() }

    /// Call on the main thread.
    func set(_ effect: SoundEffect?) {
        let new = Setting(effect, rate: rate)
        kept.append(new)
        OSMemoryBarrier()
        wanted.pointee = .passUnretained(new)
    }

    func process(left: UnsafeMutablePointer<Float32>, right: UnsafeMutablePointer<Float32>, frames: Int) {
        let next = wanted.pointee
        if next.toOpaque() == active.toOpaque() {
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
        active = next
    }
}
