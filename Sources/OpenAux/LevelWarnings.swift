import Combine
import Foundation

/// Which apps the limiter is turning down, and on which outputs crossfeed or EQ causes overs. The audio side notes one
/// number for each; this looks at them a few times a second, and only while something could be lit.
final class LevelWarnings: ObservableObject {
    static let shared = LevelWarnings()
    enum Kind { case limiting, over }

    /// By how many dB peaks are turned down at most, by app (bundle ID).
    @Published private(set) var limited: [String: Double] = [:]
    /// How many dB peaks go past full scale at most, by device UID. Only from 0.5 dB.
    @Published private(set) var overs: [String: Double] = [:]
    /// What the menu bar icon shows. A real over matters more than one that was prevented.
    @Published private(set) var kind: Kind?
    /// How far crossfeed or EQ went over at most since it was last changed, in dB, by device UID: any over at all, as
    /// nobody should clip without knowing. 0 is less than 0.1 dB. The menu then suggests headroom.
    @Published private(set) var suggestions: [String: Double] = [:]
    /// Outputs (UIDs) where the suggestion was dismissed. Only until the app quits, so it can't hide clipping for good.
    @Published private(set) var dismissed: Set<String> = []
    private var highest: [String: (effect: SoundEffect, factor: Float)] = [:]
    private var timer: Timer?

    private init() {
        guard Demo.isOn else { return }
        set(limited: Demo.limited, overs: Demo.overs)
        suggestions = Demo.suggestions
    }

    /// Call whenever an app may have been boosted, or crossfeed, EQ or headroom changed.
    func watch() {
        guard !Demo.isOn, timer == nil, RoutingManager.shared.canWarn else { return }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.look() }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common) // also while a slider is dragged
        self.timer = timer
    }

    private func look() {
        let now = RoutingManager.shared.warnings
        set(limited: now.limited.mapValues(Self.decibels), overs: now.overs.mapValues(Self.decibels))
        note(now.clips)
        if kind == nil, !RoutingManager.shared.canWarn { timer?.invalidate(); timer = nil }
    }

    /// Starts again when crossfeed or EQ changes or headroom is on, so the suggestion never blames the wrong one.
    private func note(_ clips: [String: Float]) {
        let effects = DeviceEffects.shared
        highest = highest.filter { !effects.hasHeadroom && effects.effect(for: $0.key) == $0.value.effect }
        for (uid, factor) in clips where !effects.hasHeadroom {
            guard let effect = effects.effect(for: uid), effect.raisesPeaks else { continue }
            highest[uid] = (effect, max(highest[uid]?.factor ?? 1, factor))
        }
        let new = highest.mapValues { $0.factor < HeldPeak.smallest ? 0 : Self.decibels($0.factor) }
        if new != suggestions { suggestions = new }
    }

    func dismissSuggestion(for uid: String) { dismissed.insert(uid) }

    /// Only real changes are published, so nothing is redrawn five times a second.
    private func set(limited: [String: Double], overs: [String: Double]) {
        if limited != self.limited { self.limited = limited }
        if overs != self.overs { self.overs = overs }
        let kind: Kind? = !overs.isEmpty ? .over : !limited.isEmpty ? .limiting : nil
        if kind != self.kind { self.kind = kind }
    }

    /// In steps of 0.1 dB, as shown.
    private static func decibels(_ factor: Float) -> Double { (200 * log10(Double(factor))).rounded() / 10 }

    /// "3.2", or "3,2" where the app's language writes it that way.
    static func text(_ decibels: Double) -> String { CrossfeedPreset.number(decibels) }
}
