import AppKit

/// Device and profile names for menus, which grow as wide as their longest line. Long names lose their middle, so
/// similar ones can still be told apart: "Logitech G Pro…Headset 2".
enum ShortName {
    /// Room for a name, in points. The same in brackets after other words, so a name that's whole on its own line
    /// is whole there too.
    static let line: CGFloat = 180

    static func width(_ text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 0)]).width
    }

    /// Cuts between whole characters only (a Swift Character is a complete emoji or composed letter).
    static func shorten(_ name: String, to limit: CGFloat = line) -> String {
        guard width(name) > limit * 1.2 else { return name } // losing only a few letters looks odd
        let characters = Array(name)
        // Keeps this many characters in all, half of them at each end.
        func cut(_ count: Int) -> String {
            let start = String(characters.prefix((count + 1) / 2)), end = String(characters.suffix(count / 2))
            return start.trimmingCharacters(in: .whitespaces) + "…" + end.trimmingCharacters(in: .whitespaces)
        }
        var low = 2, high = characters.count - 1
        guard high > low else { return name }
        while low < high {
            let middle = (low + high + 1) / 2
            if width(cut(middle)) <= limit { low = middle } else { high = middle - 1 }
        }
        return cut(low)
    }

    /// The names of one menu. Different names that would look the same get more room until they don't.
    static func shorten(_ names: [String], to limit: CGFloat = line) -> [String] {
        var result = names.map { shorten($0, to: limit) }
        for (short, same) in Dictionary(grouping: names.indices, by: { result[$0] }) where Set(same.map { names[$0] }).count > 1 {
            var room = limit
            var longer = same.map { _ in short }
            let different = Set(same.map { names[$0] }).count
            while Set(longer).count < different {
                room += 20
                longer = same.map { shorten(names[$0], to: room) }
            }
            for (index, name) in zip(same, longer) { result[index] = name }
        }
        return result
    }

    /// Short version of each name, by its full name.
    static func map(_ names: [String], to limit: CGFloat = line) -> [String: String] {
        let all = Array(Set(names)).sorted()
        return Dictionary(uniqueKeysWithValues: zip(all, shorten(all, to: limit)))
    }
}
