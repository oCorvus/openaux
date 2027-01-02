import AudioToolbox
import CoreAudio
import Foundation

/// Thin, typed wrappers around the Core Audio C API.
enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func has(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> Bool {
        var a = addr
        return AudioObjectHasProperty(object, &a)
    }

    static func get<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, default value: T) -> T? {
        var a = addr
        var result = value
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &a, 0, nil, &size, &result)
        return status == noErr ? result : nil
    }

    @discardableResult
    static func set<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ value: T) -> OSStatus {
        var a = addr
        var v = value
        return AudioObjectSetPropertyData(object, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v)
    }

    static func isSettable(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> Bool {
        var a = addr
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(object, &a, &settable) == noErr && settable.boolValue
    }

    static func getArray<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, of _: T.Type) -> [T] {
        var a = addr
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, buffer) == noErr else { return [] }
        // `size` now holds what was actually written, which can be less if a device or app just went away.
        let count = Int(size) / MemoryLayout<T>.stride
        let typed = buffer.bindMemory(to: T.self, capacity: count)
        return Array(UnsafeBufferPointer(start: typed, count: count))
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value) == noErr,
              let cf = value?.takeRetainedValue() else { return nil }
        return cf as String
    }
}

extension CA {
    /// Don't open the output device's own inputs (e.g. an interface's or the AirPods mic). Using the mic would
    /// drop Bluetooth headphones into low-quality call mode.
    static func disableInputs(of device: AudioObjectID, for proc: AudioDeviceIOProcID) {
        let count = getArray(device, address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput),
                                of: AudioStreamID.self).count
        guard count > 0 else { return }
        let headerSize = MemoryLayout<UnsafeMutableRawPointer>.size + MemoryLayout<UInt32>.size
        let size = headerSize + count * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<UnsafeMutableRawPointer>.alignment)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(proc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(count), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
        for i in 0..<count { raw.storeBytes(of: UInt32(0), toByteOffset: headerSize + i * MemoryLayout<UInt32>.size, as: UInt32.self) }
        var address = address(kAudioDevicePropertyIOProcStreamUsage, scope: kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(size), raw)
    }

    /// Asks for shorter pieces of sound, if the device allows them. Never makes them longer.
    static func setCycle(_ seconds: Double, of device: AudioObjectID, rate: Double, canGrow: Bool = false) {
        let range = get(device, address(kAudioDevicePropertyBufferFrameSizeRange), default: AudioValueRange())
        var frames: UInt32 = 32
        while Double(frames * 2) <= seconds * rate { frames *= 2 }
        frames = max(frames, UInt32(range?.mMinimum ?? 0))
        frames = min(frames, 8192) // the most a route handles at once
        if let most = range?.mMaximum, most > 0 { frames = min(frames, UInt32(most)) }
        let current = get(device, address(kAudioDevicePropertyBufferFrameSize), default: UInt32(0)) ?? 0
        guard frames < current || (canGrow && frames > current) else { return }
        var a = address(kAudioDevicePropertyBufferFrameSize)
        AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames)
    }
}
