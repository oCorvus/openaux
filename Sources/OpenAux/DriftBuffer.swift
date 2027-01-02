import Foundation

/// The path from the capture to the output device: a ring of stereo sound that one real-time thread writes and
/// another reads. The two run on different clocks when an app plays to one device and is sent to another, and
/// clocks never agree exactly, so reading speeds up or slows down by a few millionths to keep the delay steady.
/// It also converts between sample rates. With the same rate and clock, the sound passes through bit for bit.
///
/// Real-time safe: all memory is allocated up front, and there are no locks.
final class DriftBuffer {
    private static let capacity = 1 << 16 // frames; a power of two
    private static let mask = capacity - 1
    private static let phases = 256
    private static let staleAfter = 0.1 // seconds without new sound: the source has stopped

    let channels: Int
    let sourceRate, outputRate: Double
    private let ring: UnsafeMutablePointer<Float32> // interleaved
    private let table: UnsafeMutablePointer<Float32> // [phase][tap]
    private let taps: Int
    private let mixed: UnsafeMutablePointer<Float32> // the kernel between two phases

    // Written by the capture thread, read by the output thread. `serial` is odd while they change.
    private let serial = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    private let written = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    private let writtenAt = UnsafeMutablePointer<Double>.allocate(capacity: 1)
    /// How long sound takes to get here, at worst, in seconds: the next piece can't arrive sooner.
    private let lag = UnsafeMutablePointer<Double>.allocate(capacity: 1)

    /// Moments the capture skipped.
    private let skips = UnsafeMutablePointer<Int>.allocate(capacity: 1)

    private var pieces = 0 // capture thread only: since the last pause

    // Output thread only.
    private var position = 0.0 // next source frame to play
    private var isPrimed = false
    private var lastRead = 0.0
    private var lead: Double?, margin: Double // seconds
    private var skipsWhenShort: Int? // set while waiting for sound after running out
    private var isSteering = false
    private var average = 0.0, integral = 0.0, speed = 0.0
    private(set) var underruns = 0
    private var target = 0.0
    #if ROUTE_TEST
    var arrival: Double { lag.pointee }
    #endif
    /// How far playing is behind the source, in seconds.
    var delay: Double { average / sourceRate }

    /// How much sound is kept in reserve, in seconds. After a dropout it grows by 2 ms, up to 20 ms.
    static let standardReserve = 0.004

    init(channels: Int, sourceRate: Double, outputRate: Double, reserve: Double = DriftBuffer.standardReserve) {
        margin = reserve
        self.channels = channels; self.sourceRate = sourceRate; self.outputRate = outputRate
        // A windowed sinc. When the output rate is lower, it also removes what that rate can't hold.
        let ratio = sourceRate / outputRate
        let cutoff = ratio > 1 ? 0.95 / ratio : 1
        let half = min(128, Int((16 / cutoff).rounded(.up)))
        taps = 2 * half
        ring = .allocate(capacity: Self.capacity * channels)
        ring.initialize(repeating: 0, count: Self.capacity * channels)
        table = .allocate(capacity: (Self.phases + 1) * taps)
        mixed = .allocate(capacity: taps)
        mixed.initialize(repeating: 0, count: taps)
        for p in 0...Self.phases {
            let shift = Double(p) / Double(Self.phases)
            var sum = 0.0
            for t in 0..<taps {
                let x = Double(t - half + 1) - shift // distance from the wanted moment, in source frames
                let sinc = abs(x) < 1e-9 ? 1 : sin(.pi * x * cutoff) / (.pi * x * cutoff)
                let w = abs(x) >= Double(half) ? 0 : 0.42 + 0.5 * cos(.pi * x / Double(half)) + 0.08 * cos(2 * .pi * x / Double(half))
                let v = abs(sinc) < 1e-12 ? 0 : sinc * w
                table[p * taps + t] = Float(v); sum += v
            }
            for t in 0..<taps { table[p * taps + t] /= Float(sum) } // even loudness at every phase
        }
        serial.initialize(to: 0); written.initialize(to: 0); writtenAt.initialize(to: 0); lag.initialize(to: 0); skips.initialize(to: 0)
    }

    deinit {
        ring.deallocate(); table.deallocate(); mixed.deallocate()
        serial.deallocate(); written.deallocate(); writtenAt.deallocate(); lag.deallocate(); skips.deallocate()
    }

    // MARK: Capture thread

