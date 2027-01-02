import Foundation
// Checks that need no sound: the EQ file reader, the filters and the drift buffer. Run scripts/check-audio-code.sh.

func L(_ key: String, _ args: Any...) -> String { args.isEmpty ? key : String(format: key, arguments: args.map { "\($0)" }) }
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok    \(what)" : "FAIL  \(what)"); if !ok { failures += 1 } }
func error(_ text: String) -> EQProfile.ImportError? {
    do { _ = try EQProfile(name: "x", text: text); return nil } catch { return error as? EQProfile.ImportError }
}
/// Level of one frequency in dBFS (Hann window).
func level(_ x: [Float], _ f: Double, _ rate: Double) -> Double {
    var re = 0.0, im = 0.0, sum = 0.0
    for i in x.indices {
        let w = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(x.count)), p = 2 * .pi * f / rate * Double(i)
        re += w * Double(x[i]) * cos(p); im += w * Double(x[i]) * sin(p); sum += w
    }
    return 20 * log10(max(1e-12, 2 * (re * re + im * im).squareRoot() / sum))
}

let sample = """
Preamp: -6.0 dB
Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70
Filter 2: ON PK Fc 220 Hz Gain -3.0 dB Q 0.60
Filter 3: ON PK Fc 1000 Hz Gain 2.0 dB Q 1.41
Filter 4: OFF PK Fc 2000 Hz Gain 20.0 dB Q 1.00
Filter 5: ON PK Fc 3200 Hz Gain -4.5 dB Q 2.50
Filter 6: ON HSC Fc 10000 Hz Gain -3.5 dB Q 0.70
"""
do { // Reading files
    let p = try EQProfile(name: "a", text: sample)
    check(p.preamp == -6 && p.bands.count == 5, "reads preamp and filters, skips OFF")
    check(p.bands[0] == .init(kind: .lowShelf, frequency: 105, gain: 5.5, q: 0.7), "low shelf values")
    check(p.bands[4].kind == .highShelf, "high shelf")
    let windows = try EQProfile(name: "b", text: "\u{FEFF}" + sample.replacingOccurrences(of: "\n", with: "\r\n"))
    check(windows.bands == p.bands, "Windows line endings and byte order mark")
    let odd = try EQProfile(name: "c", text: "# note\n\nfilter: on peq fc 1,000.5 hz gain -3,5 db q 1\nFilter 2: ON NONE\nFilter 3: ON LS Fc 80 Hz Gain 2 dB")
    check(odd.bands.count == 2 && odd.bands[0].frequency == 1000.5 && odd.bands[0].gain == -3.5, "comments, lower case, commas, NONE, shelf without Q")
    // The manual's example, and lines as autoeq.app writes them for "EqualizerAPO ParametricEq".
    let example = try EQProfile(name: "d", text: "Preamp: -4 dB\nFilter 1: ON LSC Fc 100 Hz Gain 4 dB Q 0.7\nFilter 2: ON PK Fc 3000 Hz Gain -3 dB Q 1.4\nFilter 3: ON HSC Fc 8000 Hz Gain -2 dB Q 0.7")
    check(example.preamp == -4 && example.bands.map(\.kind) == [.lowShelf, .peak, .highShelf], "the manual's example")
    let site = try EQProfile(name: "e", text: "Preamp: -5.34 dB\nFilter 1: ON LSC Fc 105.0 Hz Gain -2.9 dB Q 0.70\nFilter 2: ON PK Fc 92.5 Hz Gain 0.6 dB Q 1.05\nFilter 3: ON HSC Fc 10000.0 Hz Gain -0.9 dB Q 0.70\n")
    check(site.preamp == -5.34 && site.bands.count == 3, "a file from autoeq.app")
    check(error("") == .noFilters && error("Preamp: -3 dB") == .noFilters, "no filters")
    check(error("Preamp: -3 dB\r\nhello\r\n") == .badLine(2), "names the bad line")
    check(error("Filter 1: ON LPQ Fc 100 Hz Q 0.7") == .unsupported("LPQ", 1), "unsupported type")
    for bad in ["Filter 1: ON PK Fc nan Hz Gain 1 dB Q 1", "Filter 1: ON PK Fc 100 Hz Gain inf dB Q 1", "Filter 1: ON PK Fc 100 Hz Gain 1 dB Q 0",
                "Filter 1: ON PK Fc -5 Hz Gain 1 dB Q 1", "Filter 1: ON PK Fc 100 Hz Gain 900 dB Q 1", "Filter 1: ON PK Fc", "Filter 1: ON",
                "Filter 1:", "Filter 1: ON PK Fc 100 Hz Gain 1 dB", "Preamp:", "Preamp: x dB", "Filter 1: ON PK Fc 1e999 Hz Gain 1 dB Q 1"] {
        check(error(bad) == .badLine(1), "rejects “\(bad)”")
    }
    check(error((1...65).map { "Filter \($0): ON PK Fc 100 Hz Gain 1 dB Q 1" }.joined(separator: "\n")) == .tooMany, "too many filters")
    var generator = SystemRandomNumberGenerator()
    let pieces = ["Filter", ":", "ON", "PK", "Fc", "Hz", "Gain", "dB", "Q", "1", "-", ".", ",", "\n", "\r", " ", "é", "\u{0}", "9e9", "Preamp", "LSC", "😀"]
    for _ in 0..<50_000 { _ = try? EQProfile(name: "r", text: (0..<Int.random(in: 0...30, using: &generator)).map { _ in pieces.randomElement()! + (Bool.random() ? " " : "") }.joined()) }
    check(true, "50,000 random files without a crash")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("My EQ.txt")
    try Data((0..<5000).map { _ in UInt8.random(in: 0...255) }).write(to: file)
    check((try? EQProfile(contentsOf: file)) == nil, "rejects a binary file")
    try Data(count: 300_000).write(to: file)
    check((try? EQProfile(contentsOf: file)) == nil && (try? EQProfile(contentsOf: folder)) == nil, "rejects a large file and a folder")
    try sample.data(using: .utf16)!.write(to: file)
    check((try? EQProfile(contentsOf: file))?.name == "My EQ", "reads UTF-16, named after the file")
}
do { // Filters, against the analog filter they stand for (seen through the bilinear transform)
    func analog(_ b: EQProfile.Band, _ x: Double) -> Double {
        let a = pow(10, b.gain / 40), s = a.squareRoot() / b.q * x
        func db(_ re: Double, _ im: Double) -> Double { 10 * log10(re * re + im * im) }
        switch b.kind {
        case .peak: return db(1 - x * x, x * a / b.q) - db(1 - x * x, x / (a * b.q))
        case .lowShelf: return 20 * log10(a) + db(a - x * x, s) - db(1 - a * x * x, s)
        case .highShelf: return 20 * log10(a) + db(1 - a * x * x, s) - db(a - x * x, s)
        }
    }
    let p = try EQProfile(name: "a", text: sample)
    for rate in [24_000.0, 44_100, 48_000, 96_000, 192_000] {
        let effect = EffectProcessor(SoundEffect(eq: p), headroom: false, rate: rate), n = Int(rate)
        let tones = [40.0, 105, 220, 1000, 3200, 6000, 10_000].filter { $0 < rate * 0.45 }
        var x = (0..<2 * n).map { i in Float(tones.reduce(0) { $0 + 0.001 * sin(2 * .pi * $1 * Double(i) / rate) }) }, y = x
        let before = Array(x[n...])
        effect.process(left: &x, right: &y, frames: 2 * n)
        let worst = tones.map { f in
            let theory = p.safePreamp(rate: rate) + p.bands.filter { $0.frequency < rate * 0.499 }.reduce(0) { $0 + analog($1, tan(.pi * f / rate) / tan(.pi * $1.frequency / rate)) }
            return abs(level(Array(x[n...]), f, rate) - level(before, f, rate) - theory)
        }.max()!
        check(worst < 0.01 && x == y, "EQ at \(Int(rate)) Hz within \(String(format: "%.4f", worst)) dB of theory")
    }
    let loud = EQProfile(name: "l", preamp: 0, bands: [.init(kind: .peak, frequency: 60, gain: 12, q: 1), .init(kind: .peak, frequency: 70, gain: 6, q: 1)])
    let peak = (20...20_000).map { loud.response(at: Double($0), rate: 48_000) }.max()! + loud.safePreamp(rate: 48_000)
    check(abs(peak) < 0.05, "a boosting profile without preamp peaks at \(String(format: "%.3f", peak)) dB")
    var l: [Float] = [0.5, -0.25], r: [Float] = [0.1, 0.75]
    EffectProcessor(SoundEffect(isMono: true), headroom: false, rate: 48_000).process(left: &l, right: &r, frames: 2)
    check(l == r && abs(l[0] - 0.3) < 1e-7 && abs(l[1] - 0.25) < 1e-7, "mono is both sides summed, 6 dB down")
    var a: [Float] = [0.3, 0.2], b: [Float] = [-0.1, 0.9]
    EffectProcessor(nil, headroom: false, rate: 48_000).process(left: &a, right: &b, frames: 2)
    check(a == [0.3, 0.2] && b == [-0.1, 0.9], "no effect changes nothing")
    // Switching while a tone plays: the largest step between samples stays that of the tone itself.
    let e = EffectProcessor(nil, headroom: false, rate: 48_000)
    var out: [Float] = []
    for block in 0..<200 {
        if block % 20 == 10 { e.set(block % 40 == 10 ? SoundEffect(isMono: true, eq: p) : nil, headroom: false) }
        var u = (0..<512).map { Float(0.25 * sin(2 * .pi * 200 * Double(block * 512 + $0) / 48_000)) }, v = u.map { $0 * 0.5 }
        e.process(left: &u, right: &v, frames: 512); out += u
    }
    let step = zip(out, out.dropFirst()).map { abs($1 - $0) }.max()!
    check(step < 0.25 * 2 * .pi * 200 / 48_000 * 1.6, "no clicks when switching (largest step \(step))")
}
do { // Crossfeed
    for preset in CrossfeedPreset.builtIn {
        let c = preset.crossfeed
        for rate in [24_000.0, 44_100, 48_000, 96_000, 192_000] {
            // A tone on the left only: what's in each ear, against the formula.
            let n = Int(rate), tones = [40.0, 200, 700, 2000, 8000].filter { $0 < rate * 0.45 }
            var x = (0..<2 * n).map { i in Float(tones.reduce(0) { $0 + 0.1 * sin(2 * .pi * $1 * Double(i) / rate) }) }, y = [Float](repeating: 0, count: 2 * n)
            let before = Array(x[n...])
            EffectProcessor(SoundEffect(crossfeed: c), headroom: false, rate: rate).process(left: &x, right: &y, frames: 2 * n)
            let worst = tones.map { f -> Double in
                let e = c.response(at: f, rate: rate), was = level(before, f, rate)
                return max(abs(level(Array(x[n...]), f, rate) - was - e.same), abs(level(Array(y[n...]), f, rate) - was - e.other))
            }.max()!
            check(worst < 0.01, "crossfeed \(preset.name) at \(Int(rate)) Hz within \(String(format: "%.4f", worst)) dB of theory")
        }
        let bass = c.response(at: 20)
        check(abs(bass.same - bass.other - c.level) < 0.02, "in the bass, the other ear gets \(c.level) dB less")
        // Centred sound keeps its bass and loses 1 to 2 dB of treble; no steady sound gets louder.
        func centre(_ f: Double) -> Double {
            var l = (0..<96_000).map { Float(0.5 * sin(2 * .pi * f * Double($0) / 48_000)) }, r = l; let was = level(Array(l[48_000...]), f, 48_000)
            EffectProcessor(SoundEffect(crossfeed: c), headroom: false, rate: 48_000).process(left: &l, right: &r, frames: 96_000)
            return level(Array(l[48_000...]), f, 48_000) - was
        }
        check(abs(centre(50)) < 0.05 && (-2 ... -1).contains(centre(10_000)), "a centred sound: \(String(format: "%.2f dB at 50 Hz, %.2f dB at 10 kHz", centre(50), centre(10_000)))")
        let loudest = stride(from: 20.0, to: 20_000, by: 10).map { f in let e = c.response(at: f); return pow(10, e.same / 20) + pow(10, e.other / 20) }.max()!
        check(loudest <= 1.0001, "no steady sound gets louder (\(String(format: "%.4f", loudest)))")
        // Music mastered to full scale, with much more side than real mixes have.
        var l: [Float] = [], r: [Float] = [], a = 0.0, b = 0.0
        for _ in 0..<480_000 {
            a = 0.9 * a + Double.random(in: -1...1); b = 0.9 * b + Double.random(in: -1...1)
            l.append(Float(max(-1, min(1, a + 0.5 * b)))); r.append(Float(max(-1, min(1, 0.5 * a + b))))
        }
        EffectProcessor(SoundEffect(crossfeed: c), headroom: false, rate: 48_000).process(left: &l, right: &r, frames: l.count)
        let over = (l + r).filter { abs($0) > 1 }.count, top = (l + r).map { abs($0) }.max()!
        print("      heavily clipped noise: \(over) of \(l.count * 2) samples over, highest \(String(format: "%+.2f", 20 * log10(top))) dB")
    }
    var l: [Float] = [0.5, -0.25], r: [Float] = [0.1, 0.75]
    EffectProcessor(SoundEffect(isMono: true, crossfeed: .init(cutoff: 700, level: 4.5)), headroom: false, rate: 48_000).process(left: &l, right: &r, frames: 2)
    check(l == r && abs(l[0] - 0.3) < 1e-7 && abs(l[1] - 0.25) < 1e-7, "mono stays plain mono with crossfeed on")
    for bad in [Crossfeed(cutoff: -5, level: 0), Crossfeed(cutoff: 1e9, level: -40), Crossfeed(cutoff: 0, level: 900)] {
        var l = (0..<48_000).map { _ in Float.random(in: -1...1) }, r = l
        EffectProcessor(SoundEffect(crossfeed: bad), headroom: false, rate: 48_000).process(left: &l, right: &r, frames: 48_000)
        check(l.allSatisfy { $0.isFinite && abs($0) < 2 }, "impossible settings stay harmless")
    }
    let e = EffectProcessor(nil, headroom: false, rate: 48_000)
    var out: [Float] = []
    for block in 0..<200 {
        if block % 5 == 2 { e.set(SoundEffect(crossfeed: .init(cutoff: 300 + Double(block) * 8, level: 1 + Double(block % 14))), headroom: false) }
        if block % 20 == 10 { e.set(nil, headroom: false) }
        var u = (0..<512).map { Float(0.25 * sin(2 * .pi * 200 * Double(block * 512 + $0) / 48_000)) }, v = u.map { $0 * -0.3 }
        e.process(left: &u, right: &v, frames: 512); out += u
    }
    let step = zip(out, out.dropFirst()).map { abs($1 - $0) }.max()!
    check(step < 0.25 * 2 * .pi * 200 / 48_000 * 1.6, "no clicks while dragging a slider (largest step \(step))")
    let mine = [CrossfeedPreset(name: "Mine", crossfeed: .init(cutoff: 800, level: 7))]
    check(CrossfeedPreset.freeName(" mine ", fallback: "x", among: mine) == "mine 2" && CrossfeedPreset.freeName("  ", fallback: "x", among: mine) == "x", "own crossfeeds keep different names")
}
/// The worst sound within full scale for one effect: every sample as loud as it goes, with the sign that hurts most.
func worstPeak(_ effect: SoundEffect, headroom: Bool, rate: Double) -> Double {
    let n = Int(rate / 2)
    var l = [Float](repeating: 0, count: n), r = l
    l[0] = 1
    EffectProcessor(effect, headroom: headroom, rate: rate).process(left: &l, right: &r, frames: n)
    var a: [Float] = l.reversed().map { $0 < 0 ? -1 : 1 }, b: [Float] = r.reversed().map { $0 < 0 ? -1 : 1 }
    EffectProcessor(effect, headroom: headroom, rate: rate).process(left: &a, right: &b, frames: n)
    return 20 * log10(Double((a + b).map { abs($0) }.max()!))
}
do { // Headroom
    let typical = try EQProfile(name: "a", text: sample), db = { (x: Double) in String(format: "%+.2f", x) }
    let cuts = EQProfile(name: "cuts", preamp: 0, bands: typical.bands.map { .init(kind: $0.kind, frequency: $0.frequency, gain: -abs($0.gain), q: $0.q) })
    let hard = EQProfile(name: "hard", preamp: 6, bands: [.init(kind: .highShelf, frequency: 5000, gain: 12, q: 0.7), .init(kind: .peak, frequency: 12, gain: 9, q: 3)])
    let strong = CrossfeedPreset.builtIn[2].crossfeed, extreme = Crossfeed(cutoff: 300, level: 1)
    for (name, effect) in [("Strong", SoundEffect(crossfeed: strong)), ("the most extreme crossfeed", SoundEffect(crossfeed: extreme)), ("a typical EQ", SoundEffect(eq: typical)),
                           ("an EQ that only cuts", SoundEffect(eq: cuts)), ("a hard EQ", SoundEffect(eq: hard)), ("Strong with cuts", SoundEffect(crossfeed: strong, eq: cuts)),
                           ("the extreme one with a hard EQ", SoundEffect(crossfeed: extreme, eq: hard)), ("Mono with cuts", SoundEffect(isMono: true, eq: cuts))] {
        for rate in [24_000.0, 44_100, 48_000, 192_000] {
            let without = worstPeak(effect, headroom: false, rate: rate), with = worstPeak(effect, headroom: true, rate: rate)
            check(without > 0 && with < 0, "worst sound through \(name) at \(Int(rate)) Hz: \(db(without)) dB, \(db(with)) with headroom")
        }
    }
    func toneLevel(_ e: EffectProcessor, _ amplitude: Float = 0.25, seconds: Double = 0.1) -> Double {
        var last: [Float] = []
        for block in 0..<Int(seconds * 48_000 / 480) {
            var l = (0..<480).map { amplitude * Float(sin(2 * .pi * 100 * Double(block * 480 + $0) / 48_000)) }, r = l
            e.process(left: &l, right: &r, frames: 480); last = l
        }
        return 20 * log10(Double(last.map { abs($0) }.max()!) / 0.25)
    }
    let e = EffectProcessor(nil, headroom: true, rate: 48_000)
    check(abs(toneLevel(e)) < 0.001, "headroom alone changes nothing")
    e.set(SoundEffect(crossfeed: strong), headroom: true)
    check(abs(toneLevel(e, seconds: 1) + 3) < 0.05, "crossfeed on: 3 dB quieter")
    var l = [Float](), r = l
    for _ in 0..<100 { l = [Float](repeating: 0.25, count: 480); r = l; e.process(left: &l, right: &r, frames: 480) } // crossfeed's filters settle
    e.set(nil, headroom: true)
    l = [Float](repeating: 0.25, count: 480); r = l
    e.process(left: &l, right: &r, frames: 480)
    check(abs(l[0] - 0.25 * Float(pow(10, -3.0 / 20))) < 0.001 && abs(l[479] - 0.25) < 0.001 && zip(l, l.dropFirst()).allSatisfy { abs($1 - $0) < 0.001 },
          "crossfeed off: back to full level within one audio cycle, without a jump")
    check(abs(toneLevel(e)) < 0.001 && !e.hasPaused, "crossfeed off: full level while it plays")
    _ = toneLevel(e, 0, seconds: 1.9); check(!e.hasPaused, "1.9 seconds of silence isn't a pause yet")
    _ = toneLevel(e, 0, seconds: 0.3); check(e.hasPaused && abs(toneLevel(e)) < 0.001, "2 seconds are")
    e.set(SoundEffect(crossfeed: strong), headroom: true); _ = toneLevel(e, seconds: 1); e.set(SoundEffect(isMono: true), headroom: true)
    _ = toneLevel(e, seconds: 0.01)
    check(abs(toneLevel(e)) < 0.001, "Mono after crossfeed: full level too")
    e.set(SoundEffect(isMono: true), headroom: false)
    check(abs(toneLevel(e)) < 0.001, "headroom off: full level")
    e.set(SoundEffect(crossfeed: strong), headroom: false)
    check(toneLevel(e, seconds: 1) > -0.1, "crossfeed without headroom: not quieter")
}
do { // Limiter
    func noise(_ n: Int) -> [Float] { (0..<n).map { _ in Bool.random() ? 1 : -1 } }
    for rate in [24_000.0, 48_000, 192_000] {
        for size in [64, 256, 512, 4096] {
            let limiter = BoostLimiter(sampleRate: rate)
            var top: Float = 0, early: Float = 1, late: Float = 1, first: Float = 0
            for block in 0..<200 {
                var l = noise(size), r = noise(size)
                limiter.process(left: &l, right: &r, frames: size, gain: block < 20 ? 1 : block < 120 ? 2 : 1)
                let peak = (l + r).map { abs($0) }.max()!
                if block < 20 { first = max(first, peak); early = max(early, limiter.reduction) } else { top = max(top, peak) }
                if block == 119 { late = limiter.reduction }
            }
            check(top <= 1.00001 && first == 1 && early == 1 && late > 2, "a jump from 100% to 200% at \(Int(rate)) Hz, \(size) at a time: highest \(String(format: "%.4f", top))")
        }
    }
    let limiter = BoostLimiter(sampleRate: 48_000)
    var l = noise(2048), r = noise(2048)
    limiter.process(left: &l, right: &r, frames: 2048, gain: 2)
    check((l + r).map { abs($0) }.max()! <= 0.9661, "an app that starts boosted is limited from its first sample")
    let quiet = BoostLimiter(sampleRate: 48_000)
    for _ in 0..<50 {
        l = (0..<480).map { 0.2 * Float(sin(2 * .pi * 100 * Double($0) / 48_000)) }; r = l
        quiet.process(left: &l, right: &r, frames: 480, gain: 2)
    }
    check(quiet.reduction == 1 && abs(l.map { abs($0) }.max()! - 0.4) < 1e-4, "quiet sound gets the whole boost, and no warning")
}
do { // Warnings
    var held = HeldPeak(sampleRate: 48_000)
    held.update(1.01, frames: 480); check(held.value == 1, "less than 0.1 dB isn't shown")
    held.update(1.4, frames: 480); held.update(1.2, frames: 480); check(held.value == 1.4, "keeps the highest")
    for _ in 0..<199 { held.update(1, frames: 480) }; check(held.value == 1.4, "still lit just before 2 seconds")
    held.update(0.5, frames: 480); check(held.value == 1, "out after 2 seconds")
    var over = HeldPeak(sampleRate: 48_000, from: HeldPeak.smallestOver)
    over.update(1.058, frames: 480); check(over.value == 1, "an over below 0.5 dB gives no warning")
    over.update(1.0593, frames: 480); check(over.value > 1, "0.5 dB does")
    var clip = HeldPeak(sampleRate: 48_000, from: HeldPeak.rounding)
    clip.update(1.00001, frames: 480); check(clip.value == 1, "rounding isn't an over")
    clip.update(1.0002, frames: 480); check(clip.value > 1, "0.002 dB is")
    clip.reset(); check(clip.value == 1, "forgotten when the effect changes")
}
do { // Covering a gap never goes over
    var top: Float = 0
    for _ in 0..<50 {
        let filler = GapFiller(sampleRate: 48_000)
        var l = (0..<9600).map { _ in Float.random(in: -1...1) > 0 ? Float(1) : -1 }, r = l
        for i in 6000..<7200 { l[i] = 0; r[i] = 0 }
        filler.process(left: &l, right: &r, frames: 9600, fill: true)
        top = max(top, (l + r).map { abs($0) }.max()!)
    }
    check(top <= 1, "a covered gap stays within full scale")
}
/// Runs the buffer with simulated clocks: `ppm` is how much faster the source runs, `jitter` how late callbacks may come.
func simulate(_ source: Double, _ output: Double, ppm: Double, seconds: Double, jitter: Double = 0.0015) -> (sound: [Float], underruns: Int, delays: [Double]) {
    let buffer = DriftBuffer(channels: 2, sourceRate: source, outputRate: output)
    let real = source * (1 + ppm / 1e6), f = 1000.0
    var sound: [Float] = [], delays: [Double] = [], piece = [Float](repeating: 0, count: 1024), out = piece
    var n = 0, m = 0, nextWrite = 0.0, nextRead = 0.003
    var started = 0
    while nextRead < seconds {
        if nextWrite <= nextRead {
            for i in 0..<512 { let v = Float(0.1 * sin(2 * .pi * (f / source * Double(n + i)).truncatingRemainder(dividingBy: 1))); piece[2 * i] = v; piece[2 * i + 1] = v }
            // The tap's own time stamps, 8 ms ahead of the callback's end like the real ones.
            buffer.write(piece, frames: 512, at: Double(n) / real, now: nextWrite)
            n += 512; nextWrite = Double(n) / real + 0.003 + Double.random(in: 0...jitter)
        } else {
            if buffer.read(into: &out, frames: 512, now: nextRead, playedAt: Double(m) * 512 / output + 0.014 + Double.random(in: 0...0.00002)) {
                started += 1
                if nextRead > seconds - 12 { for i in 0..<512 { sound.append(out[2 * i]) } }
                delays.append(buffer.delay)
            }
            m += 1; nextRead = Double(m) * 512 / output + 0.003 + Double.random(in: 0...jitter)
        }
    }
    return (sound, buffer.underruns, delays)
}
for (source, output, ppm, seconds) in [(48_000.0, 48_000.0, 0.0, 60.0), (48_000, 48_000, 80, 900), (48_000, 48_000, -80, 900), (44_100, 48_000, 50, 300),
                                       (48_000, 44_100, -50, 300), (96_000, 48_000, 30, 300), (48_000, 24_000, 30, 300), (24_000, 48_000, -30, 300)] {
    let r = simulate(source, output, ppm: ppm, seconds: seconds)
    let x = Array(r.sound.prefix(Int(output) * 10))
    // The tone comes out shifted by the clock difference, so fit that frequency and look at what's left.
    let f = 1000 * (1 + ppm / 1e6)
    var best = 0.0, total = 0.0
    let block = Int(output / 10)
    for start in stride(from: 0, to: x.count - block, by: block) {
        var c = 0.0, s = 0.0, e = 0.0
        for i in 0..<block { let p = 2 * .pi * f / output * Double(i), v = Double(x[start + i]); c += v * cos(p); s += v * sin(p) }
        c *= 2 / Double(block); s *= 2 / Double(block)
        for i in 0..<block { let p = 2 * .pi * f / output * Double(i); let d = Double(x[start + i]) - c * cos(p) - s * sin(p); e += d * d }
        best += e; total += (c * c + s * s) / 2 * Double(block)
    }
    let noise = 10 * log10(best / total), tail = r.delays.suffix(200), spread = tail.max()! - tail.min()!
    check(r.underruns == 0 && noise < -75, "\(Int(source)) → \(Int(output)) Hz, clocks \(Int(ppm)) ppm apart, \(Int(seconds)) s: no dropouts, delay \(String(format: "%.1f ms (moves %.2f)", tail.last! * 1000, spread * 1000)), residue \(String(format: "%.0f", noise)) dB")
}
do { // Same clock: bit for bit
    let buffer = DriftBuffer(channels: 2, sourceRate: 48_000, outputRate: 48_000)
    var put: [Float] = [], got: [Float] = [], out = [Float](repeating: 0, count: 1024)
    for k in 0..<2000 {
        let piece = (0..<1024).map { _ in Float.random(in: -1...1) }; put += piece
        let t = Double(k) * 512 / 48_000
        buffer.write(piece, frames: 512, at: t, now: t + 0.003)
        if buffer.read(into: &out, frames: 512, now: t + 0.005, playedAt: t + 0.015) { got += out }
    }
    let first = Array(got.prefix(64)), at = stride(from: 0, to: 20_000, by: 2).first { Array(put[$0..<$0 + 64]) == first }
    check(at.map { Array(put[$0..<$0 + got.count]) == got } == true && got.count > 1_900_000, "same clock and rate passes through bit for bit")
}
do { // Buffer size 512 also doubles the reserve: pieces 6 ms late don't cut the sound any more
    func run(reserve: Double) -> (underruns: Int, delay: Double) {
        let buffer = DriftBuffer(channels: 1, sourceRate: 48_000, outputRate: 48_000, reserve: reserve)
        var out = [Float](repeating: 0, count: 256), delay = 0.0
        let piece = [Float](repeating: 1, count: 256), length = 256.0 / 48_000
        var writes = (0..<600).map { (at: Double($0) * length + length + ($0 == 400 ? 0.006 : 0), n: $0) }
        for m in 0..<590 {
            // Just before a piece 6 ms late comes in. Soon after a piece was due, it would hardly be missed.
            let t = Double(m) * length + 0.005
            while let w = writes.first, w.at <= t { buffer.write(piece, frames: 256, at: Double(w.n) * length, now: w.at); writes.removeFirst() }
            _ = buffer.read(into: &out, frames: 256, now: t, playedAt: t + 0.01)
            if m == 390 { delay = buffer.delay }
        }
        return (buffer.underruns, delay)
    }
    let normal = run(reserve: DriftBuffer.standardReserve), extra = run(reserve: 2 * DriftBuffer.standardReserve)
    check(normal.underruns > 0 && extra.underruns == 0 && abs(extra.delay - normal.delay - 0.004) < 0.001,
          "twice the reserve rides out a piece 6 ms late (\(normal.underruns) dropouts without), for \(String(format: "%.1f", (extra.delay - normal.delay) * 1000)) ms more delay")
}
for size in BufferSize.allCases { // The path at each buffer size, with callbacks up to 1.5 ms late
    let frames = size.rawValue, length = Double(frames) / 48_000
    let buffer = DriftBuffer(channels: 1, sourceRate: 48_000, outputRate: 48_000, reserve: DriftBuffer.standardReserve * size.scale)
    var out = [Float](repeating: 0, count: frames), played = 0, writes = 0, delay = 0.0
    let piece = [Float](repeating: 1, count: frames)
    var next = length
    for m in 0..<4000 {
        let t = Double(m) * length + 0.002
        while next <= t { buffer.write(piece, frames: frames, at: Double(writes) * length, now: next); writes += 1; next = Double(writes + 1) * length + Double.random(in: 0...0.0015) }
        if buffer.read(into: &out, frames: frames, now: t, playedAt: t + length) { played += 1; delay = buffer.delay }
    }
    check(buffer.underruns == 0 && played > 3980, "\(frames) samples: no dropouts, \(String(format: "%.1f", delay * 1000)) ms in the buffer")
}
do { // The capture skips 18 ms: the sound after it is still in time, with no extra delay
    let buffer = DriftBuffer(channels: 1, sourceRate: 48_000, outputRate: 48_000)
    var out = [Float](repeating: 0, count: 512), sent = 0, ok = true, zeros = 0, before = 0.0
    var writes: [(Double, Int)] = (0..<400).map { (Double($0) * 512 / 48_000 + 0.003 + ($0 >= 100 ? 0.018 : 0), $0) }
    for m in 0..<390 {
        let t = Double(m) * 512 / 48_000 + 0.005
        while let w = writes.first, w.0 <= t {
            let start = w.1 * 512 + (w.1 >= 100 ? 864 : 0)
            buffer.write((0..<512).map { Float(start + $0 + 1) }, frames: 512, at: Double(start) / 48_000, now: w.0); writes.removeFirst()
        }
        if buffer.read(into: &out, frames: 512, now: t, playedAt: t + 0.01) {
            sent += 1
            zeros += out.filter { $0 == 0 }.count
            let shift = out.last! == 0 ? nil : Double(m * 512 + 511) - Double(out.last!)
            if let shift { if before != 0, abs(shift - before) > 1 { ok = false }; before = shift }
        } else if sent > 0 { zeros += 512 }
    }
    check(ok && zeros >= 864 && zeros <= 2100, "a skipped moment stays a short gap (\(zeros) frames for 864) and adds no delay")
}
do { // Pauses, each followed by a late first piece, mustn't add up to a longer delay
    let buffer = DriftBuffer(channels: 1, sourceRate: 48_000, outputRate: 48_000)
    var out = [Float](repeating: 0, count: 512), delays: [Double] = [], n = 0
    for round in 0..<20 {
        let begin = Double(round) * 3
        for k in 0..<100 {
            let t = begin + Double(k) * 512 / 48_000
            buffer.write([Float](repeating: 1, count: 512), frames: 512, at: t, now: t + (k == 0 ? 0.045 : 0.0107)); n += 512
            _ = buffer.read(into: &out, frames: 512, now: t + 0.0115 + (k == 0 ? 0.034 : 0), playedAt: t + 0.022 + (k == 0 ? 0.034 : 0))
        }
        delays.append(buffer.delay)
    }
    check(delays[0] > 0.01 && abs(delays.last! - delays[0]) < 0.004, "20 pauses leave the delay at \(String(format: "%.1f, then %.1f ms", delays[0] * 1000, delays.last! * 1000))")
}
do { // The output rests as well, and stops a little before the capture does: that sound mustn't stay in the buffer
    let buffer = DriftBuffer(channels: 1, sourceRate: 48_000, outputRate: 48_000)
    var out = [Float](repeating: 0, count: 512), delays: [Double] = []
    for round in 0..<10 {
        for k in 0..<200 {
            let t = Double(round) * 10 + Double(k) * 512 / 48_000
            buffer.write([Float](repeating: 1, count: 512), frames: 512, at: t, now: t + 0.0107)
            if k < 198 { _ = buffer.read(into: &out, frames: 512, now: t + 0.0115, playedAt: t + 0.022) }
        }
        delays.append(buffer.delay)
    }
    check(delays[0] > 0.01 && abs(delays.last! - delays[0]) < 0.002, "10 rests leave the delay at \(String(format: "%.1f, then %.1f ms", delays[0] * 1000, delays.last! * 1000))")
}
do { // Saved profiles
    let band = EQProfile.Band(kind: .peak, frequency: 1000, gain: 3, q: 1)
    var s = DeviceEffectsFile.Setting()
    let a = s.add(EQProfile(name: "Warm", preamp: -3, bands: [band])), b = s.add(EQProfile(name: "warm", preamp: -4, bands: [band]))
    let c = s.add(EQProfile(name: "Flat", preamp: 0, bands: [band]))
    check(s.chosenID == a && !s.isEQOn && s.profiles.map(\.profile.name) == ["Warm", "warm 2", "Flat"], "the first profile is chosen but off, and names stay unique")
    s.rename(c, to: " Warm "); check(s.profiles[2].profile.name == "Warm 3", "renaming to a taken name")
    s.rename(c, to: "Warm 3"); check(s.profiles[2].profile.name == "Warm 3", "renaming to its own name")
    s.rename(c, to: "  "); check(s.profiles[2].profile.name == "Warm 3", "an empty name changes nothing")
    s.isEQOn = true; s.remove(b); check(s.isEQOn && s.chosenID == a, "removing another profile leaves EQ on")
    s.remove(a); check(!s.isEQOn && s.chosenID == c, "removing the chosen one turns EQ off and chooses the next")
    s.isEQOn = true; s.remove(c); check(!s.isEQOn && s.chosenID == nil && s.chosen == nil, "removing the last one")
    for (from, to) in [("AirPods Max ParametricEQ", "AirPods Max"), ("HD 600_parametric_eq", "HD 600"), ("ParametricEQ", "ParametricEQ"), ("Studio", "Studio")] {
        check(EQProfile.shortName(from) == to, "\(from) is called \(EQProfile.shortName(from))") }

    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), file = folder.appending(path: "a/b.json")
    let suite = "checks.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
    defer { try? FileManager.default.removeItem(at: folder); defaults.removePersistentDomain(forName: suite) }
    check(DeviceEffectsFile.load(from: file, defaults: defaults).isEmpty && !FileManager.default.fileExists(atPath: file.path), "nothing saved yet")
    // Exactly how the first test build saved it.
    let old = #"{"uid-1":{"isMono":true,"isEQOn":true,"name":"Headphones","profile":{"name":"AirPods Max ParametricEQ","preamp":-6.5,"bands":[{"kind":"lowShelf","frequency":105,"gain":4,"q":0.7}]}},"uid-2":{"isMono":true,"isEQOn":false,"name":"Speakers"}}"#
    defaults.set(Data(old.utf8), forKey: "deviceEffects")
    let moved = DeviceEffectsFile.load(from: file, defaults: defaults), one = moved["uid-1"]
    check(one?.isMono == true && one?.isEQOn == true && one?.chosen == EQProfile(name: "AirPods Max", preamp: -6.5, bands: [.init(kind: .lowShelf, frequency: 105, gain: 4, q: 0.7)])
          && moved["uid-2"]?.isMono == true && moved["uid-2"]?.profiles.isEmpty == true, "the test build's profile is carried over")
    check(defaults.data(forKey: "deviceEffects") != nil, "and stays in the old place too")
    defaults.removeObject(forKey: "deviceEffects")
    check(DeviceEffectsFile.load(from: file, defaults: defaults) == moved, "reads back what it saved")
    // Exactly how 0.5.0 saved it, before crossfeed.
    try! Data(#"{"uid-9":{"chosenID":"6F9619FF-8B86-D011-B42D-00C04FC964FF","isEQOn":true,"isMono":false,"name":"Headphones","profiles":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","profile":{"bands":[{"frequency":105,"gain":4,"kind":"lowShelf","q":0.7}],"name":"Flat","preamp":-6}}]}}"#.utf8).write(to: file)
    var kept = DeviceEffectsFile.load(from: file, defaults: defaults)
    check(kept["uid-9"]?.chosen?.name == "Flat" && kept["uid-9"]?.isEQOn == true && kept["uid-9"]?.isCrossfeedOn == false, "EQs saved by 0.5.0 are still there")
    kept["uid-9"]?.crossfeedID = "strong"; kept["uid-9"]?.isCrossfeedOn = true
    try! DeviceEffectsFile.save(kept, to: file)
    check(DeviceEffectsFile.load(from: file, defaults: defaults) == kept, "crossfeed is saved and read back")
    try! Data("{broken".utf8).write(to: file)
    check(DeviceEffectsFile.load(from: file, defaults: defaults).isEmpty
          && FileManager.default.fileExists(atPath: folder.appending(path: "a/Device Effects (unreadable).json").path), "a damaged file is put aside, not lost")
}
do { // Short names in menus
    for name in ["MacBook Pro Microphone", "MacBook Pro Speakers", "Alexandra Morgan's AirPods", "Jordan Taylor’s AirPods Pro", "Alexandra Montgomery’s AirPods", "ヘッドフォン", ""] {
        check(ShortName.shorten(name) == name, "stays whole: \(name) (\(Int(ShortName.width(name))) pt)")
    }
    for name in ["Logitech G PRO X 2 LIGHTSPEED Wireless Gaming Headset", "ロジクール ワイヤレス ゲーミング ヘッドセット プロ エックス ツー",
                 "罗技专业级无线游戏耳机麦克风套装第二代特别版黑色款", "👨‍👩‍👧‍👦👩🏽‍🚀🇨🇦👨‍👩‍👧‍👦👩🏽‍🚀🇨🇦👨‍👩‍👧‍👦👩🏽‍🚀🇨🇦👨‍👩‍👧‍👦👩🏽‍🚀🇨🇦👨‍👩‍👧‍👦👩🏽‍🚀🇨🇦", String(repeating: "e\u{301}", count: 60)] {
        for limit in [ShortName.line, 120] {
            let short = ShortName.shorten(name, to: limit), ends = short.components(separatedBy: "…"), all = Array(name)
            let whole = ends.count == 2 && all.starts(with: Array(ends[0])) && all.reversed().starts(with: Array(ends[1]).reversed())
            check(whole && ShortName.width(short) <= limit && ShortName.width(short) > limit * 0.7, "\(short) fits \(Int(limit)) pt, cut between characters")
        }
    }
    let similar = ["Logitech G PRO X 2 LIGHTSPEED Wireless Gaming Headset", "Logitech G PRO X 2 LIGHTSPEED Wireless Studio Gaming Headset", "HomePod"]
    let short = ShortName.shorten(similar)
    check(Set(short).count == 3 && short[2] == "HomePod" && short[0].contains("…"), "similar names stay different: \(short[0]) | \(short[1])")
    check(ShortName.shorten([similar[0], similar[0]])[1] == ShortName.shorten(similar[0]), "the same name twice is shortened the same way")
}
do { // The device an app plays to by itself, while its volume is changed here
    func goes(_ own: OwnOutput, _ main: String, without gone: String? = nil) -> String? { own.destination(main: main) { $0 != gone } }
    var daw = OwnOutput()
    daw.update(devices: ["speakers"], main: "airpods", isPlaying: true, isSettled: true)
    check(goes(daw, "airpods") == "speakers", "an app on its own device stays there")
    check(goes(daw, "airpods", without: "speakers") == "airpods" && goes(daw, "airpods") == "speakers", "its device unplugged: main output, then back")
    daw.update(devices: [""], main: "airpods", isPlaying: true, isSettled: true)
    check(goes(daw, "airpods") == "speakers", "a device that's gone doesn't change what was chosen")
    daw.update(devices: ["speakers"], main: "speakers", isPlaying: true, isSettled: true)
    check(goes(daw, "airpods") == "speakers", "stays there when the main output was the same for a while")
    daw.update(devices: ["interface"], main: "airpods", isPlaying: true, isSettled: true)
    check(goes(daw, "airpods") == "interface", "follows when another device is chosen in the app")
    daw.update(devices: ["airpods"], main: "airpods", isPlaying: true, isSettled: true)
    check(goes(daw, "tv") == "tv", "follows the main output once the app does")

    var player = OwnOutput()
    player.update(devices: ["airpods"], main: "airpods", isPlaying: true, isSettled: true)
    player.update(devices: ["airpods"], main: "speakers", isPlaying: true, isSettled: false)
    check(goes(player, "speakers") == "speakers", "an app that follows isn't sent back just after the output changed")
    player.update(devices: ["airpods"], main: "speakers", isPlaying: false, isSettled: true)
    check(goes(player, "speakers") == "speakers", "nor while it's silent and still reports the old device")
    player.update(devices: ["speakers", "tv"], main: "speakers", isPlaying: true, isSettled: true)
    check(goes(player, "speakers") == "speakers", "several devices: the main output")
    var silent = OwnOutput()
    silent.update(devices: ["speakers"], main: "airpods", isPlaying: false, isSettled: true)
    check(goes(silent, "airpods") == "speakers", "a silent app never heard before: the device it reports")
    silent.update(devices: ["airpods"], main: "airpods", isPlaying: true, isSettled: true)
    check(goes(silent, "airpods") == "airpods", "corrected once it plays")
}
do { // Level meter
    var level = MeterLevel()
    level.update(0.5, time: 0, step: 0)
    check(abs(level.bar + 6.02) < 0.01 && level.peak == level.bar, "jumps straight to a peak")
    level.update(0, time: 1, step: 1)
    check(abs(level.bar + 30.02) < 0.01 && abs(level.peak + 6.02) < 0.01, "the bar sinks while the mark holds")
    level.update(0, time: 2.1, step: 0.1)
    check(level.peak < -6.1, "the mark lets go after 2 seconds")
    for i in 0..<100 { level.update(0, time: 3 + Double(i), step: 1) }
    check(level.bar == MeterLevel.silence && level.peak == MeterLevel.silence, "ends at silence")
    check(MeterLevel.position(-200) == 0 && MeterLevel.position(0) == MeterLevel.full && MeterLevel.position(3) == 1 && MeterLevel.position(20) == 1, "0 dB leaves room above it")
    let steps = stride(from: -70.0, through: 8, by: 0.5).map(MeterLevel.position)
    check(zip(steps, steps.dropFirst()).allSatisfy { $0 <= $1 }, "louder is never further left")
    let us = Locale(identifier: "en_US")
    check([-15.2, -10, -9.96, -9.9, -3.5, -0.04, 0, 0.8, -120].map { MeterLevel.text($0, locale: us) } == ["−15", "−10", "−10", "−9.9", "−3.5", "0.0", "0.0", "+0.8", "−∞"], "tenths only near 0")
    check(MeterLevel.text(-3.5, locale: Locale(identifier: "de_DE")) == "−3,5", "the language's decimal comma")
    check(MeterLevel.zone(-2) == .normal && MeterLevel.zone(-1.9) == .high && MeterLevel.zone(0) == .high && MeterLevel.zone(0.1) == .over, "yellow above -2, red above 0")
    check(MeterLevel.zone(0.04) == .high && MeterLevel.zone(0.06) == .over, "red goes by the rounded number, and 0.0 isn't red")
    check(stride(from: -12.0, through: 4, by: 0.01).allSatisfy { (MeterLevel.zone($0) == .over) == MeterLevel.text($0, locale: us).hasPrefix("+") }, "red exactly when the number is above 0")
    let shown = [-1, 0, 0.05, 0.1, 1, 2.5].map { (played: Double) -> String in // as samples, the way the meter gets them
        var level = MeterLevel()
        level.update(Float(pow(10, played / 20)), time: 0, step: 0)
        let isRed = MeterLevel.zone(level.peak) == .over, text = MeterLevel.text(level.peak, locale: us)
        check(isRed == (text.first == "+") && abs(level.peak - played) < 0.0001, "\(played) dB reads \(text), \(isRed ? "red" : "not red")")
        return text
    }
    check([shown[0], shown[1], shown[3], shown[4], shown[5]] == ["−1.0", "0.0", "+0.1", "+1.0", "+2.5"], "samples near and above 0 dB")
}
do { // Apps that skip OpenAux
    var rules = SkipRules()
    func state(_ id: String, daw: Bool = false) -> SkipRules.State { rules.state(of: id, isDAW: daw) }
    check(state("daw", daw: true) == .none && state("game") == .none, "nothing is skipped at first")
    rules.isBypassing = true
    check(state("daw", daw: true) == .bypassed && state("game") == .none, "Bypass DAW skips DAWs only")
    rules.apps = ["game": .always, "recorder": .withBypass, "daw": .always]
    check(state("game") == .excluded && state("recorder") == .bypassed, "excluded apps, and a recording app added by hand")
    check(state("daw", daw: true) == .excluded && !rules.canBypass("daw", isDAW: true), "a DAW that's always excluded has nothing to bypass")
    rules.isBypassing = false
    check(state("game") == .excluded && state("recorder") == .none, "only excluded apps are skipped without the button")
    check(SkipRules.apps(from: rules.saved) == rules.apps, "the list survives saving")
    check(SkipRules.apps(from: ["game": "unknown"]).isEmpty, "an unknown choice from a newer version is left out")
}
print(failures == 0 ? "All checks passed" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
