// App Store "Header and Search Results" creative assets (iOS 27 product page).
// Header: 3840×1646, no text, key art inside the 1646×661 safe area at (1097, 493).
// Search results: 3840×2560, key art inside the 2168×1030 safe area at (836, 765).
// Both PNG without alpha. Usage:
//   swift scripts/creative-assets.swift header <icon.png> <out.png>
//   swift scripts/creative-assets.swift search <icon.png> <iphone-capture.png> <out.png> <headline> <subline>
import AppKit

let args = CommandLine.arguments
let mode = args[1]
let wallpaper = NSImage(contentsOfFile: "/System/Library/Desktop Pictures/iMac Blue.heic")
let brand = NSColor(calibratedRed: 0.42, green: 0.36, blue: 0.95, alpha: 1)

func canvas(_ W: Int, _ H: Int, _ draw: (CGFloat, CGFloat) -> Void) -> NSBitmapImageRep {
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.current?.imageInterpolation = .high
    draw(CGFloat(W), CGFloat(H))
    NSGraphicsContext.restoreGraphicsState()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!)
}

func background(_ W: CGFloat, _ H: CGFloat, darken: CGFloat) {
    if let wp = wallpaper {
        let s = max(W / wp.size.width, H / wp.size.height)
        let sz = NSSize(width: wp.size.width * s, height: wp.size.height * s)
        wp.draw(in: NSRect(x: (W - sz.width) / 2, y: (H - sz.height) / 2, width: sz.width, height: sz.height))
    }
    NSColor.black.withAlphaComponent(darken).setFill()
    NSRect(x: 0, y: 0, width: W, height: H).fill(using: .sourceOver)
}

func shadowed(blur: CGFloat, alpha: CGFloat, dy: CGFloat = -20, _ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow()
    sh.shadowBlurRadius = blur
    sh.shadowOffset = NSSize(width: 0, height: dy)
    sh.shadowColor = NSColor.black.withAlphaComponent(alpha)
    sh.set()
    body()
    NSGraphicsContext.restoreGraphicsState()
}

/// A copied-item card like the app's rows: tinted glyph tile, two text lines, optional pin.
func card(center: NSPoint, width: CGFloat, symbol: String, tint: NSColor, angle: CGFloat, alpha: CGFloat, pinned: Bool) {
    let h = width * 0.34
    NSGraphicsContext.saveGraphicsState()
    let t = NSAffineTransform()
    t.translateX(by: center.x, yBy: center.y)
    t.rotate(byDegrees: angle)
    t.concat()
    let r = NSRect(x: -width / 2, y: -h / 2, width: width, height: h)
    shadowed(blur: 40, alpha: 0.35 * alpha) {
        NSColor.white.withAlphaComponent(0.92 * alpha).setFill()
        NSBezierPath(roundedRect: r, xRadius: h * 0.22, yRadius: h * 0.22).fill()
    }
    let tile = h * 0.56
    let tr = NSRect(x: r.minX + h * 0.22, y: -tile / 2, width: tile, height: tile)
    tint.withAlphaComponent(0.16 * alpha).setFill()
    NSBezierPath(roundedRect: tr, xRadius: tile * 0.24, yRadius: tile * 0.24).fill()
    if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: tile * 0.5, weight: .semibold)) {
        let tinted = NSImage(size: img.size, flipped: false) { rect in
            img.draw(in: rect); tint.withAlphaComponent(alpha).set(); rect.fill(using: .sourceIn); return true
        }
        tinted.draw(in: NSRect(x: tr.midX - img.size.width / 2, y: tr.midY - img.size.height / 2,
                               width: img.size.width, height: img.size.height))
    }
    let lx = tr.maxX + h * 0.2, lw = r.maxX - lx - h * (pinned ? 0.55 : 0.25)
    NSColor(white: 0.15, alpha: 0.55 * alpha).setFill()
    NSBezierPath(roundedRect: NSRect(x: lx, y: h * 0.06, width: lw, height: h * 0.12), xRadius: h * 0.06, yRadius: h * 0.06).fill()
    NSColor(white: 0.15, alpha: 0.25 * alpha).setFill()
    NSBezierPath(roundedRect: NSRect(x: lx, y: -h * 0.2, width: lw * 0.6, height: h * 0.1), xRadius: h * 0.05, yRadius: h * 0.05).fill()
    if pinned, let pin = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: h * 0.2, weight: .bold)) {
        let o = NSColor.systemOrange.withAlphaComponent(alpha)
        let p = NSImage(size: pin.size, flipped: false) { rect in pin.draw(in: rect); o.set(); rect.fill(using: .sourceIn); return true }
        p.draw(at: NSPoint(x: r.maxX - h * 0.42, y: -pin.size.height / 2), from: .zero, operation: .sourceOver, fraction: 1)
    }
    NSGraphicsContext.restoreGraphicsState()
}

