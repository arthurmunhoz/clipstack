import Combine
import Foundation

/// Everything sync needs to know about one item.
struct SyncClip {
    var uuid: String
    var hash: String
    var kind: ClipKind
    var text: String?
    var title: String
    var sourceBundle: String?
    var sourceName: String?
    var created: Date
    var lastUsed: Date
    var useCount: Int
    var pinned: Bool
    var folderUUID: String?
    var size: Int
    var thumb: Data?
    var modified: Date
    /// A name the user gave the item ("AWS staging key"), nil if none.
    var label: String?
    /// Position in the Pinned list (smaller is higher), nil if never placed.
    var pinOrder: Double?
    /// nil when the payload wasn't transferred (too large); existing local data is kept.
    var reps: [PasteboardItemReps]?
    var systemFields: Data?
}

struct SyncFolder {
    var uuid: String
    var name: String
    var modified: Date
    var systemFields: Data?
}

/// Persistent clipboard history backed by SQLite. Shared by the Mac app, the iPhone app and its extensions.
///
/// Every local edit marks the row `dirty` (or writes a tombstone for deletions) so CloudSync can upload it,
/// even if the edit happened in another process such as the share extension.
final class ClipStore: ObservableObject {
    static let shared = ClipStore()
    static let appGroupID = "group.com.bluedevils.clipstack"
    static let clipPrefix = "clip-"
    static let folderPrefix = "folder-"

    /// Sorted by last use, newest first.
    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var folders: [Folder] = []

    /// Called after local edits so CloudSync can upload them.
    var onLocalChange: (() -> Void)?

    let dataDirectory: URL
    private let db: Database
    private var batchDepth = 0
    private var needsReload = false

    static var defaultDirectory: URL {
        // Lets a separate instance (e.g. the README screenshot renderer) use its own data.
        if let custom = ProcessInfo.processInfo.environment["CLIPSTACK_DATA_DIR"] {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        #if os(macOS)
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipStack", isDirectory: true)
        #else
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            fatalError("App Group \(appGroupID) is not configured")
        }
        return group.appendingPathComponent("ClipStack", isDirectory: true)
        #endif
    }

    private init() {
        dataDirectory = Self.defaultDirectory
        try? FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        do {
            db = try Database(path: dataDirectory.appendingPathComponent("history.sqlite").path)
            try migrate()
        } catch {
            fatalError("ClipStack could not open its database: \(error)")
        }
        reload()
    }

    private var now: Double { Date().timeIntervalSince1970 }

    private static func newUUID() -> String { UUID().uuidString.lowercased() }

    // MARK: Schema

    private func migrate() throws {
        // Version 1 (first Mac release).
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

        var version: Int64 = 0
        try db.query("PRAGMA user_version") { version = $0.int(0) }

        // Version 2: sync metadata. Folders are rebuilt to drop UNIQUE(name), since two devices
        // can each create a folder with the same name before they sync.
        if version < 2 {
            try db.exec("PRAGMA foreign_keys=OFF")
            try db.transaction {
                try db.exec("""
                CREATE TABLE folders_v2(
                    id INTEGER PRIMARY KEY,
                    uuid TEXT NOT NULL UNIQUE,
                    name TEXT NOT NULL,
                    modified REAL NOT NULL DEFAULT 0,
                    dirty INTEGER NOT NULL DEFAULT 1,
                    ck_system BLOB
                );
                INSERT INTO folders_v2(id, uuid, name, modified)
                    SELECT id, lower(hex(randomblob(16))), name, strftime('%s', 'now') FROM folders;
                DROP TABLE folders;
                ALTER TABLE folders_v2 RENAME TO folders;
                ALTER TABLE items ADD COLUMN uuid TEXT;
                ALTER TABLE items ADD COLUMN modified REAL NOT NULL DEFAULT 0;
                ALTER TABLE items ADD COLUMN dirty INTEGER NOT NULL DEFAULT 1;
                ALTER TABLE items ADD COLUMN ck_system BLOB;
                UPDATE items SET uuid = lower(hex(randomblob(16))), modified = last_used;
                CREATE UNIQUE INDEX IF NOT EXISTS items_uuid ON items(uuid);
                CREATE TABLE IF NOT EXISTS tombstones(record_name TEXT PRIMARY KEY);
                CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value BLOB);
                PRAGMA user_version = 2;
                """)
            }
            try db.exec("PRAGMA foreign_keys=ON")
        }

        // Version 3: user labels.
        if version < 3 {
            try db.exec("ALTER TABLE items ADD COLUMN label TEXT; PRAGMA user_version = 3;")
        }

        // Version 4: user-arranged order of pinned items.
        if version < 4 {
            try db.exec("ALTER TABLE items ADD COLUMN pin_order REAL; PRAGMA user_version = 4;")
        }
    }

