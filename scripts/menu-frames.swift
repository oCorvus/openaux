// For a demo process with a menu open (used by screenshots.sh): prints the menu's window ID and the part of the
// picture to keep, in points: height, width, top, left. Fails if the menu goes past the sample desktop, since
// real windows would then be next to it.
import CoreGraphics
import Foundation

func fail(_ text: String) -> Never { FileHandle.standardError.write((text + "\n").data(using: .utf8)!); exit(1) }

let pid = Int32(CommandLine.arguments[1])!
let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
    .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }
func frame(_ w: [String: Any]) -> CGRect { CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary)! }
func layer(_ w: [String: Any]) -> Int { w[kCGWindowLayer as String] as? Int ?? 0 }

guard let desktop = windows.first(where: { layer($0) <= 100 }).map(frame) else { fail("no demo window") }
// The demo has to be in front of every real window, or those would show through the menu's glass.
let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
if let real = all.first(where: { ($0[kCGWindowOwnerPID as String] as? Int32) != pid && layer($0) < 100 && frame($0).intersects(desktop) }),
   let ours = all.firstIndex(where: { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && layer($0) <= 100 }),
   let theirs = all.firstIndex(where: { ($0[kCGWindowNumber as String] as? Int) == (real[kCGWindowNumber as String] as? Int) }),
   theirs < ours { fail("a real window is in front of the sample desktop") }
let menus = windows.filter { layer($0) > 100 } // Demo.swift keeps its own windows below menus, which are at 101
guard let menu = menus.first, let id = menu[kCGWindowNumber as String] as? Int else { fail("no open menu") }
for m in menus where !desktop.contains(frame(m)) { fail("the menu goes past the sample desktop: \(frame(m)) in \(desktop)") }

let sample = CGRect(x: desktop.midX - 220, y: desktop.minY, width: 440, height: CGFloat(Double(CommandLine.arguments[2])!))
let keep = menus.reduce(sample) { $0.union(frame($1).insetBy(dx: -24, dy: -24)) }.intersection(desktop).offsetBy(dx: -desktop.minX, dy: -desktop.minY).integral
print(id, Int(keep.height), Int(keep.width), Int(keep.minY), Int(keep.minX))