func icon(_ path: String, center: NSPoint, size: CGFloat) {
    let img = NSImage(contentsOfFile: path)!
    let r = NSRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
    // Soft brand glow behind the icon.
    let glow = NSGradient(colors: [brand.withAlphaComponent(0.55), brand.withAlphaComponent(0)])!
    glow.draw(fromCenter: center, radius: 0, toCenter: center, radius: size * 1.1, options: [])
    shadowed(blur: 60, alpha: 0.45, dy: -30) {
        NSBezierPath(roundedRect: r, xRadius: size * 0.225, yRadius: size * 0.225).addClip()
        img.draw(in: r)
    }
}

func save(_ rep: NSBitmapImageRep, _ path: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let kinds: [(String, NSColor)] = [
    ("doc.text", .systemIndigo), ("link", .systemBlue), ("photo", .systemTeal),
    ("chevron.left.forwardslash.chevron.right", .systemPurple), ("envelope", .systemPink),
    ("textformat", .systemIndigo), ("doc.on.clipboard", .systemBlue), ("folder", .systemTeal),
]

switch mode {
case "header":
    let rep = canvas(3840, 1646) { W, H in
        background(W, H, darken: 0.25)
        // Cards fan out from the icon toward both edges: copies flowing out of one clipboard.
        // Outer cards may be cropped on narrow screens; the icon and nearest cards sit in the safe area.
        let spots: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [ // x, y (from bottom), angle, alpha
            (1430, 980, 6, 1), (1360, 640, -5, 1), (2410, 1000, -6, 1), (2480, 660, 5, 1),
            (900, 1160, 9, 0.9), (830, 800, -3, 0.9), (930, 440, 7, 0.9),
            (2940, 1170, -9, 0.9), (3010, 820, 3, 0.9), (2910, 460, -7, 0.9),
            (380, 1000, -6, 0.75), (420, 560, 5, 0.75), (3460, 1010, 6, 0.75), (3420, 570, -5, 0.75),
        ]
        for (i, s) in spots.enumerated().reversed() {
            let k = kinds[i % kinds.count]
            card(center: NSPoint(x: s.0, y: s.1), width: 560, symbol: k.0, tint: k.1, angle: s.2, alpha: s.3, pinned: i % 5 == 1)
        }
        icon(args[2], center: NSPoint(x: W / 2, y: H / 2 + 0), size: 560)
    }
    save(rep, args[3])

case "search":
    let capture = NSImage(contentsOfFile: args[3])!
    let headline = args[5], subline = args[6]
    let rep = canvas(3840, 2560) { W, H in
        background(W, H, darken: 0.3)
        // Safe area 2168×1030 at (836, 765) from the top-left.
        let safe = NSRect(x: 836, y: H - 765 - 1030, width: 2168, height: 1030)
        // Phone capture on the right, top aligned with the safe area, running off the bottom.
        let pw: CGFloat = 860, ph = pw * capture.size.height / capture.size.width
        let pr = NSRect(x: safe.maxX - pw, y: safe.maxY - ph, width: pw, height: ph)
        shadowed(blur: 80, alpha: 0.5, dy: -30) {
            NSColor.black.setFill()
            NSBezierPath(roundedRect: pr.insetBy(dx: -22, dy: -22), xRadius: 130, yRadius: 130).fill()
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: pr, xRadius: 110, yRadius: 110).addClip()
        capture.draw(in: pr)
        NSGraphicsContext.restoreGraphicsState()
        // Text block on the left, vertically centered in the safe area.
        let tw = safe.width - pw - 160
        let para = NSMutableParagraphStyle(); para.lineSpacing = 6
        let h1 = NSAttributedString(string: headline, attributes: [
            .font: NSFont.systemFont(ofSize: 172, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: para])
        let h2 = NSAttributedString(string: subline, attributes: [
            .font: NSFont.systemFont(ofSize: 84, weight: .medium), .foregroundColor: NSColor.white.withAlphaComponent(0.85), .paragraphStyle: para])
        let b1 = h1.boundingRect(with: NSSize(width: tw, height: 2000), options: .usesLineFragmentOrigin)
        let b2 = h2.boundingRect(with: NSSize(width: tw, height: 2000), options: .usesLineFragmentOrigin)
        let iconSize: CGFloat = 190, gap: CGFloat = 50
        let total = iconSize + gap + b1.height + 40 + b2.height
        var top = safe.midY + total / 2
        icon(args[2], center: NSPoint(x: safe.minX + iconSize / 2, y: top - iconSize / 2), size: iconSize)
        top -= iconSize + gap
        h1.draw(with: NSRect(x: safe.minX, y: top - b1.height, width: tw, height: b1.height), options: .usesLineFragmentOrigin)
        top -= b1.height + 40
        h2.draw(with: NSRect(x: safe.minX, y: top - b2.height, width: tw, height: b2.height), options: .usesLineFragmentOrigin)
    }
    save(rep, args[4])

default:
    fatalError("mode: header | search")
}
