import UIKit
import UniformTypeIdentifiers

/// Moving items between ClipStack and the iOS clipboard.
enum Clipboard {
    static let sourceName = "iPhone"

    /// Puts an item on the clipboard with all of its formats. Returns false if there's nothing to copy.
    @discardableResult
    static func copy(_ item: ClipItem, plainText: Bool = false) -> Bool {
        let store = ClipStore.shared
        if plainText || item.kind == .files {
            guard let text = store.fullText(item.id) else { return false }
            UIPasteboard.general.string = text
        } else {
            let reps = store.reps(for: item.id)
            guard !reps.isEmpty else {
                guard let text = store.fullText(item.id) else { return false }
                UIPasteboard.general.string = text
                store.touch(item.id)
                return true
            }
            UIPasteboard.general.setItems(reps.map { item in
                Dictionary(item.map { ($0.type, $0.data as Any) }, uniquingKeysWith: { first, _ in first })
            })
        }
        store.touch(item.id)
        return true
    }

    static func copy(text: String) {
        UIPasteboard.general.string = text
    }

    /// Text typed, shared or pasted on the iPhone.
    static func capture(text: String) -> Capture {
        Capture.plainText(text, sourceBundle: ClipSource.iOSBundle, sourceName: sourceName)
    }

    /// An image from the iPhone, stored as PNG (what Mac apps paste most reliably), at most 2560 px.
    static func capture(imageData: Data) -> Capture? {
        guard var image = UIImage(data: imageData) else { return nil }
        image = downscaled(image, maxPixels: 2560)
        guard let png = image.pngData() else { return nil }
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        return Capture.image(png, type: PasteboardType.png, pixelSize: pixels, thumb: thumbnail(image),
                             sourceBundle: ClipSource.iOSBundle, sourceName: sourceName)
    }

    /// Reads what a PasteButton or share sheet hands us. Prefers images, then links, then text.
    static func capture(from providers: [NSItemProvider]) async -> Capture? {
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            if let data = await loadData(p, type: UTType.image), let c = capture(imageData: data) { return c }
        }
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = await loadObject(p, URL.self), !url.isFileURL { return capture(text: url.absoluteString) }
        }
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
            if let text = await loadObject(p, String.self),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return capture(text: text)
            }
        }
        return nil
    }

    static func thumbnail(_ image: UIImage, maxPixels: CGFloat = 360) -> Data? {
        downscaled(image, maxPixels: maxPixels).pngData()
    }

    private static func downscaled(_ image: UIImage, maxPixels: CGFloat) -> UIImage {
        let w = image.size.width * image.scale, h = image.size.height * image.scale
        let scale = min(1, maxPixels / max(w, h))
        guard scale < 1 else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: max(1, w * scale), height: max(1, h * scale))
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func loadData(_ provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { cont in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in cont.resume(returning: data) }
        }
    }

    private static func loadObject<T: _ObjectiveCBridgeable>(_ provider: NSItemProvider, _ type: T.Type) async -> T?
    where T._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { cont in
            _ = provider.loadObject(ofClass: type) { value, _ in cont.resume(returning: value) }
        }
    }
}

/// Decoded thumbnails and full images, keyed by item uuid.
final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, UIImage>()

    func thumbnail(_ item: ClipItem) -> UIImage? {
        let key = "t-\(item.uuid)" as NSString
        if let img = cache.object(forKey: key) { return img }
        guard let data = ClipStore.shared.thumbnail(item.id), let img = UIImage(data: data) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }

    func fullImage(_ item: ClipItem) -> UIImage? {
        let types = [PasteboardType.png, PasteboardType.jpeg, PasteboardType.tiff, "public.heic"]
        for rep in ClipStore.shared.reps(for: item.id).flatMap({ $0 }) where types.contains(rep.type) {
            if let img = UIImage(data: rep.data) { return img }
        }
        return thumbnail(item)
    }
}

/// SF Symbols for where an item came from (Mac app icons aren't available on iOS).
enum SourceStyle {
    static func symbol(for item: ClipItem) -> String {
        if item.isFromiPhone { return "iphone" }
        switch item.sourceBundle ?? "" {
        case "com.apple.Safari": return "safari"
        case "com.google.Chrome", "org.mozilla.firefox", "company.thebrowser.Browser", "com.microsoft.edgemac":
            return "globe"
        case "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable": return "terminal"
        case "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92":
            return "chevron.left.forwardslash.chevron.right"
        case "com.apple.mail": return "envelope"
        case "com.apple.MobileSMS", "net.whatsapp.WhatsApp": return "message"
        case "com.apple.Notes": return "note.text"
        case "com.apple.finder": return "folder"
        case "com.tinyspeck.slackmacgap": return "number"
        case "com.apple.Preview": return "photo"
        default: return item.kind.symbol
        }
    }

    static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    static func age(_ date: Date) -> String {
        Date().timeIntervalSince(date) < 10 ? "just now" : relative.localizedString(for: date, relativeTo: Date())
    }

    static func meta(_ item: ClipItem) -> String {
        var parts = [age(item.lastUsed)]
        if let s = item.sourceName { parts.append(s) }
        if item.kind.hasText, item.kind != .files, item.lineCount > 1 { parts.append("\(item.lineCount) lines") }
        return parts.joined(separator: " · ")
    }
}

extension UIColor {
    /// Brand color, from the app icon's gradient.
    static let clipStack = UIColor(red: 0.42, green: 0.40, blue: 0.97, alpha: 1)
    /// Brand color for icons and text: lighter in dark mode so it stays readable on dark gray.
    static let clipStackTint = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.72, green: 0.71, blue: 1.0, alpha: 1)
        : UIColor(red: 0.36, green: 0.33, blue: 0.90, alpha: 1) }
}
