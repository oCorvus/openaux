import Combine
import CoreAudio
import Foundation

/// Measures what plays on the Mac's output, for the meter under the volume slider. It listens to a copy of the sound
/// and never changes it, and only while the menu is open. Off until someone turns it on in Settings › General.
final class LevelMeter: ObservableObject {
    static let shared = LevelMeter()
    enum Viewer { case menu, window }

    /// What the meter shows, in dB before the volume. Many outputs don't say how much their volume takes off.
    struct Reading: Equatable {
        var left = MeterLevel.silence, right = MeterLevel.silence
        var leftPeak = MeterLevel.silence, rightPeak = MeterLevel.silence
        var peak: Double { max(leftPeak, rightPeak) }
    }

    @Published var isShown: Bool {
        didSet {
            guard !Demo.isOn else { return }
            UserDefaults.standard.set(isShown, forKey: "levelMeter")
            update()
        }
    }
    /// The bars follow this by themselves, so nothing else in the menu is redrawn 30 times a second.
    let readings = CurrentValueSubject<Reading, Never>(Reading())
    private var reading: Reading {
        get { readings.value }
        set {
            readings.send(newValue)
            let new = MeterLevel.shown(newValue.peak)
            if new != number { number = new }
        }
    }
    /// The number next to the bars, which changes far less often.
    @Published private(set) var number = MeterLevel.silence
    /// macOS doesn't allow capturing, so there's nothing to show.
    @Published private(set) var isBlocked = false

    private var viewers: Set<Viewer> = []
    private var timer: Timer?
    private var tap: MeterTap?
    private var check: CaptureCheck?
    /// Creating and ending a tap can take a moment, and mustn't hold up the menu.
    private let queue = DispatchQueue(label: "meter", qos: .userInitiated)
    private var left = MeterLevel(), right = MeterLevel()
    private var lastTick = 0.0, lastPlan = 0.0
    private var hasHeard = false, silentSince: Double?

    private init() {
        isShown = Demo.isOn ? Demo.showsMeter : UserDefaults.standard.bool(forKey: "levelMeter")
        if Demo.isOn { reading = Demo.meter; isBlocked = Demo.isBlocked }
    }

    func setVisible(_ isVisible: Bool, in viewer: Viewer) {
        if isVisible { viewers.insert(viewer) } else { viewers.remove(viewer) }
        update()
    }

    private func update() {
        guard !Demo.isOn else { return }
        let runs = isShown && !viewers.isEmpty
        guard runs != (timer != nil) else { return }
        if runs {
            left = MeterLevel(); right = MeterLevel(); lastPlan = 0; silentSince = nil
            lastTick = ProcessInfo.processInfo.systemUptime
            let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer, forMode: .common) // also while a slider is dragged
            self.timer = timer
            tick()
        } else {
            timer?.invalidate(); timer = nil
            check?.stop(); check = nil
            replaceTap(with: nil)
            reading = Reading()
        }
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime, step = now - lastTick
        lastTick = now
        if now - lastPlan > 0.3 { lastPlan = now; follow() }

        let (l, r) = tap?.takePeaks() ?? (0, 0)
        left.update(l, time: now, step: step); right.update(r, time: now, step: step)
        if max(l, r) > 0 { hasHeard = true; silentSince = nil; if isBlocked { isBlocked = false } }

        // In steps of 0.1 dB, so the menu isn't redrawn when nothing moves.
        func tenths(_ level: Double) -> Double { (level * 10).rounded() / 10 }
        let new = Reading(left: tenths(left.bar), right: tenths(right.bar), leftPeak: tenths(left.peak), rightPeak: tenths(right.peak))
        if new != reading { reading = new }
    }

    /// Keeps listening to the right sound: after the output, its sample rate or the apps OpenAux handles changed.
    private func follow() {
        guard let device = AudioManager.shared.defaultDevice,
              let source = RoutingManager.shared.audible(on: device.uid) else { return replaceTap(with: nil) }
        let plan = MeterTap.Plan(device: device.id, uid: device.uid, rate: device.sampleRate, source: source)
        if tap?.plan != plan { replaceTap(with: MeterTap(plan)) }
        checkPermission(on: device)
    }

    private func replaceTap(with new: MeterTap?) {
        guard tap != nil || new != nil else { return }
        let old = tap
        tap = new
        queue.async { new?.start(); old?.stop() }
    }

    /// Without permission, macOS gives silence instead of an error. So if apps play but nothing was ever heard, find out.
    private func checkPermission(on device: AudioDevice) {
        guard !hasHeard, check == nil, RoutingManager.shared.apps.contains(where: \.isPlaying) else { silentSince = nil; return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let since = silentSince else { silentSince = now; return }
        guard now - since > 1.5, let own = RoutingManager.ownProcess else { return }
        let check = CaptureCheck(device: device.id)
        self.check = check
        try? check.start(own: own) { [weak self] result in
            guard let self, self.check === check else { return }
            self.isBlocked = result == .blocked
            if result == .allowed { self.hasHeard = true; self.check = nil }
        }
    }
}

