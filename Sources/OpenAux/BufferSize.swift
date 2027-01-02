import Foundation

/// Settings › Advanced › Buffer size: how much sound is captured and played at a time, in samples at 44.1 and 48 kHz.
/// Higher rates use more samples, so the time stays about the same. The reserve in `DriftBuffer` grows along.
enum BufferSize: Int, CaseIterable, Identifiable {
    case standard = 256, large = 512, largest = 1024
    var id: Int { rawValue }
    var scale: Double { Double(rawValue) / Double(BufferSize.standard.rawValue) }
}
