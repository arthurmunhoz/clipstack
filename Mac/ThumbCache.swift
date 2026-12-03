import AppKit

/// Small in-memory cache of decoded thumbnails (by item uuid) and app icons.
final class ThumbCache {
    static let shared = ThumbCache()
    private var thumbs: [String: NSImage] = [:]
    private var icons: [String: NSImage] = [:]

    func thumbnail(_ item: ClipItem) -> NSImage? {
        if let img = thumbs[item.uuid] { return img }
        guard let data = ClipStore.shared.thumbnail(item.id), let img = NSImage(data: data) else { return nil }
        thumbs[item.uuid] = img
        return img
    }

    func appIcon(_ bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let img = icons[bundleID] { return img }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let img = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = img
        return img
    }
}
