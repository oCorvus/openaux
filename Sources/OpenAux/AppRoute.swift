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

/// Captures one app's audio with a Core Audio process tap and plays it on a chosen output device.
///
/// The app keeps playing to whatever device it was set to (for a DAW: its own audio settings),
/// but that audio is muted and redirected here. Because the app never changes device, switching
/// outputs can't make it stop or crash. No driver is installed: everything is torn down on `stop()`.
final class AppRoute: Route {
    static let uidPrefix = AppInfo.bundleID + ".route."

    let outputUID: String
    private let processObjectIDs: [AudioObjectID]
    private static let maxFrames = 8192
    // Preallocated scratch for the real-time callback: tap L/R.
    private let scratch = UnsafeMutablePointer<Float32>.allocate(capacity: AppRoute.maxFrames * 2)
    // Fade shared with the real-time callback: its level now (written there), the level wanted
    // (written by fadeIn/fadeOut), 1 once the callback has run, seconds left in which
    // gaps are filled, and 1 to start that time over (written by expectGaps).
    private let fade = UnsafeMutablePointer<Float32>.allocate(capacity: 5)
    static let fadeTime = 0.03 // seconds: short enough to feel instant, long enough not to click
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var tapFormat = AudioStreamBasicDescription()

    /// Volume multiplier, owned by RoutingManager and read on the audio thread (0...1).
    private let gain: UnsafeMutablePointer<Float32>

    init(processObjectIDs: [AudioObjectID], outputUID: String, gain: UnsafeMutablePointer<Float32>) {
        self.processObjectIDs = processObjectIDs
        self.outputUID = outputUID
        self.gain = gain
        fade.initialize(repeating: 0, count: 5)
    }

    var isRunning: Bool { fade[2] != 0 }
    func fadeIn() {
        expectGaps()
        fade[1] = 1
    }
    /// macOS is about to move the app itself, which interrupts it once or twice.
    func expectGaps() { fade[4] = 1 }
    func fadeOut() { fade[1] = 0 }

    deinit {
        stop()
        scratch.deallocate()
        fade.deallocate()
    }

    func start() throws {
        // 1. Tap the app. `.muted` silences its normal output while the tap is active,
        //    so you don't hear it twice.
        let description = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        description.uuid = UUID()
        description.muteBehavior = .muted
        description.isPrivate = true
        description.name = "\(AppInfo.name) tap"
        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else { throw RouteError.tap(status) }

        tapFormat = CA.get(tapID, CA.address(kAudioTapPropertyFormat), default: AudioStreamBasicDescription())
            ?? AudioStreamBasicDescription()

        // 2. A private aggregate device = the chosen output + the tap. The output device is the clock;
        //    drift compensation keeps the tap in sync with it.
        let aggregateUID = Self.uidPrefix + UUID().uuidString
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "\(AppInfo.name) Route",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        status = AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregateID)
        guard status == noErr else { stop(); throw RouteError.aggregate(status) }

