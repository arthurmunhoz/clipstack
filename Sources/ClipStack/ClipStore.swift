import AppKit
import Combine
import CryptoKit

/// Persistent clipboard history backed by SQLite.
final class ClipStore: ObservableObject {
    static let shared = ClipStore()

    /// Sorted by last use, newest first.
    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var folders: [Folder] = []

    let dataDirectory: URL
    private let db: Database

    private init() {
        // CLIPSTACK_DATA_DIR lets a separate instance (e.g. the README screenshot renderer) use its own data.
        let base = ProcessInfo.processInfo.environment["CLIPSTACK_DATA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("ClipStack", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        dataDirectory = base
        do {
            db = try Database(path: base.appendingPathComponent("history.sqlite").path)
            try migrate()
        } catch {
            fatalError("ClipStack could not open its database: \(error)")
        }
        reload()
    }

    private func migrate() throws {
        try db.exec("""
        CREATE TABLE IF NOT EXISTS folders(
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL UNIQUE
        );
        CREATE TABLE IF NOT EXISTS items(
            id INTEGER PRIMARY KEY,
            hash TEXT NOT NULL UNIQUE,
            kind INTEGER NOT NULL,
            text TEXT,
            title TEXT NOT NULL,
            source_bundle TEXT,
            source_name TEXT,
            created REAL NOT NULL,
            last_used REAL NOT NULL,
            use_count INTEGER NOT NULL DEFAULT 1,
            pinned INTEGER NOT NULL DEFAULT 0,
            folder_id INTEGER REFERENCES folders(id) ON DELETE SET NULL,
            size INTEGER NOT NULL DEFAULT 0,
            thumb BLOB
        );
        CREATE TABLE IF NOT EXISTS reps(
            item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            idx INTEGER NOT NULL,
            type TEXT NOT NULL,
            data BLOB NOT NULL
        );
        CREATE INDEX IF NOT EXISTS reps_item ON reps(item_id);
        CREATE INDEX IF NOT EXISTS items_last_used ON items(last_used);
        """)
    }

    // MARK: Loading

    func reload() {
        var loaded: [ClipItem] = []
        try? db.query("""
            SELECT id, kind, substr(text, 1, 3000), title, source_bundle, source_name,
                   created, last_used, use_count, pinned, folder_id, size,
                   length(substr(text, 1, 20000)) - length(replace(substr(text, 1, 20000), char(10), ''))
            FROM items ORDER BY last_used DESC
            """) { r in
            let text = r.text(2) ?? ""
            let source = r.text(5)
            loaded.append(ClipItem(
                id: r.int(0),
                kind: ClipKind(rawValue: Int(r.int(1))) ?? .text,
                title: r.text(3) ?? "",
                searchKey: (text + " " + (source ?? "")).lowercased(),
                lineCount: Int(r.int(12)) + 1,
                sourceBundle: r.text(4),
                sourceName: source,
                created: Date(timeIntervalSince1970: r.double(6)),
                lastUsed: Date(timeIntervalSince1970: r.double(7)),
                useCount: Int(r.int(8)),
                pinned: r.int(9) != 0,
                folderID: r.isNull(10) ? nil : r.int(10),
                size: Int(r.int(11))
            ))
        }
        var loadedFolders: [Folder] = []
        try? db.query("SELECT id, name FROM folders ORDER BY name COLLATE NOCASE") { r in
            loadedFolders.append(Folder(id: r.int(0), name: r.text(1) ?? ""))
        }
        items = loaded
        folders = loadedFolders
    }

    func item(_ id: Int64) -> ClipItem? { items.first { $0.id == id } }

    func reps(for id: Int64) -> [PasteboardItemReps] {
        var byIndex: [Int: PasteboardItemReps] = [:]
        try? db.query("SELECT idx, type, data FROM reps WHERE item_id = ? ORDER BY idx, rowid", [.int(id)]) { r in
            byIndex[Int(r.int(0)), default: []].append(PasteboardRep(type: r.text(1) ?? "", data: r.blob(2) ?? Data()))
        }
        return byIndex.keys.sorted().compactMap { byIndex[$0] }
    }

    func fullText(_ id: Int64) -> String? {
        var t: String?
        try? db.query("SELECT text FROM items WHERE id = ?", [.int(id)]) { t = $0.text(0) }
        return t
    }

    func thumbnail(_ id: Int64) -> Data? {
        var d: Data?
        try? db.query("SELECT thumb FROM items WHERE id = ?", [.int(id)]) { d = $0.blob(0) }
        return d
    }

    // MARK: Writing

    /// Stores a capture (or bumps the existing identical item to the top). Returns the item id.
    @discardableResult
    func add(_ c: Capture) -> Int64? {
        let now = Date().timeIntervalSince1970
        var itemID: Int64?
        do {
            try db.transaction {
                var existing: Int64?
                try db.query("SELECT id FROM items WHERE hash = ?", [.text(c.hash)]) { existing = $0.int(0) }
                if let id = existing {
                    try db.execute("""
                        UPDATE items SET kind = ?, text = ?, title = ?, source_bundle = ?, source_name = ?,
                            last_used = ?, use_count = use_count + 1, size = ?, thumb = ?
                        WHERE id = ?
                        """, [.int(Int64(c.kind.rawValue)), .text(c.text), .text(c.title), .text(c.sourceBundle),
                              .text(c.sourceName), .double(now), .int(Int64(c.size)), .blob(c.thumb), .int(id)])
                    try db.execute("DELETE FROM reps WHERE item_id = ?", [.int(id)])
                    itemID = id
                } else {
                    try db.execute("""
                        INSERT INTO items(hash, kind, text, title, source_bundle, source_name, created, last_used, size, thumb)
                        VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """, [.text(c.hash), .int(Int64(c.kind.rawValue)), .text(c.text), .text(c.title),
                              .text(c.sourceBundle), .text(c.sourceName), .double(now), .double(now),
                              .int(Int64(c.size)), .blob(c.thumb)])
                    itemID = db.lastInsertID
                }
                for (idx, item) in c.reps.enumerated() {
                    for rep in item {
                        try db.execute("INSERT INTO reps(item_id, idx, type, data) VALUES(?, ?, ?, ?)",
                                       [.int(itemID!), .int(Int64(idx)), .text(rep.type), .blob(rep.data)])
                    }
                }
            }
        } catch {
            NSLog("ClipStack: failed to store item: \(error)")
            return nil
        }
        trim()
        reload()
        return itemID
    }

    func touch(_ id: Int64) {
        try? db.execute("UPDATE items SET last_used = ?, use_count = use_count + 1 WHERE id = ?",
                        [.double(Date().timeIntervalSince1970), .int(id)])
        reload()
    }

    func delete(_ id: Int64) {
        try? db.execute("DELETE FROM items WHERE id = ?", [.int(id)])
        ThumbCache.shared.forget(id)
        reload()
    }

    func setPinned(_ id: Int64, _ pinned: Bool) {
        try? db.execute("UPDATE items SET pinned = ? WHERE id = ?", [.int(pinned ? 1 : 0), .int(id)])
        reload()
    }

    func setFolder(_ id: Int64, _ folderID: Int64?) {
        try? db.execute("UPDATE items SET folder_id = ? WHERE id = ?", [.int(folderID), .int(id)])
        reload()
    }

    /// Replaces an item's content with plain text (used by the editor).
    func updateText(_ id: Int64, _ text: String) {
        let c = ClipboardMonitor.textCapture(text, sourceBundle: nil, sourceName: nil)
        try? db.transaction {
            try db.execute("DELETE FROM items WHERE hash = ? AND id != ?", [.text(c.hash), .int(id)])
            try db.execute("UPDATE items SET hash = ?, kind = ?, text = ?, title = ?, size = ?, thumb = NULL, last_used = ? WHERE id = ?",
                           [.text(c.hash), .int(Int64(c.kind.rawValue)), .text(c.text), .text(c.title),
                            .int(Int64(c.size)), .double(Date().timeIntervalSince1970), .int(id)])
            try db.execute("DELETE FROM reps WHERE item_id = ?", [.int(id)])
            for rep in c.reps[0] {
                try db.execute("INSERT INTO reps(item_id, idx, type, data) VALUES(?, 0, ?, ?)",
                               [.int(id), .text(rep.type), .blob(rep.data)])
            }
        }
        reload()
    }

    @discardableResult
    func createFolder(_ name: String) -> Int64? {
        do {
            try db.execute("INSERT INTO folders(name) VALUES(?)", [.text(name)])
        } catch {
            var id: Int64?
            try? db.query("SELECT id FROM folders WHERE name = ?", [.text(name)]) { id = $0.int(0) }
            return id
        }
        let id = db.lastInsertID
        reload()
        return id
    }

    func renameFolder(_ id: Int64, _ name: String) {
        try? db.execute("UPDATE folders SET name = ? WHERE id = ?", [.text(name), .int(id)])
        reload()
    }

    /// Deletes the folder; its items go back to the normal history.
    func deleteFolder(_ id: Int64) {
        try? db.execute("UPDATE items SET folder_id = NULL, last_used = last_used WHERE folder_id = ?", [.int(id)])
        try? db.execute("DELETE FROM folders WHERE id = ?", [.int(id)])
        trim()
        reload()
    }

    /// Removes everything except pinned items and items in folders.
    func clearHistory() {
        try? db.execute("DELETE FROM items WHERE pinned = 0 AND folder_id IS NULL")
        try? db.exec("VACUUM")
        ThumbCache.shared.forgetAll()
        reload()
    }

    private func trim() {
        let limit = max(50, Prefs.historyLimit)
        try? db.execute("""
            DELETE FROM items WHERE pinned = 0 AND folder_id IS NULL AND id NOT IN (
                SELECT id FROM items WHERE pinned = 0 AND folder_id IS NULL
                ORDER BY last_used DESC LIMIT ?)
            """, [.int(Int64(limit))])
    }

    func applyHistoryLimit() {
        trim()
        reload()
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Small in-memory cache of decoded thumbnails and app icons.
final class ThumbCache {
    static let shared = ThumbCache()
    private var thumbs: [Int64: NSImage] = [:]
    private var icons: [String: NSImage] = [:]

    func thumbnail(_ id: Int64) -> NSImage? {
        if let img = thumbs[id] { return img }
        guard let data = ClipStore.shared.thumbnail(id), let img = NSImage(data: data) else { return nil }
        thumbs[id] = img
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

    func forget(_ id: Int64) { thumbs[id] = nil }
    func forgetAll() { thumbs.removeAll() }
}
