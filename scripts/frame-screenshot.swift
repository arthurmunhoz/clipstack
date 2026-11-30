// Gives a raw window capture rounded corners and a soft drop shadow, like a real macOS window.
// Usage: swift scripts/frame-screenshot.swift <in.png> <out.png>
import AppKit

let input = NSImage(contentsOfFile: CommandLine.arguments[1])!
let rep = input.representations.first!
let w = CGFloat(rep.pixelsWide), h = CGFloat(rep.pixelsHigh)
let scale = w / input.size.width          // 2 for Retina captures
let radius = 12 * scale, pad = 40 * scale

let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w + 2 * pad), pixelsHigh: Int(h + 2 * pad),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
let rect = NSRect(x: pad, y: pad, width: w, height: h)
let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowBlurRadius = 18 * scale
shadow.shadowOffset = NSSize(width: 0, height: -6 * scale)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor.black.setFill()
path.fill()
NSGraphicsContext.restoreGraphicsState()

path.addClip()
input.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
NSColor.white.withAlphaComponent(0.12).setStroke()
path.lineWidth = scale
path.stroke()
NSGraphicsContext.restoreGraphicsState()

try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