    // MARK: Loading

    func reload() {
        if batchDepth > 0 { needsReload = true; return }
        var loaded: [ClipItem] = []
        try? db.query("""
            SELECT id, kind, substr(text, 1, 3000), title, source_bundle, source_name,
                   created, last_used, use_count, pinned, folder_id, size,
                   length(substr(text, 1, 20000)) - length(replace(substr(text, 1, 20000), char(10), '')),
                   uuid, label, pin_order
            FROM items ORDER BY last_used DESC
            """) { r in
            let text = r.text(2) ?? ""
            let source = r.text(5)
            loaded.append(ClipItem(
                id: r.int(0),
                uuid: r.text(13) ?? "",
                kind: ClipKind(rawValue: Int(r.int(1))) ?? .text,
                title: r.text(3) ?? "",
                label: r.text(14),
                searchKey: ((r.text(14) ?? "") + " " + text + " " + (source ?? "")).lowercased(),
                snippet: String(text.prefix(400)),
                lineCount: Int(r.int(12)) + 1,
                sourceBundle: r.text(4),
                sourceName: source,
                created: Date(timeIntervalSince1970: r.double(6)),
                lastUsed: Date(timeIntervalSince1970: r.double(7)),
                useCount: Int(r.int(8)),
                pinned: r.int(9) != 0,
                folderID: r.isNull(10) ? nil : r.int(10),
                size: Int(r.int(11)),
                pinOrder: r.isNull(15) ? nil : r.double(15)
            ))
        }
        var loadedFolders: [Folder] = []
        // Folders that arrived by sync before their name did are hidden until named.
        try? db.query("SELECT id, uuid, name FROM folders WHERE name != '' ORDER BY name COLLATE NOCASE") { r in
            loadedFolders.append(Folder(id: r.int(0), uuid: r.text(1) ?? "", name: r.text(2) ?? ""))
        }
        items = loaded
        folders = loadedFolders
    }

    /// Groups many changes into one reload.
    func batch(_ body: () -> Void) {
        batchDepth += 1
        body()
        batchDepth -= 1
        if batchDepth == 0 && needsReload {
            needsReload = false
            reload()
        }
    }

    func item(_ id: Int64) -> ClipItem? { items.first { $0.id == id } }
    func item(uuid: String) -> ClipItem? { items.first { $0.uuid == uuid } }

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

    // MARK: Local edits

    private func localChange() {
        reload()
        onLocalChange?()
    }

    /// Stores a capture (or bumps the existing identical item to the top). Returns the item id.
    @discardableResult
    func add(_ c: Capture) -> Int64? {
        let t = now
        var itemID: Int64?
        do {
            try db.transaction {
                var existing: Int64?
                try db.query("SELECT id FROM items WHERE hash = ?", [.text(c.hash)]) { existing = $0.int(0) }
                if let id = existing {
                    try db.execute("""
                        UPDATE items SET kind = ?, text = ?, title = ?, source_bundle = ?, source_name = ?,
                            last_used = ?, use_count = use_count + 1, size = ?, thumb = ?, modified = ?, dirty = 1
                        WHERE id = ?
                        """, [.int(Int64(c.kind.rawValue)), .text(c.text), .text(c.title), .text(c.sourceBundle),
                              .text(c.sourceName), .double(t), .int(Int64(c.size)), .blob(c.thumb), .double(t), .int(id)])
                    try db.execute("DELETE FROM reps WHERE item_id = ?", [.int(id)])
                    itemID = id
                } else {
                    try db.execute("""
                        INSERT INTO items(uuid, hash, kind, text, title, source_bundle, source_name,
                                          created, last_used, size, thumb, modified, dirty)
                        VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)
                        """, [.text(Self.newUUID()), .text(c.hash), .int(Int64(c.kind.rawValue)), .text(c.text),
                              .text(c.title), .text(c.sourceBundle), .text(c.sourceName), .double(t), .double(t),
                              .int(Int64(c.size)), .blob(c.thumb), .double(t)])
                    itemID = db.lastInsertID
                }
                try insertReps(c.reps, itemID: itemID!)
            }
        } catch {
            NSLog("ClipStack: failed to store item: \(error)")
            return nil
        }
        trim()
        localChange()
        return itemID
    }

