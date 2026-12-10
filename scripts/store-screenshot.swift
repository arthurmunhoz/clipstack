// Composes an App Store screenshot: wallpaper background, headline, subline, and a capture with
// rounded corners and shadow, centered below the text. Mac (2880×1800) by default; set
// STORE_SIZE=1320x2868 for an iPhone 6.9" screenshot.
// Usage: swift scripts/store-screenshot.swift <capture.png> <out.jpg> <headline> <subline> [wallpaper]
import AppKit

let args = CommandLine.arguments
let capture = NSImage(contentsOfFile: args[1])!
let outPath = args[2], headline = args[3], subline = args[4]
let wallpaperPath = args.count > 5 ? args[5] : "/System/Library/Desktop Pictures/iMac Blue.heic"

let size = (ProcessInfo.processInfo.environment["STORE_SIZE"] ?? "2880x1800").split(separator: "x").map { CGFloat(Double($0)!) }
let W = size[0], H = size[1]
let portrait = H > W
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
    let margin: CGFloat = portrait ? 90 : 200
    let bounds = str.boundingRect(with: NSSize(width: W - 2 * margin, height: 1000), options: [.usesLineFragmentOrigin])
    str.draw(with: NSRect(x: margin, y: H - top - bounds.height, width: W - 2 * margin, height: bounds.height),
             options: [.usesLineFragmentOrigin])
    return top + bounds.height
}
var y = draw(headline, size: portrait ? 100 : 104, weight: .bold, alpha: 1, top: portrait ? 170 : 120)
y = draw(subline, size: portrait ? 50 : 50, weight: .regular, alpha: 0.85, top: y + 28)

// Window capture, scaled to fit the space left.
let rep = capture.representations.first!
let cw = CGFloat(rep.pixelsWide), ch = CGFloat(rep.pixelsHigh)
let areaTop = y + (portrait ? 80 : 90), areaBottom: CGFloat = portrait ? 0 : 110
let maxW = W - (portrait ? 200 : 360), maxH = H - areaTop - areaBottom
let scale = min(maxW / cw, maxH / ch, 1.6)
// Portrait: the phone capture runs off the bottom edge, top aligned under the text.
let rect = portrait
    ? NSRect(x: (W - maxW) / 2, y: H - areaTop - ch * (maxW / cw), width: maxW, height: ch * (maxW / cw))
    : NSRect(x: (W - cw * scale) / 2, y: areaBottom + (maxH - ch * scale) / 2, width: cw * scale, height: ch * scale)
let radius: CGFloat = portrait ? 90 : 26
let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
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
