// Composes a Mac App Store screenshot (2880×1800): wallpaper background, headline, subline, and a
// window capture with rounded corners and shadow, centered below the text.
// Usage: swift scripts/store-screenshot.swift <capture.png> <out.png> <headline> <subline> [wallpaper]
import AppKit

let args = CommandLine.arguments
let capture = NSImage(contentsOfFile: args[1])!
let outPath = args[2], headline = args[3], subline = args[4]
let wallpaperPath = args.count > 5 ? args[5] : "/System/Library/Desktop Pictures/iMac Blue.heic"

let W: CGFloat = 2880, H: CGFloat = 1800
let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
out.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
NSGraphicsContext.current?.imageInterpolation = .high

// Background: wallpaper scaled to fill, darkened so the text reads.
if let wp = NSImage(contentsOfFile: wallpaperPath) {
    let s = max(W / wp.size.width, H / wp.size.height)
    let size = NSSize(width: wp.size.width * s, height: wp.size.height * s)
    wp.draw(in: NSRect(x: (W - size.width) / 2, y: (H - size.height) / 2, width: size.width, height: size.height))
} else {
    NSColor(calibratedRed: 0.08, green: 0.2, blue: 0.5, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: W, height: H).fill()
}
NSGradient(starting: NSColor.black.withAlphaComponent(0.55), ending: NSColor.black.withAlphaComponent(0.05))!
    .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)

// Text.
func draw(_ text: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, top: CGFloat) -> CGFloat {
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: NSColor.white.withAlphaComponent(alpha),
        .paragraphStyle: para,
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    let bounds = str.boundingRect(with: NSSize(width: W - 400, height: 1000), options: [.usesLineFragmentOrigin])
    str.draw(with: NSRect(x: 200, y: H - top - bounds.height, width: W - 400, height: bounds.height),
             options: [.usesLineFragmentOrigin])
    return top + bounds.height
}
var y = draw(headline, size: 104, weight: .bold, alpha: 1, top: 120)
y = draw(subline, size: 50, weight: .regular, alpha: 0.85, top: y + 28)

// Window capture, scaled to fit the space left.
let rep = capture.representations.first!
let cw = CGFloat(rep.pixelsWide), ch = CGFloat(rep.pixelsHigh)
let areaTop = y + 90, areaBottom: CGFloat = 110
let maxW = W - 360, maxH = H - areaTop - areaBottom
let scale = min(maxW / cw, maxH / ch, 1.6)
let rect = NSRect(x: (W - cw * scale) / 2, y: areaBottom + (maxH - ch * scale) / 2, width: cw * scale, height: ch * scale)
let path = NSBezierPath(roundedRect: rect, xRadius: 26, yRadius: 26)
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
shadow.shadowBlurRadius = 60
shadow.shadowOffset = NSSize(width: 0, height: -20)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor.black.setFill()
path.fill()
NSGraphicsContext.restoreGraphicsState()
NSGraphicsContext.saveGraphicsState()
path.addClip()
capture.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
NSGraphicsContext.restoreGraphicsState()
NSColor.white.withAlphaComponent(0.18).setStroke()
path.lineWidth = 2
path.stroke()
NSGraphicsContext.restoreGraphicsState()

// The App Store rejects screenshots with alpha: save as JPEG (no alpha channel).
try! out.representation(using: .jpeg, properties: [.compressionFactor: 0.92])!.write(to: URL(fileURLWithPath: outPath))