    private func insertReps(_ reps: [PasteboardItemReps], itemID: Int64) throws {
        for (idx, item) in reps.enumerated() {
            for rep in item {
                try db.execute("INSERT INTO reps(item_id, idx, type, data) VALUES(?, ?, ?, ?)",
                               [.int(itemID), .int(Int64(idx)), .text(rep.type), .blob(rep.data)])
            }
        }
    }

    func touch(_ id: Int64) {
        try? db.execute("""
            UPDATE items SET last_used = ?, use_count = use_count + 1, modified = ?, dirty = 1 WHERE id = ?
            """, [.double(now), .double(now), .int(id)])
        localChange()
    }

    func delete(_ id: Int64) {
        deleteItems(where: "id = ?", [.int(id)])
        localChange()
    }

    /// Newly pinned items go to the top of the Pinned list.
    func setPinned(_ id: Int64, _ pinned: Bool) {
        var top: Double = 0
        try? db.query("SELECT min(pin_order) FROM items WHERE pinned = 1") { if !$0.isNull(0) { top = $0.double(0) } }
        try? db.execute("UPDATE items SET pinned = ?, pin_order = ?, modified = ?, dirty = 1 WHERE id = ?",
                        [.int(pinned ? 1 : 0), pinned ? .double(top - 1) : .null, .double(now), .int(id)])
        localChange()
    }

    /// Saves the Pinned list in this order (after a drag). Only items whose position changed are synced.
    func setPinnedOrder(_ ids: [Int64]) {
        let current = Dictionary(items.map { ($0.id, $0.pinOrder) }, uniquingKeysWith: { a, _ in a })
        try? db.transaction {
            for (i, id) in ids.enumerated() where current[id] != Double(i) {
                try db.execute("UPDATE items SET pin_order = ?, modified = ?, dirty = 1 WHERE id = ?",
                               [.double(Double(i)), .double(now), .int(id)])
            }
        }
        localChange()
    }

    /// Names an item. Empty or whitespace removes the label.
    func setLabel(_ id: Int64, _ label: String?) {
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (trimmed?.isEmpty ?? true) ? nil : String(trimmed!.prefix(120))
        try? db.execute("UPDATE items SET label = ?, modified = ?, dirty = 1 WHERE id = ?",
                        [.text(value), .double(now), .int(id)])
        localChange()
    }

    func setFolder(_ id: Int64, _ folderID: Int64?) {
        try? db.execute("UPDATE items SET folder_id = ?, modified = ?, dirty = 1 WHERE id = ?",
                        [.int(folderID), .double(now), .int(id)])
        localChange()
    }

    /// Replaces an item's content with plain text (used by the editors).
    func updateText(_ id: Int64, _ text: String) {
        let c = Capture.plainText(text, sourceBundle: nil, sourceName: nil)
        try? db.transaction {
            var dupUUIDs: [String] = []
            try db.query("SELECT uuid FROM items WHERE hash = ? AND id != ?", [.text(c.hash), .int(id)]) {
                dupUUIDs.append($0.text(0) ?? "")
            }
            try db.execute("DELETE FROM items WHERE hash = ? AND id != ?", [.text(c.hash), .int(id)])
            try addTombstones(dupUUIDs.map { Self.clipPrefix + $0 })
            try db.execute("""
                UPDATE items SET hash = ?, kind = ?, text = ?, title = ?, size = ?, thumb = NULL,
                    last_used = ?, modified = ?, dirty = 1
                WHERE id = ?
                """, [.text(c.hash), .int(Int64(c.kind.rawValue)), .text(c.text), .text(c.title),
                      .int(Int64(c.size)), .double(now), .double(now), .int(id)])
            try db.execute("DELETE FROM reps WHERE item_id = ?", [.int(id)])
            try insertReps(c.reps, itemID: id)
        }
        localChange()
    }

    @discardableResult
    func createFolder(_ name: String) -> Int64? {
        var existing: Int64?
        try? db.query("SELECT id FROM folders WHERE name = ? COLLATE NOCASE", [.text(name)]) { existing = $0.int(0) }
        if let existing { return existing }
        do {
            try db.execute("INSERT INTO folders(uuid, name, modified, dirty) VALUES(?, ?, ?, 1)",
                           [.text(Self.newUUID()), .text(name), .double(now)])
        } catch {
            return nil
        }
        let id = db.lastInsertID
        localChange()
        return id
    }

