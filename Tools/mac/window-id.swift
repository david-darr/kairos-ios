// Prints "<window number> <width> <height>" for the first normal window of a process, for screencapture -l.
// With --display, prints the main display's size in points instead.
import CoreGraphics
import Foundation

let arguments = CommandLine.arguments
if arguments.count > 1, arguments[1] == "--display" {
    let bounds = CGDisplayBounds(CGMainDisplayID())
    print("Display \(Int(bounds.width))x\(Int(bounds.height)) points")
    exit(0)
}
guard arguments.count > 1, let pid = Int32(arguments[1]) else { exit(2) }
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for window in windows {
    let owner = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
    let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue
    guard owner == pid, layer == 0, let number = (window[kCGWindowNumber as String] as? NSNumber)?.intValue else { continue }
    let bounds = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let width = (bounds["Width"] as? NSNumber)?.intValue ?? 0
    let height = (bounds["Height"] as? NSNumber)?.intValue ?? 0
    print("\(number) \(width) \(height)")
    exit(0)
}
exit(1)
