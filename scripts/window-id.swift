// Prints the on-screen window ID of the given demo process (used by screenshots.sh): its front window below the menus,
// so not the backdrop behind it.
import CoreGraphics
import Foundation

let pid = Int32(CommandLine.arguments[1])!
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
if let w = windows.first(where: { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int ?? 0) <= 100 }),
   let id = w[kCGWindowNumber as String] as? Int {
    print(id)
} else {
    FileHandle.standardError.write("No window for pid \(pid)\n".data(using: .utf8)!)
    exit(1)
}