    func renameFolder(_ id: Int64, _ name: String) {
        try? db.execute("UPDATE folders SET name = ?, modified = ?, dirty = 1 WHERE id = ?",
                        [.text(name), .double(now), .int(id)])
        localChange()
    }

    /// Deletes the folder; its items go back to the normal history.
    func deleteFolder(_ id: Int64) {
        try? db.transaction {
            var uuid: String?
            try db.query("SELECT uuid FROM folders WHERE id = ?", [.int(id)]) { uuid = $0.text(0) }
            try db.execute("UPDATE items SET folder_id = NULL, modified = ?, dirty = 1 WHERE folder_id = ?",
                           [.double(now), .int(id)])
            try db.execute("DELETE FROM folders WHERE id = ?", [.int(id)])
            if let uuid { try addTombstones([Self.folderPrefix + uuid]) }
        }
        trim()
        localChange()
    }

    /// Removes everything except pinned items and items in folders.
    func clearHistory() {
        deleteItems(where: "pinned = 0 AND folder_id IS NULL", [])
        try? db.exec("VACUUM")
        localChange()
    }

    static var historyLimit: Int {
        let v = SharedDefaults.store.integer(forKey: "historyLimit")
        return v > 0 ? v : 1000
    }

    private func trim() {
        deleteItems(where: """
            pinned = 0 AND folder_id IS NULL AND id NOT IN (
                SELECT id FROM items WHERE pinned = 0 AND folder_id IS NULL ORDER BY last_used DESC LIMIT ?)
            """, [.int(Int64(max(50, Self.historyLimit)))])
    }

    func applyHistoryLimit() {
        trim()
        localChange()
    }

    /// Deletes items and records tombstones so the deletion syncs.
    private func deleteItems(where clause: String, _ args: [SQLValue]) {
        try? db.transaction {
            var uuids: [String] = []
            try db.query("SELECT uuid FROM items WHERE \(clause)", args) { uuids.append($0.text(0) ?? "") }
            guard !uuids.isEmpty else { return }
            try db.execute("DELETE FROM items WHERE \(clause)", args)
            try addTombstones(uuids.filter { !$0.isEmpty }.map { Self.clipPrefix + $0 })
        }
    }

    private func addTombstones(_ names: [String]) throws {
        for name in names {
            try db.execute("INSERT OR IGNORE INTO tombstones(record_name) VALUES(?)", [.text(name)])
        }
    }

    static func sha256(_ data: Data) -> String { sha256Hex(data) }

    // MARK: Sync support

    func meta(_ key: String) -> Data? {
        var d: Data?
        try? db.query("SELECT value FROM meta WHERE key = ?", [.text(key)]) { d = $0.blob(0) }
        return d
    }

    func setMeta(_ key: String, _ value: Data?) {
        if let value {
            try? db.execute("INSERT OR REPLACE INTO meta(key, value) VALUES(?, ?)", [.text(key), .blob(value)])
        } else {
            try? db.execute("DELETE FROM meta WHERE key = ?", [.text(key)])
        }
    }

    /// Record names with local changes not yet uploaded (folders first).
    func dirtyRecordNames() -> [String] {
        var names: [String] = []
        try? db.query("SELECT uuid FROM folders WHERE dirty = 1 AND name != ''") { names.append(Self.folderPrefix + ($0.text(0) ?? "")) }
        try? db.query("SELECT uuid FROM items WHERE dirty = 1 ORDER BY last_used DESC") { names.append(Self.clipPrefix + ($0.text(0) ?? "")) }
        return names
    }

    func tombstoneNames() -> [String] {
        var names: [String] = []
        try? db.query("SELECT record_name FROM tombstones") { names.append($0.text(0) ?? "") }
        return names
    }

    func clearTombstone(_ name: String) {
        try? db.execute("DELETE FROM tombstones WHERE record_name = ?", [.text(name)])
    }

