import Foundation

/// A headphone EQ imported from a ParametricEQ.txt file, the format Equalizer APO and measurement sites use.
struct EQProfile: Codable, Equatable {
    struct Band: Codable, Equatable {
        enum Kind: String, Codable { case peak, lowShelf, highShelf }
        var kind: Kind
        var frequency, gain, q: Double
    }
    var name: String
    var preamp: Double
    var bands: [Band]

    enum ImportError: LocalizedError, Equatable {
        case unreadable, noFilters, tooMany, badLine(Int), unsupported(String, Int)
        var errorDescription: String? {
            switch self {
            case .unreadable: return L("This file isn't text, or it's too large.")
            case .noFilters: return L("There are no EQ filters in this file. Choose a ParametricEQ.txt file.")
            case .tooMany: return L("This file has more than %@ filters.", EQProfile.maxBands)
            case .badLine(let n): return L("Line %@ isn't a valid EQ setting.", n)
            case .unsupported(let kind, let n): return L("Line %1$@ uses a filter type that isn't supported (%2$@).", n, kind)
            }
        }
    }

    static let maxBands = 64
    static let maxFileSize = 256 * 1024

    init(name: String, preamp: Double, bands: [Band]) { self.name = name; self.preamp = preamp; self.bands = bands }

    init(contentsOf url: URL) throws {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= Self.maxFileSize, let data = try? Data(contentsOf: url), data.count <= Self.maxFileSize else { throw ImportError.unreadable }
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard let text = isUTF16 ? String(data: data, encoding: .utf16)
            : String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1), !text.contains("\0") else { throw ImportError.unreadable }
        try self.init(name: Self.shortName(url.deletingPathExtension().lastPathComponent), text: text)
    }

    /// Without the "ParametricEQ" that these files' names end in.
    static func shortName(_ name: String) -> String {
        let short = name.replacingOccurrences(of: "[ _.-]*Parametric[ _-]?EQ[ _.-]*$", with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? (name.isEmpty ? "EQ" : name) : short
    }

    /// Lines look like "Preamp: -6.2 dB" and "Filter 1: ON PK Fc 105 Hz Gain -3.5 dB Q 0.70".
    init(name: String, text: String) throws {
        var preamp = 0.0, bands: [Band] = []
        let lines = text.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: .newlines.union(.init(charactersIn: "\r")))
        // "\r\n" would count twice, so number the lines after joining it.
        let numbered = text.contains("\r\n")
            ? text.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") : lines
        for (index, raw) in numbered.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces), number = index + 1
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let colon = line.firstIndex(of: ":") else { throw ImportError.badLine(number) }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let words = line[line.index(after: colon)...].split(whereSeparator: \.isWhitespace).map(String.init)
            if key == "preamp" {
                guard let first = words.first, let value = Self.number(first), abs(value) <= 60 else { throw ImportError.badLine(number) }
                preamp += value
            } else if key == "filter" || key.hasPrefix("filter ") {
                guard let state = words.first?.uppercased(), state == "ON" || state == "OFF" else { throw ImportError.badLine(number) }
                if state == "OFF" || (words.count > 1 && words[1].uppercased() == "NONE") { continue }
                guard words.count > 1 else { throw ImportError.badLine(number) }
                let kind: Band.Kind
                switch words[1].uppercased() {
                case "PK", "PEQ", "PEAK": kind = .peak
                case "LS", "LSC", "LSQ": kind = .lowShelf
                case "HS", "HSC", "HSQ": kind = .highShelf
                default: throw ImportError.unsupported(String(words[1].prefix(12)), number)
                }
                func value(_ name: String) -> Double? {
                    guard let i = words.firstIndex(where: { $0.lowercased() == name }), i + 1 < words.count else { return nil }
                    return Self.number(words[i + 1])
                }
                let isShelf = kind != .peak
                // Shelves may leave Q out; Equalizer APO then uses this slope.
                let q = value("q") ?? (isShelf && !words.contains { $0.lowercased() == "q" } ? 0.5.squareRoot() : nil)
                guard let frequency = value("fc"), let gain = value("gain"), let q,
                      (1...100_000).contains(frequency), abs(gain) <= 60, (0.01...100).contains(q) else { throw ImportError.badLine(number) }
                bands.append(Band(kind: kind, frequency: frequency, gain: gain, q: q))
                guard bands.count <= Self.maxBands else { throw ImportError.tooMany }
            } else {
                throw ImportError.badLine(number)
            }
        }
        guard !bands.isEmpty else { throw ImportError.noFilters }
        self.init(name: name, preamp: preamp, bands: bands)
    }

    /// "1000", "1,000.5" or "1000,5". Never infinite or not-a-number.
    private static func number(_ text: String) -> Double? {
        var t = text.lowercased()
        for unit in ["hz", "db"] where t.hasSuffix(unit) { t.removeLast(2) }
        if t.contains(".") { t.removeAll { $0 == "," } } else { t = t.replacingOccurrences(of: ",", with: ".") }
        guard t.allSatisfy({ $0.isNumber || "+-.e".contains($0) }), let v = Double(t), v.isFinite else { return nil }
        return v
    }

    // MARK: Filters

    /// Normalized biquad (b0, b1, b2, a1, a2) from the Audio EQ Cookbook. Filters above what the rate can hold are left out.
    static func coefficients(_ band: Band, rate: Double) -> [Double]? {
        guard band.frequency < rate * 0.499 else { return nil }
        let a = pow(10, band.gain / 40), w = 2 * Double.pi * band.frequency / rate
        let c = cos(w), alpha = sin(w) / (2 * band.q), s = 2 * a.squareRoot() * alpha
        let r: [Double]
        switch band.kind {
        case .peak:
            r = [1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a]
        case .lowShelf:
            r = [a * ((a + 1) - (a - 1) * c + s), 2 * a * ((a - 1) - (a + 1) * c), a * ((a + 1) - (a - 1) * c - s),
                 (a + 1) + (a - 1) * c + s, -2 * ((a - 1) + (a + 1) * c), (a + 1) + (a - 1) * c - s]
        case .highShelf:
            r = [a * ((a + 1) + (a - 1) * c + s), -2 * a * ((a - 1) + (a + 1) * c), a * ((a + 1) + (a - 1) * c - s),
                 (a + 1) - (a - 1) * c + s, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - s]
        }
        return [r[0], r[1], r[2], r[4], r[5]].map { $0 / r[3] }
    }

    /// The filters' effect at one frequency in dB, without the preamp.
    func response(at frequency: Double, rate: Double) -> Double {
        let w = 2 * Double.pi * frequency / rate
        return Self.response(bands.compactMap { Self.coefficients($0, rate: rate) }, w)
    }

    private static func response(_ filters: [[Double]], _ w: Double) -> Double {
        filters.reduce(0) { total, k in
            func power(_ x: Double, _ y: Double, _ z: Double) -> Double {
                let re = x + y * cos(w) + z * cos(2 * w), im = y * sin(w) + z * sin(2 * w)
                return re * re + im * im
            }
            return total + 10 * log10(max(1e-30, power(k[0], k[1], k[2])) / max(1e-30, power(1, k[3], k[4])))
        }
    }

    /// The file's preamp, lowered if the filters would still boost some frequency past full scale. Looks at everything
    /// the rate can hold, also what nobody hears, because that clips too.
    func safePreamp(rate: Double) -> Double {
        let filters = bands.compactMap { Self.coefficients($0, rate: rate) }
        var peak = max(0, Self.response(filters, 0), Self.response(filters, .pi))
        func look(_ frequency: Double) { peak = max(peak, Self.response(filters, 2 * .pi * frequency / rate)) }
        for i in 0...700 { look(pow(rate / 2, Double(i) / 700)) } // from 1 Hz, about 50 steps for each octave
        for band in bands where band.frequency < rate * 0.499 { look(band.frequency) }
        return min(preamp, -peak)
    }
}
