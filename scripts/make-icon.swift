// Renders the Carbonpad icon: a white original sheet over its purple carbon copy, on a carbon-dark tile.
//   swift scripts/make-icon.swift ios iOS/App/Assets.xcassets/AppIcon.appiconset/icon-1024.png  (1024 px, full bleed, no alpha)
//   swift scripts/make-icon.swift mac Mac/AppIcon.icns                                          (rounded tile with margin)
import AppKit

let mode = CommandLine.arguments[1], out = CommandLine.arguments[2]

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

/// Draws the artwork in a 1024-unit square; the caller scales and clips.
func drawArtwork() {
    NSGradient(starting: rgb(40, 42, 58), ending: rgb(18, 19, 28))!
        .draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024), angle: -90)
    let top = NSRect(x: 180, y: 540, width: 664, height: 300)
    let bottom = NSRect(x: 180, y: 184, width: 664, height: 300)
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowBlurRadius = 30; sh.shadowOffset = NSSize(width: 0, height: -12)
    sh.shadowColor = NSColor.black.withAlphaComponent(0.4); sh.set()
    NSColor.white.setFill(); NSBezierPath(roundedRect: top, xRadius: 60, yRadius: 60).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: rgb(92, 107, 250), ending: rgb(158, 82, 237))!
        .draw(in: NSBezierPath(roundedRect: bottom, xRadius: 60, yRadius: 60), angle: -30)
    // Same three lines on both sheets: what you write on one appears on the other.
    func lines(_ r: NSRect, _ color: NSColor, glow: Bool) {
        let t: CGFloat = 40, widths: [CGFloat] = [0.78, 0.92, 0.64]
        let area = r.insetBy(dx: 70, dy: 40)
        let gap = (area.height - 3 * t) / 4
        for i in 0..<3 {
            let y = area.maxY - gap * CGFloat(i + 1) - t * CGFloat(i + 1)
            let lr = NSRect(x: area.minX, y: y, width: area.width * widths[i], height: t)
            NSGraphicsContext.saveGraphicsState()
            if glow {
                let g = NSShadow(); g.shadowBlurRadius = 10; g.shadowOffset = .zero; g.shadowColor = color; g.set()
            }
            color.setFill(); NSBezierPath(roundedRect: lr, xRadius: t / 2, yRadius: t / 2).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    lines(top, rgb(60, 62, 84), glow: false)
    lines(bottom, NSColor.white.withAlphaComponent(0.95), glow: true)
}

func render(_ px: Int, tile: Bool) -> NSBitmapImageRep {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: (tile ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast).rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.current?.imageInterpolation = .high
    let s = CGFloat(px)
    // Mac icons sit on a rounded tile with a ~10% margin (macOS grid); iOS gets the full square.
    let inset = tile ? s * 0.1 : 0
    let size = s - 2 * inset
    if tile {
        NSBezierPath(roundedRect: NSRect(x: inset, y: inset, width: size, height: size),
                     xRadius: size * 0.225, yRadius: size * 0.225).addClip()
    }
    let t = NSAffineTransform()
    t.translateX(by: inset, yBy: inset)
    t.scale(by: size / 1024)
    t.concat()
    drawArtwork()
    NSGraphicsContext.restoreGraphicsState()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!)
}

if mode == "ios" {
    try! render(1024, tile: false).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
} else {
    let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
    try? FileManager.default.removeItem(at: iconset)
    try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for (scale, suffix) in [(1, ""), (2, "@2x")] {
            try! render(base * scale, tile: true).representation(using: .png, properties: [:])!
                .write(to: iconset.appendingPathComponent("icon_\(base)x\(base)\(suffix).png"))
        }
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    p.arguments = ["-c", "icns", iconset.path, "-o", out]
    try! p.run()
    p.waitUntilExit()
}