    /// `at`: when the first of these frames was captured. `now`: the current time. Both in seconds.
    func write(_ data: UnsafePointer<Float32>, frames: Int, at time: Double, now: Double) {
        var start = written.pointee
        // macOS sometimes skips a moment of the capture. Silence of the same length keeps everything after it in time.
        let missing = Int(((time - writtenAt.pointee) * sourceRate).rounded())
        if start > 0, missing > Int(sourceRate / 1000), Double(missing) < Self.staleAfter * sourceRate {
            for f in 0..<missing { for c in 0..<channels { ring[((start + f) & Self.mask) * channels + c] = 0 } }
            start += missing
            skips.pointee += 1
        }
        if abs(time - writtenAt.pointee) > Self.staleAfter { pieces = 0 }
        pieces += 1
        for f in 0..<frames {
            let to = ((start + f) & Self.mask) * channels, from = f * channels
            for c in 0..<channels { ring[to + c] = data[from + c] }
        }
        OSMemoryBarrier()
        serial.pointee += 1
        OSMemoryBarrier()
        written.pointee = start + frames
        writtenAt.pointee = time + Double(frames) / sourceRate
        // The first pieces after a pause can be late while the devices start. That says nothing about the ones after.
        lag.pointee = pieces <= 4 ? Double(frames) / sourceRate + 0.0005 : min(max(now - time, lag.pointee), 0.05)
        OSMemoryBarrier()
        serial.pointee += 1
    }

    // MARK: Output thread

    /// Fills `out` (interleaved). False when there's nothing to play; `out` is then silent.
    /// `now`: the current time. `playedAt`: when the device will play this. Both on the same clock as `write`.
    func read(into out: UnsafeMutablePointer<Float32>, frames: Int, now: Double, playedAt: Double) -> Bool {
        var end = 0, endedAt = 0.0, late = 0.0, tries = 0
        while true { // a write takes a few nanoseconds at this point, so this practically never repeats
            let before = serial.pointee
            OSMemoryBarrier()
            end = written.pointee; endedAt = writtenAt.pointee; late = lag.pointee
            OSMemoryBarrier()
            if before & 1 == 0, before == serial.pointee { break }
            tries += 1
            if tries > 100 { return silence(out, frames) }
        }
        // The output itself was off. What the capture still wrote after that mustn't add to the delay.
        if now - lastRead > Self.staleAfter { isPrimed = false; lead = nil; skipsWhenShort = nil }
        lastRead = now
        guard end > 0, abs(now - endedAt) < Self.staleAfter else {
            isPrimed = false; lead = nil; skipsWhenShort = nil // the source stopped: start afresh
            return silence(out, frames)
        }

        let ratio = sourceRate / outputRate
        let needed = Double(frames) * ratio
        // Callbacks run a little early or late, but the times they're for are steady, so go by those.
        let lead = max(self.lead ?? playedAt - now, playedAt - now) // the cycle that ran the least late
        self.lead = lead
        let age = playedAt - lead - endedAt
        // How far playing is behind the source. Going by time instead of by what has arrived leaves out the
        // jumps from sound arriving in pieces.
        let head = Double(end) + age * sourceRate
        target = needed + Double(taps / 2) + (late + margin) * sourceRate
        if !isPrimed {
            position = (head - target).rounded(.down)
            guard position >= 0, position + needed + Double(taps / 2) < Double(end) else { return silence(out, frames) }
            // Ran out without the capture skipping anything: this Mac needs more room.
            if let before = skipsWhenShort, before == skips.pointee { margin = min(margin + 0.002, 0.02) }
            skipsWhenShort = nil
            isPrimed = true; isSteering = false
            average = head - position; integral = 0; speed = 0
        }
        let behind = head - position
        if behind > target + 0.08 * sourceRate { // held up for long: catch up at once
            position = (head - target).rounded(.down)
            average = target
        }
        average += (head - position - average) * min(1, needed / sourceRate / 0.5) // over about half a second
        let error = (average - target) / sourceRate
        // Same clock: the delay never changes, so the sound isn't touched.
        if abs(error) > 0.0015 { isSteering = true }
        if isSteering {
            let dt = Double(frames) / outputRate
            integral = min(max(integral + error * 0.0025 * dt, -0.001), 0.001)
            speed = min(max(error * 0.1 + integral, -0.002), 0.002)
        }
        let step = ratio * (1 + speed)
        let last = position + step * Double(frames - 1)
        guard Int(last) + taps / 2 < end, Int(position) - taps / 2 + 1 > end - Self.capacity else {
            underruns += 1
            skipsWhenShort = skips.pointee
            isPrimed = false
            return silence(out, frames)
        }
        let isExact = step == 1 && position == position.rounded(.down)
        for f in 0..<frames {
            let at = position + step * Double(f)
            let whole = Int(at)
            if isExact {
                let from = (whole & Self.mask) * channels
                for c in 0..<channels { out[f * channels + c] = ring[from + c] }
                continue
            }
            let phase = (at - Double(whole)) * Double(Self.phases)
            let p = min(Int(phase), Self.phases - 1), w = Float(phase - Double(p))
            let k0 = table + p * taps, k1 = k0 + taps
            for t in 0..<taps { mixed[t] = k0[t] + (k1[t] - k0[t]) * w }
            for c in 0..<channels {
                var sum: Float = 0
                for t in 0..<taps { sum += mixed[t] * ring[((whole - taps / 2 + 1 + t) & Self.mask) * channels + c] }
                out[f * channels + c] = sum
            }
        }
        position += step * Double(frames)
        return true
    }

    private func silence(_ out: UnsafeMutablePointer<Float32>, _ frames: Int) -> Bool {
        out.update(repeating: 0, count: frames * channels)
        return false
    }
}
