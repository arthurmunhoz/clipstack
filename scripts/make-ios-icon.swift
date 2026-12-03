// Renders the iPhone app icon (1024 px, full-bleed, no alpha): same gradient and symbol as the Mac icon.
import AppKit

let out = CommandLine.arguments[1]
let px = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let s = CGFloat(px)
NSGradient(starting: NSColor(calibratedRed: 0.36, green: 0.42, blue: 0.98, alpha: 1),
           ending: NSColor(calibratedRed: 0.62, green: 0.32, blue: 0.93, alpha: 1))!
    .draw(in: NSRect(x: 0, y: 0, width: s, height: s), angle: -60)
let config = NSImage.SymbolConfiguration(pointSize: s * 0.5, weight: .semibold)
    .applying(.init(paletteColors: [NSColor(calibratedRed: 0.5, green: 0.38, blue: 0.96, alpha: 1), .white]))
if let sym = NSImage(systemSymbolName: "list.clipboard.fill", accessibilityDescription: nil)?
    .withSymbolConfiguration(config) {
    let sz = sym.size
    sym.draw(in: NSRect(x: (s - sz.width) / 2, y: (s - sz.height) / 2, width: sz.width, height: sz.height))
}
NSGraphicsContext.restoreGraphicsState()
// The tile is fully opaque; drop the alpha channel (App Store icons must not have one) via JPEG round-trip.
let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("clipstack-icon.jpg")
try! rep.representation(using: .jpeg, properties: [.compressionFactor: 1.0])!.write(to: tmp)
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
p.arguments = ["-s", "format", "png", tmp.path, "--out", out]
p.standardOutput = FileHandle.nullDevice
try! p.run()
p.waitUntilExit()
