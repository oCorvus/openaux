import CoreAudio
import Foundation

/// Finds out whether macOS lets us capture sound. When it doesn't, a tap gives silence instead of an error, which looks
/// just like an app that is paused. So this plays something far too quiet to hear and listens for it itself.
/// Use from the main thread.
final class CaptureCheck {
    enum Result { case allowed, blocked }

    private static let level: Float32 = 1e-6 // -120 dB
    private static let blockedAfter = 2.0 // seconds of playing without hearing it
    private static let waitsFor = 60.0 // seconds in which someone can still answer macOS's question

    let device: AudioObjectID
    private var tapID = AudioObjectID(kAudioObjectUnknown), aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var captureProc: AudioDeviceIOProcID?, outputProc: AudioDeviceIOProcID?
    private var timer: Timer?
    private let heard = UnsafeMutablePointer<Int>.allocate(capacity: 1), played = UnsafeMutablePointer<Int>.allocate(capacity: 1)

    init(device: AudioObjectID) {
        self.device = device
        heard.initialize(to: 0); played.initialize(to: 0)
    }
    deinit { stop(); heard.deallocate(); played.deallocate() }

    /// Calls `result` with `.allowed`, or with `.blocked` and later perhaps still `.allowed`.
    func start(own: AudioObjectID, result: @escaping (Result) -> Void) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: [own])
        description.uuid = UUID(); description.isPrivate = true; description.name = "\(AppInfo.name) check"
        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else { throw RouteError.tap(status) }
        status = AudioHardwareCreateAggregateDevice([
            kAudioAggregateDeviceNameKey: "\(AppInfo.name) Check",
            kAudioAggregateDeviceUIDKey: AppRoute.uidPrefix + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
        ] as [String: Any] as CFDictionary, &aggregateID)
        guard status == noErr else { stop(); throw RouteError.aggregate(status) }

        let heard = heard, played = played
        status = AudioDeviceCreateIOProcIDWithBlock(&captureProc, aggregateID, nil) { _, input, _, _, _ in
            for part in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let data = part.mData?.assumingMemoryBound(to: Float32.self) else { continue }
                for i in 0..<Int(part.mDataByteSize) / 4 where data[i] != 0 { heard.pointee = 1; return }
            }
        }
        guard status == noErr else { stop(); throw RouteError.ioProc(status) }
        status = AudioDeviceCreateIOProcIDWithBlock(&outputProc, device, nil) { _, _, _, output, _ in
            var frames = 0
            for part in UnsafeMutableAudioBufferListPointer(output) {
                guard let data = part.mData?.assumingMemoryBound(to: Float32.self) else { continue }
                let channels = max(1, Int(part.mNumberChannels))
                frames = Int(part.mDataByteSize) / (4 * channels)
                for f in 0..<frames { for c in 0..<channels { data[f * channels + c] = f & 32 == 0 ? Self.level : -Self.level } }
            }
            played.pointee += frames
        }
        guard status == noErr, let outputProc else { stop(); throw RouteError.ioProc(status) }
        CA.disableInputs(of: device, for: outputProc)
        status = AudioDeviceStart(aggregateID, captureProc)
        if status == noErr { status = AudioDeviceStart(device, outputProc) }
        guard status == noErr else { stop(); throw RouteError.start(status) }

        let started = Date(), rate = CA.get(device, CA.address(kAudioDevicePropertyNominalSampleRate), default: Float64(0)) ?? 48_000
        var isBlocked = false
        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            guard let self else { return }
            if heard.pointee != 0 { self.stop(); result(.allowed); return }
            if !isBlocked, Double(played.pointee) > Self.blockedAfter * rate { isBlocked = true; result(.blocked) }
            if Date().timeIntervalSince(started) > Self.waitsFor {
                self.stop()
                if !isBlocked { result(.blocked) }
            }
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        if let outputProc { AudioDeviceStop(device, outputProc); AudioDeviceDestroyIOProcID(device, outputProc) }
        if let captureProc { AudioDeviceStop(aggregateID, captureProc); AudioDeviceDestroyIOProcID(aggregateID, captureProc) }
        outputProc = nil; captureProc = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown); tapID = AudioObjectID(kAudioObjectUnknown)
    }
}
