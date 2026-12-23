import CoreAudio
import Foundation

/// A running per-app route.
protocol Route: AnyObject {
    var outputUID: String { get }
    func start() throws
    func stop()
}