/// Listens to what plays on one output device, without muting it, and notes the highest samples on each side.
private final class MeterTap {
    /// What to listen to. Sound that OpenAux takes over is heard where OpenAux plays it, never twice.
    struct Plan: Equatable {
        let device: AudioObjectID, uid: String, rate: Double
        let source: RoutingManager.Audible
    }

    let plan: Plan
    private var tapID = AudioObjectID(kAudioObjectUnknown), aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?

    /// Written on the audio thread, one pair for each piece of sound, and read on the main thread. Long enough for seconds.
    private static let size = 1024
    private let ring = UnsafeMutablePointer<Float32>.allocate(capacity: size * 2)
    private let written = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    private var read = 0

    init(_ plan: Plan) {
        self.plan = plan
        ring.initialize(repeating: 0, count: Self.size * 2)
        written.initialize(to: 0)
    }
    deinit { stop(); ring.deallocate(); written.deallocate() }

    /// Main thread: the highest samples since last time.
    func takePeaks() -> (Float, Float) {
        let end = written.pointee
        OSMemoryBarrier()
        var l: Float32 = 0, r: Float32 = 0
        for i in max(read, end - Self.size / 2)..<max(read, end) {
            l = max(l, ring[i % Self.size * 2]); r = max(r, ring[i % Self.size * 2 + 1])
        }
        read = end
        return (l, r)
    }

    /// Shows nothing if it fails; `follow` tries again when something changes.
    func start() {
        let description: CATapDescription
        switch plan.source {
        case .except(let ids): description = CATapDescription(excludingProcesses: ids, deviceUID: plan.uid, stream: 0)
        case .only(let ids): description = CATapDescription(processes: ids, deviceUID: plan.uid, stream: 0)
        }
        description.uuid = UUID(); description.isPrivate = true; description.name = "\(AppInfo.name) meter"
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr else { return }
        // Only the tap is in it, so this never opens or wakes the output device.
        guard AudioHardwareCreateAggregateDevice([
            kAudioAggregateDeviceNameKey: "\(AppInfo.name) Meter",
            kAudioAggregateDeviceUIDKey: AppRoute.uidPrefix + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: false,
            ]],
        ] as [String: Any] as CFDictionary, &aggregateID) == noErr else { return stop() }

        let ring = ring, written = written
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, nil) { _, input, _, _, _ in
            var l: Float32 = 0, r: Float32 = 0, channel = 0
            for part in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                let channels = max(1, Int(part.mNumberChannels))
                defer { channel += channels }
                guard let data = part.mData?.assumingMemoryBound(to: Float32.self) else { continue }
                // Odd outputs are left and even ones right, on interfaces with more than two.
                for i in 0..<Int(part.mDataByteSize) / 4 {
                    let sample = abs(data[i])
                    if (channel + i % channels) & 1 == 0 { if sample > l { l = sample } } else if sample > r { r = sample }
                }
            }
            if channel == 1 { r = l }
            let n = written.pointee
            ring[n % Self.size * 2] = l; ring[n % Self.size * 2 + 1] = r
            OSMemoryBarrier()
            written.pointee = n + 1
        }
        guard status == noErr, AudioDeviceStart(aggregateID, proc) == noErr else { return stop() }
    }

    func stop() {
        if let proc { AudioDeviceStop(aggregateID, proc); AudioDeviceDestroyIOProcID(aggregateID, proc) }
        proc = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown); tapID = AudioObjectID(kAudioObjectUnknown)
    }
}
