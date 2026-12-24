import CoreAudio
import Foundation

/// A running per-app route.
protocol Route: AnyObject {
    var outputUID: String { get }
    func start() throws
    func stop()
    /// True once sound is passing through. A route starts silent, so the old one can play until then.
    var isRunning: Bool { get }
    func fadeIn()
    /// The Mac output changed, so the app's sound may stop for a moment: hide that.
    func expectGaps()
    func fadeOut()
}
