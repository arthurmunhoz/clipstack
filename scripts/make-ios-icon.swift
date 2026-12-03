// Renders the iPhone app icon (1024 px, full-bleed, no alpha): same gradient and symbol as the Mac icon.
import AppKit

let out = CommandLine.arguments[1]
let px = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                           samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let s = CGFloat(px)
NSGradient(starting: NSColor(calibratedRed: 0.36, green: 0.42, blue: 0.98, alpha: 1),
           ending: NSColor(calibratedRed: 0.62, green: 0.32, blue: 0.93, alpha: 1))!
    .draw(in: NSRect(x: 0, y: 0, width: s, height: s), angle: -60)
let config = NSImage.SymbolConfiguration(pointSize: s * 0.5, weight: .semibold)
    .applying(.init(paletteColors: [.white]))
if let sym = NSImage(systemSymbolName: "list.clipboard.fill", accessibilityDescription: nil)?
    .withSymbolConfiguration(config) {
    let sz = sym.size
    sym.draw(in: NSRect(x: (s - sz.width) / 2, y: (s - sz.height) / 2, width: sz.width, height: sz.height))
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
