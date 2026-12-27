import AudioToolbox
import CoreAudio
import Foundation

enum RouteError: LocalizedError {
    case tap(OSStatus), aggregate(OSStatus), ioProc(OSStatus), start(OSStatus)

    var errorDescription: String? {
        switch self {
        case .tap(let s):
            return L("Couldn't capture the app's audio (%1$@). In System Settings › Privacy & Security › Screen & System Audio Recording, allow %2$@.", s, AppInfo.name)
        case .aggregate(let s): return L("Couldn't create the routing device (%@).", s)
        case .ioProc(let s): return L("Couldn't set up audio playback (%@).", s)
        case .start(let s): return L("Couldn't start audio playback (%@).", s)
        }
    }
}

/// Captures sound with a Core Audio process tap and plays it on a chosen output device: either one app's sound,
/// or everything else that plays on that device (to apply its EQ or Mono).
///
/// The apps keep playing to whatever device they were set to (for a DAW: its own audio settings),
/// but that sound is muted and redirected here. Because they never change device, switching
/// outputs can't make them stop or crash. No driver is installed: everything is torn down on `stop()`.
///
/// Capturing and playing are two separate audio connections with a `DriftBuffer` in between. One aggregate device
/// for both would be simpler, but macOS then holds the captured sound back by the output's own latency, and
/// Bluetooth headphones would play it a sixth of a second late on top of their usual delay.
final class AppRoute: Route {
    enum Source {
        /// These processes, wherever they play.
        case processes([AudioObjectID])
        /// Everything playing on the output device itself, except these processes. Always leave out our own.
        case device(except: [AudioObjectID])
    }

    static let uidPrefix = AppInfo.bundleID + ".route."
    static let fadeTime = 0.03 // seconds: short enough to feel instant, long enough not to click
    /// With nothing captured for this long, the output device is let go, so the Mac can sleep.
    #if ROUTE_TEST
    static var restAfter = 20.0
    #else
    static let restAfter = 20.0
    #endif

    let outputUID: String
    private let source: Source
    /// Volume multiplier, owned by RoutingManager and read on the audio thread (0...2).
    private let gain: UnsafeMutablePointer<Float32>
    private let state = SharedState()
    private var effect: SoundEffect?
    private var except: [AudioObjectID] = []
    private var connection: Connection?
    private var isStopped = false
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var pendingRestart: DispatchWorkItem?

    init(source: Source, outputUID: String, gain: UnsafeMutablePointer<Float32>, effect: SoundEffect? = nil) {
        self.source = source
        self.outputUID = outputUID
        self.gain = gain
        self.effect = effect
        if case .device(let except) = source { self.except = except }
    }

    deinit { stop() }

    var isRunning: Bool { state.hasPlayed.pointee != 0 }
    func fadeIn() {
        expectGaps()
        state.wanted.pointee = 1
    }
    /// macOS is about to move the app itself, which interrupts it once or twice.
    func expectGaps() { state.gapsExpected.pointee = 1 }
    func fadeOut() { state.wanted.pointee = 0 }

    /// The processes a route for apps captures.
    var processes: [AudioObjectID] { if case .processes(let ids) = source { return ids } else { return [] } }
    /// False while the output device is let go because nothing plays.
    var isActive: Bool { connection?.isActive ?? false }

    /// Changes EQ and Mono while playing, without a click.
    func setEffect(_ new: SoundEffect?) {
        guard new != effect else { return }
        effect = new
        connection?.effects.set(new)
    }

    /// For a device route: apps that got or lost a route of their own, which mustn't be heard twice.
    func setExcept(_ processes: [AudioObjectID]) {
        guard processes != except else { return }
        except = processes
        connection?.setExcept(processes)
    }

    func start() throws {
        let device = try connect()
        // Another sample rate (also when a Bluetooth mic turns on or off) needs new converters.
        listen(device, kAudioDevicePropertyNominalSampleRate)
    }