    func syncClip(uuid: String) -> SyncClip? {
        var clip: SyncClip?
        var itemID: Int64 = 0
        try? db.query("""
            SELECT i.id, i.hash, i.kind, i.text, i.title, i.source_bundle, i.source_name, i.created, i.last_used,
                   i.use_count, i.pinned, f.uuid, i.size, i.thumb, i.modified, i.ck_system, i.label, i.pin_order
            FROM items i LEFT JOIN folders f ON f.id = i.folder_id WHERE i.uuid = ?
            """, [.text(uuid)]) { r in
            itemID = r.int(0)
            clip = SyncClip(
                uuid: uuid, hash: r.text(1) ?? "", kind: ClipKind(rawValue: Int(r.int(2))) ?? .text,
                text: r.text(3), title: r.text(4) ?? "", sourceBundle: r.text(5), sourceName: r.text(6),
                created: Date(timeIntervalSince1970: r.double(7)), lastUsed: Date(timeIntervalSince1970: r.double(8)),
                useCount: Int(r.int(9)), pinned: r.int(10) != 0, folderUUID: r.text(11), size: Int(r.int(12)),
                thumb: r.blob(13), modified: Date(timeIntervalSince1970: r.double(14)), label: r.text(16), pinOrder: r.isNull(17) ? nil : r.double(17), reps: nil,
                systemFields: r.blob(15))
        }
        guard var result = clip else { return nil }
        result.reps = reps(for: itemID)
        return result
    }

    func syncFolder(uuid: String) -> SyncFolder? {
        var folder: SyncFolder?
        try? db.query("SELECT name, modified, ck_system FROM folders WHERE uuid = ?", [.text(uuid)]) { r in
            folder = SyncFolder(uuid: uuid, name: r.text(0) ?? "",
                                modified: Date(timeIntervalSince1970: r.double(1)), systemFields: r.blob(2))
        }
        return folder
    }

    private func folderID(forUUID uuid: String?) throws -> Int64? {
        guard let uuid, !uuid.isEmpty else { return nil }
        var id: Int64?
        try db.query("SELECT id FROM folders WHERE uuid = ?", [.text(uuid)]) { id = $0.int(0) }
        if let id { return id }
        // The folder's own record hasn't arrived yet: create a nameless placeholder.
        try db.execute("INSERT INTO folders(uuid, name, modified, dirty) VALUES(?, '', 0, 0)", [.text(uuid)])
        return db.lastInsertID
    }

    /// Applies an item that changed on another device.
    func applyRemote(_ c: SyncClip) {
        try? db.transaction {
            var local: (id: Int64, dirty: Bool, modified: Double)?
            try db.query("SELECT id, dirty, modified FROM items WHERE uuid = ?", [.text(c.uuid)]) {
                local = ($0.int(0), $0.int(1) != 0, $0.double(2))
            }
            if let l = local, l.dirty, l.modified > c.modified.timeIntervalSince1970 {
                // Our unsent edit is newer: keep it, but remember the server's version so the upload succeeds.
                try db.execute("UPDATE items SET ck_system = ? WHERE id = ?", [.blob(c.systemFields), .int(l.id)])
                return
            }

            // The same content saved under a different id (copied on two devices before they synced):
            // keep the copy with the smaller uuid on every device.
            var dup: (id: Int64, uuid: String)?
            try db.query("SELECT id, uuid FROM items WHERE hash = ? AND uuid != ?", [.text(c.hash), .text(c.uuid)]) {
                dup = ($0.int(0), $0.text(1) ?? "")
            }
            if let d = dup {
                if d.uuid < c.uuid {
                    if let l = local { try db.execute("DELETE FROM items WHERE id = ?", [.int(l.id)]) }
                    try addTombstones([Self.clipPrefix + c.uuid])
                    return
                }
                try db.execute("DELETE FROM items WHERE id = ?", [.int(d.id)])
                try addTombstones([Self.clipPrefix + d.uuid])
            }

            let folderID = try folderID(forUUID: c.folderUUID)
            let fields: [SQLValue] = [
                .text(c.hash), .int(Int64(c.kind.rawValue)), .text(c.text), .text(c.title),
                .text(c.sourceBundle), .text(c.sourceName), .double(c.created.timeIntervalSince1970),
                .double(c.lastUsed.timeIntervalSince1970), .int(Int64(c.useCount)), .int(c.pinned ? 1 : 0),
                .int(folderID), .int(Int64(c.size)), .blob(c.thumb), .double(c.modified.timeIntervalSince1970),
                .blob(c.systemFields), .text(c.label), c.pinOrder.map { .double($0) } ?? .null,
            ]
            let itemID: Int64
            if let l = local {
                try db.execute("""
                    UPDATE items SET hash = ?, kind = ?, text = ?, title = ?, source_bundle = ?, source_name = ?,
                        created = ?, last_used = ?, use_count = ?, pinned = ?, folder_id = ?, size = ?, thumb = ?,
                        modified = ?, ck_system = ?, label = ?, pin_order = ?, dirty = 0
                    WHERE id = ?
                    """, fields + [.int(l.id)])
                itemID = l.id
            } else {
                try db.execute("""
                    INSERT INTO items(hash, kind, text, title, source_bundle, source_name, created, last_used,
                        use_count, pinned, folder_id, size, thumb, modified, ck_system, label, pin_order, uuid, dirty)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)
                    """, fields + [.text(c.uuid)])
                itemID = db.lastInsertID
            }
            if let reps = c.reps {
                try db.execute("DELETE FROM reps WHERE item_id = ?", [.int(itemID)])
                try insertReps(reps, itemID: itemID)
            } else if local == nil, let text = c.text {
                try insertReps([[PasteboardRep(type: PasteboardType.plainText, data: Data(text.utf8))]], itemID: itemID)
            }
        }
        reload()
    }