        // 3. Copy tap input to device output on every audio cycle.
        let tapFormat = self.tapFormat
        let tapStreamCount = max(1, tapFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
                                 ? Int(tapFormat.mChannelsPerFrame) : 1)
        let scratch = self.scratch
        let gain = self.gain
        let fade = self.fade
        let fadeStep = Float32(1 / (Self.fadeTime * (tapFormat.mSampleRate > 0 ? tapFormat.mSampleRate : 48_000)))
        let limiter = BoostLimiter(sampleRate: tapFormat.mSampleRate)
        let filler = GapFiller(sampleRate: tapFormat.mSampleRate)
        status = AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, nil) { _, inInput, _, outOutput, _ in
            AppRoute.render(input: inInput, output: outOutput, tapFormat: tapFormat,
                            tapStreamCount: tapStreamCount, scratch: scratch, filler: filler, limiter: limiter, gain: gain.pointee,
                            fade: fade, fadeStep: fadeStep)
        }
        guard status == noErr, let ioProcID else { stop(); throw RouteError.ioProc(status) }

        // Don't open the output device's own inputs (e.g. the AirPods mic). Using the mic would
        // drop Bluetooth headphones into low-quality call mode.
        disableSubDeviceInputs(ioProcID: ioProcID, tapStreamCount: tapStreamCount)

        status = AudioDeviceStart(aggregateID, ioProcID)
        guard status == noErr else { stop(); throw RouteError.start(status) }
    }

    func stop() {
        if let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            self.ioProcID = nil
        }
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    /// The aggregate lists the output device's input streams first, then the tap's.
    /// Turn off everything but the tap's streams for our IO proc.
    private func disableSubDeviceInputs(ioProcID: AudioDeviceIOProcID, tapStreamCount: Int) {
        let streams = CA.getArray(
            aggregateID, CA.address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput),
            of: AudioStreamID.self)
        guard streams.count > tapStreamCount else { return }

        let count = streams.count
        let headerSize = MemoryLayout<UnsafeMutableRawPointer>.size + MemoryLayout<UInt32>.size
        let size = headerSize + count * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<UnsafeMutableRawPointer>.alignment)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(ioProcID, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(count), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
        for i in 0..<count {
            let on: UInt32 = i >= count - tapStreamCount ? 1 : 0
            raw.storeBytes(of: on, toByteOffset: headerSize + i * MemoryLayout<UInt32>.size, as: UInt32.self)
        }
        var addr = CA.address(kAudioDevicePropertyIOProcStreamUsage, scope: kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(aggregateID, &addr, 0, nil, UInt32(size), raw)
    }

    /// Real-time audio callback: no allocations, no locks.
    /// Reads the tap's stereo mix and writes it to the first two
    /// output channels (other channels are silenced).
    private static func render(
        input: UnsafePointer<AudioBufferList>,
        output: UnsafeMutablePointer<AudioBufferList>,
        tapFormat: AudioStreamBasicDescription,
        tapStreamCount: Int,
        scratch: UnsafeMutablePointer<Float32>,
        filler: GapFiller,
        limiter: BoostLimiter,
        gain: Float32,
        fade: UnsafeMutablePointer<Float32>,
        fadeStep: Float32
    ) {
        let inList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outList = UnsafeMutableAudioBufferListPointer(output)

        // Frames this cycle, from the first output buffer.
        guard let first = outList.first else { return }
        let firstChannels = max(1, Int(first.mNumberChannels))
        let frames = min(maxFrames, Int(first.mDataByteSize) / (MemoryLayout<Float32>.size * firstChannels))

        let tapL = scratch, tapR = scratch + maxFrames

        // 1. Tap -> tapL/tapR. Tap streams are the last ones in the input list.
        let firstTap = max(0, inList.count - tapStreamCount)
        let interleaved = tapFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let tapChannels = max(1, Int(tapFormat.mChannelsPerFrame))
        for ch in 0..<2 { // no array here: it could allocate on the audio thread
            let dst = ch == 0 ? tapL : tapR
            let c = min(ch, tapChannels - 1)
            if interleaved {
                if firstTap < inList.count, let data = inList[firstTap].mData?.assumingMemoryBound(to: Float32.self) {
                    let n = Int(inList[firstTap].mDataByteSize) / MemoryLayout<Float32>.size
                    for f in 0..<frames {
                        let i = f * tapChannels + c
                        dst[f] = i < n ? data[i] : 0
                    }
                } else { dst.update(repeating: 0, count: frames) }
            } else {
                let b = firstTap + c
                if b < inList.count, let data = inList[b].mData?.assumingMemoryBound(to: Float32.self) {
                    let n = min(frames, Int(inList[b].mDataByteSize) / MemoryLayout<Float32>.size)
                    dst.update(from: data, count: n)
                    if n < frames { (dst + n).update(repeating: 0, count: frames - n) }
                } else { dst.update(repeating: 0, count: frames) }
            }
        }

        // Just switched: hide the gaps while macOS moves the app itself. Otherwise only listen.
        if fade[4] != 0 {
            fade[4] = 0
            fade[3] = 2
        }
        filler.process(left: tapL, right: tapR, frames: frames, fill: fade[3] > 0)
        if fade[3] > 0 { fade[3] -= Float32(frames) * fadeStep * Float32(fadeTime) }

        // Volume, with the safety limiter when boosted above 100%.
        limiter.process(left: tapL, right: tapR, frames: frames, gain: gain)

        // Fade in or out when outputs are switched.
        let wanted = fade[1]
        var level = fade[0]
        if level != 1 || wanted != 1 {
            for f in 0..<frames {
                level = level < wanted ? min(level + fadeStep, wanted) : max(level - fadeStep, wanted)
                tapL[f] *= level
                tapR[f] *= level
            }
            fade[0] = level
        }
        fade[2] = 1
        let srcL = UnsafePointer(tapL), srcR = UnsafePointer(tapR)

        // 2. Write to the device.
        var channelOffset = 0
        for buffer in outList {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float32.self) else { continue }
            let channels = max(1, Int(buffer.mNumberChannels))
            let bufFrames = min(frames, Int(buffer.mDataByteSize) / (MemoryLayout<Float32>.size * channels))
            for frame in 0..<bufFrames {
                for k in 0..<channels {
                    let global = channelOffset + k
                    let sample = global == 0 ? srcL[frame] : (global == 1 ? srcR[frame] : 0)
                    data[frame * channels + k] = gain > 1 ? min(max(sample, -1), 1) : sample // last-resort guard
                }
            }
            channelOffset += channels
        }
    }
}