    private func connect() throws -> AudioObjectID {
        var uid = outputUID as CFString, device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = CA.address(kAudioHardwarePropertyTranslateUIDToDevice)
        AudioObjectGetPropertyData(CA.system, &address, UInt32(MemoryLayout<CFString>.size), &uid, &size, &device)
        guard device != kAudioObjectUnknown else { throw RouteError.aggregate(kAudioHardwareBadDeviceError) }
        let new = Connection(source: source, except: except, device: device, outputUID: outputUID,
                             gain: gain, state: state, effect: effect)
        try new.start { [weak self] in self?.scheduleRestart() }
        let old = connection
        connection = new
        old?.stop()
        return device
    }

    private func listen(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        var address = CA.address(selector)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleRestart() }
        if AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr { listeners.append((object, address, block)) }
    }

    /// Changes come in bursts; a moment later the device has settled.
    private func scheduleRestart(after delay: TimeInterval = 0.1, retries: Int = 5) {
        pendingRestart?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isStopped, self.connection?.isOutdated != false else { return }
            self.state.gapsExpected.pointee = 1
            do { _ = try self.connect() } catch {
                self.connection?.stop() // the apps play by themselves again
                self.connection = nil
                if retries > 0 { self.scheduleRestart(after: 0.5, retries: retries - 1) } // a device can take a moment
            }
        }
        pendingRestart = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func stop() {
        isStopped = true
        pendingRestart?.cancel()
        for (object, address, block) in listeners {
            var a = address
            AudioObjectRemovePropertyListenerBlock(object, &a, .main, block)
        }
        listeners.removeAll()
        connection?.stop()
        connection = nil
    }

    /// Single values shared with the audio thread; each has one writer.
    private final class SharedState {
        let wanted = SharedState.value(), hasPlayed = SharedState.value(), gapsExpected = SharedState.value()
        /// 1 once there was real sound, not just silence. Without permission to capture, macOS only gives silence.
        let hasSound = SharedState.value()
        private static func value() -> UnsafeMutablePointer<Float32> {
            let p = UnsafeMutablePointer<Float32>.allocate(capacity: 1); p.initialize(to: 0); return p
        }
        deinit { wanted.deallocate(); hasPlayed.deallocate(); gapsExpected.deallocate(); hasSound.deallocate() }
    }

    // MARK: -

    /// One tap, its private aggregate device, and one audio connection to the output device.
    private final class Connection {
        private static let maxFrames = 8192
        private let device: AudioObjectID, outputUID: String
        private let state: SharedState, gain: UnsafeMutablePointer<Float32>
        private let description: CATapDescription
        private let isDevice: Bool
        private var tapID = AudioObjectID(kAudioObjectUnknown)
        private var aggregateID = AudioObjectID(kAudioObjectUnknown)
        private var captureProc: AudioDeviceIOProcID?
        private var outputProc: AudioDeviceIOProcID?
        private(set) var effects: EffectProcessor
        private var tapRate = 0.0, deviceRate = 0.0
        private var rateListener: AudioObjectPropertyListenerBlock?

        /// Starts and stops the output, away from the main thread, as a device can take a while to wake up.
        private let queue = DispatchQueue(label: "route", qos: .userInteractive)
        private var wake: DispatchSourceUserDataAdd?
        private var rest: DispatchSourceTimer?
        private var isPlaying = false, isStopped = false // `queue` only
        private let captured = UnsafeMutablePointer<Int>.allocate(capacity: 2) // cycles with sound so far; 1 while the output is off
        private var lastCaptured = 0, quietSince = Date(), startedAt = Date(), soundSince: Date?
        private var except: [AudioObjectID] // `queue` only
        private var hasStopped = false
        private var hasTakenOver = false // `queue` only

        init(source: Source, except: [AudioObjectID], device: AudioObjectID, outputUID: String,
             gain: UnsafeMutablePointer<Float32>, state: SharedState, effect: SoundEffect?) {
            self.device = device; self.outputUID = outputUID; self.gain = gain; self.state = state; self.except = except
            switch source {
            case .processes(let ids):
                isDevice = false
                description = CATapDescription(stereoMixdownOfProcesses: ids)
                // `.muted` silences the apps' normal output while the tap is active, so you don't hear them twice.
                description.muteBehavior = .muted
            case .device:
                isDevice = true
                description = CATapDescription(excludingProcesses: except, deviceUID: outputUID, stream: 0)
                description.muteBehavior = .unmuted // until this route has sound to replace it with: see takeOver
            }
            description.uuid = UUID()
            description.isPrivate = true
            description.name = "\(AppInfo.name) tap"
            deviceRate = CA.get(device, CA.address(kAudioDevicePropertyNominalSampleRate), default: Float64(0)) ?? 0
            effects = EffectProcessor(effect, rate: deviceRate > 0 ? deviceRate : 48_000)
            captured.initialize(repeating: 0, count: 2)
            captured[1] = 1
        }

        deinit { stop(); captured.deallocate() }

        var isActive: Bool { captured[1] == 0 }

        /// The output or the tap has another sample rate than the converters were made for.
        var isOutdated: Bool {
            (CA.get(device, CA.address(kAudioDevicePropertyNominalSampleRate), default: Float64(0)) ?? 0) != deviceRate
                || (CA.get(tapID, CA.address(kAudioTapPropertyFormat), default: AudioStreamBasicDescription())?.mSampleRate ?? 0) != tapRate
        }

        func start(changed: @escaping () -> Void) throws {
            guard deviceRate > 0 else { throw RouteError.aggregate(kAudioHardwareBadDeviceError) }
            // 1. The tap.
            var status = AudioHardwareCreateProcessTap(description, &tapID)
            guard status == noErr else { throw RouteError.tap(status) }
            let format = CA.get(tapID, CA.address(kAudioTapPropertyFormat), default: AudioStreamBasicDescription())
                ?? AudioStreamBasicDescription()
            tapRate = format.mSampleRate
            let isPlanar = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
            guard tapRate > 0, format.mChannelsPerFrame > 0, format.mBitsPerChannel == 32,
                  format.mFormatFlags & kAudioFormatFlagIsFloat != 0 else { stop(); throw RouteError.tap(kAudioHardwareIllegalOperationError) }

            // 2. A private aggregate device with only the tap in it, to read it with. It waits for the first sound.
            status = AudioHardwareCreateAggregateDevice([
                kAudioAggregateDeviceNameKey: "\(AppInfo.name) Route",
                kAudioAggregateDeviceUIDKey: AppRoute.uidPrefix + UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: false, // DriftBuffer does that
                ]],
            ] as [String: Any] as CFDictionary, &aggregateID)
            guard status == noErr else { stop(); throw RouteError.aggregate(status) }

            // 3. Copy the tap into the buffer on every cycle.
            let tapChannels = Int(format.mChannelsPerFrame)
            let buffer = DriftBuffer(channels: tapChannels, sourceRate: tapRate, outputRate: deviceRate)
            let captured = self.captured
            let wake = DispatchSource.makeUserDataAddSource(queue: queue)
            wake.setEventHandler { [weak self] in self?.startOutput() }
            wake.resume()
            self.wake = wake
            let planar = UnsafeMutablePointer<Float32>.allocate(capacity: Self.maxFrames * tapChannels)
            let scratchOwner = Scratch(planar)
            status = AudioDeviceCreateIOProcIDWithBlock(&captureProc, aggregateID, nil) { now, input, inputTime, _, _ in
                _ = scratchOwner
                let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
                guard let first = list.first, let data = first.mData?.assumingMemoryBound(to: Float32.self) else { return }
                let at = HostTime.seconds(inputTime.pointee.mHostTime), time = HostTime.seconds(mach_absolute_time())
                if isPlanar {
                    let frames = min(Self.maxFrames, Int(first.mDataByteSize) / 4)
                    for c in 0..<tapChannels {
                        guard c < list.count, let from = list[c].mData?.assumingMemoryBound(to: Float32.self) else { continue }
                        for f in 0..<frames { planar[f * tapChannels + c] = from[f] }
                    }
                    buffer.write(planar, frames: frames, at: at, now: time)
                } else {
                    buffer.write(data, frames: Int(first.mDataByteSize) / (4 * tapChannels), at: at, now: time)
                }
                let samples = Int(first.mDataByteSize) / 4
                for i in 0..<samples where data[i] != 0 { captured[0] += 1; break }
                if captured[1] != 0 { captured[1] = 0; wake.add(data: 1) }
            }
            guard status == noErr else { stop(); throw RouteError.ioProc(status) }

            // 4. Play the buffer on the output device. Started once there is sound.
            try makeOutput(buffer: buffer, tapChannels: tapChannels)

            let listener: AudioObjectPropertyListenerBlock = { _, _ in changed() }
            var address = CA.address(kAudioTapPropertyFormat)
            if AudioObjectAddPropertyListenerBlock(tapID, &address, .main, listener) == noErr { rateListener = listener }

            status = AudioDeviceStart(aggregateID, captureProc)
            guard status == noErr else { stop(); throw RouteError.start(status) }
        }

        private func makeOutput(buffer: DriftBuffer, tapChannels: Int) throws {
            let renderer = Renderer(buffer: buffer, tapChannels: tapChannels, rate: deviceRate, effects: effects, state: state, gain: gain)
            let status = AudioDeviceCreateIOProcIDWithBlock(&outputProc, device, nil) { _, _, _, output, outputTime in
                renderer.render(output, at: outputTime)
            }
            guard status == noErr, let outputProc else { stop(); throw RouteError.ioProc(status) }
            disableInputs(of: outputProc)
        }

        private func startOutput() {
            guard !isStopped, !isPlaying, let outputProc else { return }
            // Silent until it takes over, also when this replaces a connection that was already playing.
            if isDevice, !hasTakenOver { state.hasSound.pointee = 0; state.wanted.pointee = 0 }
            guard AudioDeviceStart(device, outputProc) == noErr else {
                queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.startOutput() }
                return
            }
            isPlaying = true
            startedAt = Date()
            quietSince = startedAt; lastCaptured = captured[0]
            if isDevice, !hasTakenOver { takeOverWhenReady() }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
            timer.setEventHandler { [weak self] in self?.restIfQuiet() }
            timer.resume()
            rest = timer
        }

        /// The tapped apps stopped: let go of the device until they play again.
        private func restIfQuiet() {
            guard isPlaying, let outputProc else { return }
            // An app that is only paused may play again any moment, so silence alone isn't enough.
            if captured[0] != lastCaptured || isAnyonePlaying { lastCaptured = captured[0]; quietSince = Date(); return }
            guard Date().timeIntervalSince(quietSince) >= AppRoute.restAfter else { return }
            rest?.cancel(); rest = nil
            AudioDeviceStop(device, outputProc)
            isPlaying = false
            // Started again, the aggregate device waits for the next sound.
            AudioDeviceStop(aggregateID, captureProc)
            captured[1] = 1
            AudioDeviceStart(aggregateID, captureProc)
        }

        private var isAnyonePlaying: Bool {
            guard isDevice else { return AudioApp.isPlaying(description.processes) }
            let all = CA.getArray(CA.system, CA.address(kAudioHardwarePropertyProcessObjectList), of: AudioObjectID.self)
            return all.contains { id in
                !except.contains(id) && AudioApp.isPlaying([id])
                    && CA.getArray(id, CA.address(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput), of: AudioObjectID.self).contains(device)
            }
        }

        /// A device route starts silent beside the original sound, and replaces it once it has sound itself. So there's
        /// no pause, and the Mac doesn't go silent if capturing isn't allowed.
        private func takeOverWhenReady() {
            guard !isStopped, isPlaying, !hasTakenOver else { return }
            guard state.hasSound.pointee != 0 else {
                // Often while an app is on but silent, so don't look too often.
                queue.asyncAfter(deadline: .now() + (Date().timeIntervalSince(startedAt) < 2 ? 0.005 : 0.03)) { [weak self] in self?.takeOverWhenReady() }
                return
            }
            // Muting makes macOS skip up to 0.03 s of the capture. With a little sound to go by, GapFiller hides that.
            guard soundSince.map({ Date().timeIntervalSince($0) >= 0.15 }) == true else {
                if soundSince == nil { soundSince = Date() }
                queue.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.takeOverWhenReady() }
                return
            }
            hasTakenOver = true
            state.wanted.pointee = 1
            description.muteBehavior = .muted
            update()
        }

        func setExcept(_ processes: [AudioObjectID]) {
            guard isDevice else { return }
            queue.async { [self] in
                guard !isStopped else { return }
                except = processes
                description.__processes = processes.map { NSNumber(value: $0) }
                update()
            }
        }

        private func update() {
            state.gapsExpected.pointee = 1
            var address = CA.address(kAudioTapPropertyDescription), value = description
            AudioObjectSetPropertyData(tapID, &address, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), &value)
        }

        func stop() {
            guard !hasStopped else { return } // deinit may run on `queue`, which mustn't wait for itself
            hasStopped = true
            queue.sync {
                isStopped = true
                // Hands the sound back first, so the pause is as short as possible.
                if hasTakenOver {
                    description.muteBehavior = .unmuted
                    update()
                }
                rest?.cancel(); rest = nil
                if let outputProc {
                    if isPlaying { AudioDeviceStop(device, outputProc) }
                    AudioDeviceDestroyIOProcID(device, outputProc)
                }
                outputProc = nil
                isPlaying = false
            }
            wake?.cancel()
            if let captureProc {
                AudioDeviceStop(aggregateID, captureProc)
                AudioDeviceDestroyIOProcID(aggregateID, captureProc)
                self.captureProc = nil
            }
            if aggregateID != kAudioObjectUnknown {
                AudioHardwareDestroyAggregateDevice(aggregateID)
                aggregateID = AudioObjectID(kAudioObjectUnknown)
            }
            if tapID != kAudioObjectUnknown {
                if let rateListener {
                    var address = CA.address(kAudioTapPropertyFormat)
                    AudioObjectRemovePropertyListenerBlock(tapID, &address, .main, rateListener)
                }
                rateListener = nil
                AudioHardwareDestroyProcessTap(tapID)
                tapID = AudioObjectID(kAudioObjectUnknown)
            }
        }

        /// Don't open the output device's own inputs (e.g. an interface's or the AirPods mic). Using the mic would
        /// drop Bluetooth headphones into low-quality call mode.
        private func disableInputs(of proc: AudioDeviceIOProcID) {
            let count = CA.getArray(device, CA.address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput),
                                    of: AudioStreamID.self).count
            guard count > 0 else { return }
            let headerSize = MemoryLayout<UnsafeMutableRawPointer>.size + MemoryLayout<UInt32>.size
            let size = headerSize + count * MemoryLayout<UInt32>.size
            let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<UnsafeMutableRawPointer>.alignment)
            defer { raw.deallocate() }
            raw.storeBytes(of: unsafeBitCast(proc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
            raw.storeBytes(of: UInt32(count), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
            for i in 0..<count { raw.storeBytes(of: UInt32(0), toByteOffset: headerSize + i * MemoryLayout<UInt32>.size, as: UInt32.self) }
            var address = CA.address(kAudioDevicePropertyIOProcStreamUsage, scope: kAudioObjectPropertyScopeInput)
            AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(size), raw)
        }
    }

    /// Frees the capture callback's memory together with the callback.
    private final class Scratch {
        let pointer: UnsafeMutablePointer<Float32>
        init(_ pointer: UnsafeMutablePointer<Float32>) { self.pointer = pointer }
        deinit { pointer.deallocate() }
    }

    // MARK: -

    /// The output device's real-time callback: no allocations, no locks.
    private final class Renderer {
        private static let maxFrames = 8192
        private let buffer: DriftBuffer, effects: EffectProcessor, state: SharedState
        private let gain: UnsafeMutablePointer<Float32>
        private let filler: GapFiller, limiter: BoostLimiter
        private let channels: Int
        private let fadeStep: Float32
        private let sound, left, right: UnsafeMutablePointer<Float32>
        private var level: Float32 = 0
        private var fillTime: Float32 = 0

        init(buffer: DriftBuffer, tapChannels: Int, rate: Double, effects: EffectProcessor, state: SharedState,
             gain: UnsafeMutablePointer<Float32>) {
            self.buffer = buffer; self.effects = effects; self.state = state; self.gain = gain
            channels = tapChannels
            filler = GapFiller(sampleRate: rate); limiter = BoostLimiter(sampleRate: rate)
            fadeStep = Float32(1 / (AppRoute.fadeTime * rate))
            sound = .allocate(capacity: Self.maxFrames * tapChannels)
            left = .allocate(capacity: Self.maxFrames); right = .allocate(capacity: Self.maxFrames)
        }
        deinit { sound.deallocate(); left.deallocate(); right.deallocate() }

        func render(_ output: UnsafeMutablePointer<AudioBufferList>, at time: UnsafePointer<AudioTimeStamp>) {
            let list = UnsafeMutableAudioBufferListPointer(output)
            guard let first = list.first else { return }
            let frames = min(Self.maxFrames, Int(first.mDataByteSize) / (4 * max(1, Int(first.mNumberChannels))))
            let isSound = buffer.read(into: sound, frames: frames, now: HostTime.seconds(mach_absolute_time()),
                                      playedAt: HostTime.seconds(time.pointee.mHostTime))
            for f in 0..<frames {
                left[f] = sound[f * channels]
                right[f] = channels > 1 ? sound[f * channels + 1] : sound[f * channels]
            }

            // Just switched: hide the gaps while macOS moves the app itself. Otherwise only listen.
            if state.gapsExpected.pointee != 0 { state.gapsExpected.pointee = 0; fillTime = 2 }
            filler.process(left: left, right: right, frames: frames, fill: fillTime > 0)
            if fillTime > 0 { fillTime -= Float32(frames) * fadeStep * Float32(AppRoute.fadeTime) }

            effects.process(left: left, right: right, frames: frames)
            // Volume, with the safety limiter when boosted above 100%.
            let volume = gain.pointee
            limiter.process(left: left, right: right, frames: frames, gain: volume)

            // Fade in or out when outputs are switched. Channels beyond the first two pass through unchanged.
            let wanted = state.wanted.pointee
            for f in 0..<frames {
                if level != wanted { level = level < wanted ? min(level + fadeStep, wanted) : max(level - fadeStep, wanted) }
                left[f] *= level; right[f] *= level
                if channels > 2 { for c in 2..<channels { sound[f * channels + c] *= level * min(volume, 1) } }
            }
            if isSound { state.hasPlayed.pointee = 1 }
            if state.hasSound.pointee == 0, isSound {
                for i in 0..<frames * channels where sound[i] != 0 { state.hasSound.pointee = 1; break }
            }

            var offset = 0
            for part in list {
                guard let data = part.mData?.assumingMemoryBound(to: Float32.self) else { continue }
                let count = max(1, Int(part.mNumberChannels))
                let n = min(frames, Int(part.mDataByteSize) / (4 * count))
                let isSingle = list.count == 1 && count == 1 // a mono output, such as Bluetooth call mode
                for f in 0..<n {
                    for k in 0..<count {
                        let c = offset + k
                        var sample: Float32 = 0
                        if isSingle { sample = (left[f] + right[f]) * 0.5 }
                        else if c == 0 { sample = left[f] }
                        else if c == 1 { sample = right[f] }
                        else if c < channels { sample = sound[f * channels + c] }
                        data[f * count + k] = volume > 1 ? min(max(sample, -1), 1) : sample // last-resort guard
                    }
                }
                offset += count
            }
            #if ROUTE_TEST
            RouteTest.played?(left, right, frames, time.pointee.mHostTime, buffer)
            #endif
        }
    }
}

#if ROUTE_TEST
/// Lets the audio test see exactly what is played.
enum RouteTest {
    static var played: ((UnsafePointer<Float32>, UnsafePointer<Float32>, Int, UInt64, DriftBuffer) -> Void)?
}
#endif

/// Core Audio's clock in seconds.
enum HostTime {
    private static let scale: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1e9
    }()
    static func prepare() { _ = scale }
    static func seconds(_ ticks: UInt64) -> Double { Double(ticks) * scale }
}