    func applyRemote(_ f: SyncFolder) {
        try? db.transaction {
            var local: (id: Int64, dirty: Bool, modified: Double)?
            try db.query("SELECT id, dirty, modified FROM folders WHERE uuid = ?", [.text(f.uuid)]) {
                local = ($0.int(0), $0.int(1) != 0, $0.double(2))
            }
            if let l = local, l.dirty, l.modified > f.modified.timeIntervalSince1970 {
                try db.execute("UPDATE folders SET ck_system = ? WHERE id = ?", [.blob(f.systemFields), .int(l.id)])
                return
            }
            if let l = local {
                try db.execute("UPDATE folders SET name = ?, modified = ?, ck_system = ?, dirty = 0 WHERE id = ?",
                               [.text(f.name), .double(f.modified.timeIntervalSince1970), .blob(f.systemFields), .int(l.id)])
            } else {
                try db.execute("INSERT INTO folders(uuid, name, modified, ck_system, dirty) VALUES(?, ?, ?, ?, 0)",
                               [.text(f.uuid), .text(f.name), .double(f.modified.timeIntervalSince1970), .blob(f.systemFields)])
            }
        }
        reload()
    }

    func applyRemoteDeletion(recordName: String) {
        try? db.transaction {
            if recordName.hasPrefix(Self.clipPrefix) {
                let uuid = String(recordName.dropFirst(Self.clipPrefix.count))
                try db.execute("DELETE FROM items WHERE uuid = ?", [.text(uuid)])
            } else if recordName.hasPrefix(Self.folderPrefix) {
                let uuid = String(recordName.dropFirst(Self.folderPrefix.count))
                try db.execute("UPDATE items SET folder_id = NULL WHERE folder_id = (SELECT id FROM folders WHERE uuid = ?)",
                               [.text(uuid)])
                try db.execute("DELETE FROM folders WHERE uuid = ?", [.text(uuid)])
            }
            try db.execute("DELETE FROM tombstones WHERE record_name = ?", [.text(recordName)])
        }
        reload()
    }

    /// After an upload: keep the server's version info; clear `dirty` unless the row changed meanwhile.
    func markSaved(recordName: String, systemFields: Data, modified: Date?) {
        guard let (table, uuid) = Self.split(recordName) else { return }
        let m = modified?.timeIntervalSince1970 ?? 0
        try? db.execute("""
            UPDATE \(table) SET ck_system = ?, dirty = CASE WHEN modified <= ? + 0.001 THEN 0 ELSE dirty END
            WHERE uuid = ?
            """, [.blob(systemFields), .double(m), .text(uuid)])
    }

    func setSystemFields(recordName: String, _ data: Data?) {
        guard let (table, uuid) = Self.split(recordName) else { return }
        try? db.execute("UPDATE \(table) SET ck_system = ? WHERE uuid = ?", [.blob(data), .text(uuid)])
    }

    /// Forget all server state and queue everything for upload again (new iCloud account, zone reset).
    func resetSyncMetadata() {
        try? db.exec("UPDATE items SET ck_system = NULL, dirty = 1; UPDATE folders SET ck_system = NULL, dirty = 1;")
    }

    private static func split(_ recordName: String) -> (String, String)? {
        if recordName.hasPrefix(clipPrefix) { return ("items", String(recordName.dropFirst(clipPrefix.count))) }
        if recordName.hasPrefix(folderPrefix) { return ("folders", String(recordName.dropFirst(folderPrefix.count))) }
        return nil
    }
}
