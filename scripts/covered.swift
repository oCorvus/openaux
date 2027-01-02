// Guards the demo's pictures: checks that a plain backdrop hides the whole screen, so that nothing real can be in one or
// show through its glass. Run just before and just after each capture (by take in shots.sh). Says what's wrong and fails if
// a display isn't covered from edge to edge, a demo window is behind the backdrop, or another app's window is in front of it.
// Usage: covered <process ID of the demo> <process ID of the backdrop that stays up between pictures>
import CoreGraphics
import Foundation

func fail(_ text: String) -> Never { FileHandle.standardError.write(("not covered: " + text + "\n").data(using: .utf8)!); exit(1) }

let demo = Int32(CommandLine.arguments[1])!, backdrop = Int32(CommandLine.arguments[2])!
let backdropLevels = 97...98 // as in Demo.swift: the one that stays up, and the demo's own right behind its windows
struct Window { let pid: Int32, layer: Int, frame: CGRect, alpha: Double, owner: String }
// Front to back.
let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).map {
    Window(pid: $0[kCGWindowOwnerPID as String] as? Int32 ?? 0, layer: $0[kCGWindowLayer as String] as? Int ?? 0,
           frame: CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary)!,
           alpha: $0[kCGWindowAlpha as String] as? Double ?? 1, owner: $0[kCGWindowOwnerName as String] as? String ?? "another app")
}
func isBackdrop(_ w: Window) -> Bool { [demo, backdrop].contains(w.pid) && backdropLevels.contains(w.layer) && w.alpha == 1 }

var count: UInt32 = 0, displays = [CGDirectDisplayID](repeating: 0, count: 16)
CGGetActiveDisplayList(16, &displays, &count)
guard count > 0 else { fail("no display found") }
guard windows.contains(where: isBackdrop) else { fail("the backdrop isn't up") }
for pid in Set([demo, backdrop]) {
    for display in displays.prefix(Int(count)).map(CGDisplayBounds) where !windows.contains(where: { $0.pid == pid && isBackdrop($0) && $0.frame.contains(display) }) {
        fail("the backdrop doesn't cover the whole display \(display)")
    }
}
let shown = windows.enumerated().filter { $0.element.pid == demo && !isBackdrop($0.element) }
guard !shown.isEmpty else { fail("no demo window") }
let front = windows.firstIndex(where: isBackdrop)!
if let behind = shown.first(where: { $0.offset > front }) { fail("a demo window is behind the backdrop: \(behind.element.frame)") }
// The mouse pointer is a window too, but never in these pictures.
let area = shown.map(\.element.frame).reduce(CGRect.null) { $0.union($1) }, pointer = Int(CGWindowLevelForKey(.cursorWindow))
if let other = windows[..<front].first(where: { ![demo, backdrop].contains($0.pid) && $0.alpha > 0 && $0.layer < pointer && $0.frame.intersects(area) }) {
    fail("a window of \(other.owner) is in front of the backdrop, at \(other.frame)")
}
