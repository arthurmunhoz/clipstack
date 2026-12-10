import CloudKit
import Combine
import Foundation

/// Syncs ClipStore with the user's private iCloud database using CKSyncEngine.
///
/// Records live in the "Clips" zone: "Clip" records (`clip-<uuid>`) and "Folder" records (`folder-<uuid>`).
/// Text fields are stored as encrypted values; the full clipboard payload goes in a CKAsset.
/// Only the Mac app and the iPhone app run the engine; extensions write to the database and,
/// for the share extension, upload directly with `uploadNow`.
final class CloudSync: NSObject, ObservableObject, CKSyncEngineDelegate, @unchecked Sendable {
    static let shared = CloudSync()
    static let containerID = "iCloud.com.bluedevils.clipstack"
    static let zoneID = CKRecordZone.ID(zoneName: "Clips", ownerName: CKCurrentUserDefaultName)
    /// Larger payloads sync as text + thumbnail only.
    static let maxPayloadBytes = 20 * 1024 * 1024
    /// Long text goes only in the payload (records are limited to 1 MB).
    static let maxInlineTextBytes = 200_000

    enum Status: Equatable {
        case off, starting, syncing, upToDate, noAccount, locked, error(String)

        var label: String {
            switch self {
            case .off: return "Off"
            case .starting: return "Starting…"
            case .syncing: return "Syncing…"
            case .upToDate: return "Up to date"
            case .noAccount: return "Sign in to iCloud to sync"
            case .locked: return "Sync is part of ClipStack Pro"
            case .error(let m): return m
            }
        }
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var lastSync: Date?

    static var isEnabled: Bool {
        get { SharedDefaults.store.object(forKey: "syncEnabled") as? Bool ?? true }
        set { SharedDefaults.store.set(newValue, forKey: "syncEnabled") }
    }

    private var engine: CKSyncEngine?
    private let store = ClipStore.shared
    private lazy var container = CKContainer(identifier: Self.containerID)
    private let uploadDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClipStackUploads", isDirectory: true)

    // MARK: Lifecycle

    func start() {
        guard Pro.canSync else { status = .locked; return }
        guard Self.isEnabled, engine == nil else { return }
        status = .starting
        var savedState: CKSyncEngine.State.Serialization?
        if let data = store.meta("syncState") {
            savedState = try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
        }
        let config = CKSyncEngine.Configuration(database: container.privateCloudDatabase,
                                                stateSerialization: savedState, delegate: self)
        let engine = CKSyncEngine(config)
        self.engine = engine
        if savedState == nil {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
        }
        store.onLocalChange = { [weak self] in self?.enqueueLocalChanges() }
        enqueueLocalChanges()
        container.accountStatus { [weak self] accountStatus, _ in
            DispatchQueue.main.async {
                if accountStatus != .available { self?.status = .noAccount }
            }
        }
        Task { await syncNow() }
    }

    func stop() {
        engine = nil
        store.onLocalChange = nil
        status = .off
    }

    /// Starts or stops the engine when Pro or the free trial begins or ends.
    func applyAccess() {
        if Pro.canSync {
            if status == .locked { status = .off }
            start()
        } else if engine != nil || status != .locked {
            stop()
            status = .locked
        }
    }

    func setEnabled(_ on: Bool) {
        Self.isEnabled = on
        on ? start() : stop()
    }

    /// Fetches remote changes and sends local ones now.
    func syncNow() async {
        guard Pro.canSync, let engine else { return }
        await MainActor.run { self.enqueueLocalChanges() }
        do {
            try await engine.fetchChanges()
            try await engine.sendChanges()
        } catch {
            await MainActor.run { self.status = .error(Self.describe(error)) }
        }
    }

    /// Queues every dirty row and tombstone (including ones written by other processes).
    func enqueueLocalChanges() {
        guard let engine else { return }
        let saves = store.dirtyRecordNames().map {
            CKSyncEngine.PendingRecordZoneChange.saveRecord(CKRecord.ID(recordName: $0, zoneID: Self.zoneID))
        }
        let deletes = store.tombstoneNames().map {
            CKSyncEngine.PendingRecordZoneChange.deleteRecord(CKRecord.ID(recordName: $0, zoneID: Self.zoneID))
        }
        let pending = Set(engine.state.pendingRecordZoneChanges)
        let new = (saves + deletes).filter { !pending.contains($0) }
        if !new.isEmpty { engine.state.add(pendingRecordZoneChanges: new) }
    }

    // MARK: CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        await MainActor.run { self.handle(event, engine: syncEngine) }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                   syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope = context.options.scope
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { scope.contains($0) }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { recordID in
            await MainActor.run { self.record(for: recordID) }
        }
    }

    private func handle(_ event: CKSyncEngine.Event, engine: CKSyncEngine) {
        switch event {
        case .stateUpdate(let e):
            store.setMeta("syncState", try? JSONEncoder().encode(e.stateSerialization))

        case .accountChange(let e):
            switch e.changeType {
            case .signIn:
                engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
                store.resetSyncMetadata()
                enqueueLocalChanges()
                status = .syncing
            case .signOut, .switchAccounts:
                store.resetSyncMetadata()
                store.setMeta("syncState", nil)
                status = .noAccount
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let e):
            if e.deletions.contains(where: { $0.zoneID == Self.zoneID }) {
                // The zone was deleted (e.g. iCloud data reset): upload everything again.
                store.resetSyncMetadata()
                engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
                enqueueLocalChanges()
            }

        case .fetchedRecordZoneChanges(let e):
            store.batch {
                for modification in e.modifications { apply(modification.record) }
                for deletion in e.deletions { store.applyRemoteDeletion(recordName: deletion.recordID.recordName) }
            }
            enqueueLocalChanges() // duplicate merges can create tombstones

        case .sentRecordZoneChanges(let e):
            for record in e.savedRecords {
                store.markSaved(recordName: record.recordID.recordName, systemFields: Self.systemFields(record),
                                modified: record["modified"] as? Date)
                removeUploadFile(record.recordID.recordName)
            }
            for failure in e.failedRecordSaves {
                handleFailedSave(failure.record, failure.error, engine: engine)
                removeUploadFile(failure.record.recordID.recordName)
            }
            for id in e.deletedRecordIDs { store.clearTombstone(id.recordName) }
            for (id, error) in e.failedRecordDeletes where error.code == .unknownItem {
                store.clearTombstone(id.recordName)
            }

        case .willFetchChanges, .willSendChanges:
            if status != .noAccount { status = .syncing }

        case .didFetchChanges, .didSendChanges:
            if status != .noAccount {
                status = .upToDate
                lastSync = Date()
            }

        default:
            break
        }
    }

    private func handleFailedSave(_ record: CKRecord, _ error: CKError, engine: CKSyncEngine) {
        let name = record.recordID.recordName
        let retry = CKSyncEngine.PendingRecordZoneChange.saveRecord(record.recordID)
        switch error.code {
        case .serverRecordChanged:
            // Someone else changed it: merge (newest edit wins), then upload again if ours is newer.
            if let server = error.serverRecord {
                apply(server)
                store.setSystemFields(recordName: name, Self.systemFields(server))
            }
            enqueueLocalChanges()
        case .zoneNotFound:
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
            store.setSystemFields(recordName: name, nil)
            engine.state.add(pendingRecordZoneChanges: [retry])
        case .unknownItem:
            store.setSystemFields(recordName: name, nil)
            engine.state.add(pendingRecordZoneChanges: [retry])
        case .quotaExceeded:
            status = .error("iCloud storage is full")
        default:
            NSLog("ClipStack sync: failed to save \(name): \(error)")
        }
    }

    // MARK: Records

    /// Builds the record to upload for a pending save (nil if the row no longer exists).
    func record(for id: CKRecord.ID) -> CKRecord? {
        let name = id.recordName
        if name.hasPrefix(ClipStore.clipPrefix) {
            guard let clip = store.syncClip(uuid: String(name.dropFirst(ClipStore.clipPrefix.count))) else { return nil }
            return clipRecord(clip, id: id)
        }
        if name.hasPrefix(ClipStore.folderPrefix) {
            guard let folder = store.syncFolder(uuid: String(name.dropFirst(ClipStore.folderPrefix.count))) else { return nil }
            let r = Self.baseRecord(type: "Folder", id: id, systemFields: folder.systemFields)
            r.encryptedValues["name"] = folder.name
            r["modified"] = folder.modified
            return r
        }
        return nil
    }

    private func clipRecord(_ c: SyncClip, id: CKRecord.ID) -> CKRecord {
        let r = Self.baseRecord(type: "Clip", id: id, systemFields: c.systemFields)
        r["kind"] = c.kind.rawValue
        r["created"] = c.created
        r["lastUsed"] = c.lastUsed
        r["useCount"] = c.useCount
        r["pinned"] = c.pinned ? 1 : 0
        r["folder"] = c.folderUUID
        r["size"] = c.size
        r["modified"] = c.modified
        r.encryptedValues["hash"] = c.hash
        r.encryptedValues["title"] = c.title
        r.encryptedValues["label"] = c.label
        r["pinOrder"] = c.pinOrder
        r.encryptedValues["sourceName"] = c.sourceName
        r.encryptedValues["sourceBundle"] = c.sourceBundle
        r.encryptedValues["thumb"] = c.thumb
        if let text = c.text, text.utf8.count <= Self.maxInlineTextBytes {
            r.encryptedValues["text"] = text
        } else {
            r.encryptedValues["text"] = nil
        }
        r["payload"] = payloadAsset(c)
        return r
    }

    private func payloadAsset(_ c: SyncClip) -> CKAsset? {
        guard var reps = c.reps, !reps.isEmpty else { return nil }
        // PNG is enough when both PNG and TIFF are present; TIFFs are huge.
        reps = reps.map { item in
            item.contains { $0.type == PasteboardType.png } ? item.filter { $0.type != PasteboardType.tiff } : item
        }
        guard let data = try? PropertyListEncoder().encode(reps), data.count <= Self.maxPayloadBytes else { return nil }
        try? FileManager.default.createDirectory(at: uploadDirectory, withIntermediateDirectories: true)
        let url = uploadDirectory.appendingPathComponent(ClipStore.clipPrefix + c.uuid)
        do {
            try data.write(to: url, options: .atomic)
            return CKAsset(fileURL: url)
        } catch {
            return nil
        }
    }

    private func removeUploadFile(_ recordName: String) {
        try? FileManager.default.removeItem(at: uploadDirectory.appendingPathComponent(recordName))
    }

    /// Applies a downloaded record to the local database.
    private func apply(_ record: CKRecord) {
        let name = record.recordID.recordName
        let system = Self.systemFields(record)
        let modified = record["modified"] as? Date ?? Date(timeIntervalSince1970: 0)
        if record.recordType == "Folder" {
            store.applyRemote(SyncFolder(uuid: String(name.dropFirst(ClipStore.folderPrefix.count)),
                                         name: record.encryptedValues["name"] as? String ?? "",
                                         modified: modified, systemFields: system))
            return
        }
        guard record.recordType == "Clip" else { return }
        var reps: [PasteboardItemReps]?
        if let asset = record["payload"] as? CKAsset, let url = asset.fileURL, let data = try? Data(contentsOf: url) {
            reps = try? PropertyListDecoder().decode([PasteboardItemReps].self, from: data)
        }
        var text = record.encryptedValues["text"] as? String
        if text == nil, let rep = reps?.first?.first(where: { $0.type == PasteboardType.plainText }) {
            text = String(data: rep.data, encoding: .utf8)
        }
        store.applyRemote(SyncClip(
            uuid: String(name.dropFirst(ClipStore.clipPrefix.count)),
            hash: record.encryptedValues["hash"] as? String ?? name,
            kind: ClipKind(rawValue: record["kind"] as? Int ?? 0) ?? .text,
            text: text,
            title: record.encryptedValues["title"] as? String ?? "",
            sourceBundle: record.encryptedValues["sourceBundle"] as? String,
            sourceName: record.encryptedValues["sourceName"] as? String,
            created: record["created"] as? Date ?? modified,
            lastUsed: record["lastUsed"] as? Date ?? modified,
            useCount: record["useCount"] as? Int ?? 1,
            pinned: (record["pinned"] as? Int ?? 0) != 0,
            folderUUID: record["folder"] as? String,
            size: record["size"] as? Int ?? 0,
            thumb: record.encryptedValues["thumb"] as? Data,
            modified: modified,
            label: record.encryptedValues["label"] as? String,
            pinOrder: record["pinOrder"] as? Double,
            reps: reps,
            systemFields: system))
    }

    private static func baseRecord(type: String, id: CKRecord.ID, systemFields: Data?) -> CKRecord {
        if let systemFields, let coder = try? NSKeyedUnarchiver(forReadingFrom: systemFields) {
            coder.requiresSecureCoding = true
            defer { coder.finishDecoding() }
            if let record = CKRecord(coder: coder) { return record }
        }
        return CKRecord(recordType: type, recordID: id)
    }

    static func systemFields(_ record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private static func describe(_ error: Error) -> String {
        guard let ck = error as? CKError else { return error.localizedDescription }
        switch ck.code {
        case .notAuthenticated: return "Sign in to iCloud to sync"
        case .networkUnavailable, .networkFailure: return "Offline — will sync when connected"
        case .quotaExceeded: return "iCloud storage is full"
        default: return ck.localizedDescription
        }
    }

    // MARK: Direct pull (keyboard)

    private var lastPull: Date?
    private var pulling = false

    /// Downloads clips changed on other devices since the last pull, without the sync engine.
    /// The keyboard calls this when it appears so new Mac copies show up without opening the app.
    /// It skips the payload asset (keyboard memory is tight); the app fills it in on its next sync.
    /// Returns true if anything changed.
    @MainActor
    func pullRecent() async -> Bool {
        func note(_ m: String) { SharedDefaults.store.set("\(Date()) \(m)", forKey: "lastPullResult") }
        guard Self.isEnabled, Pro.canSync else { note("sync off or locked"); return false }
        guard !pulling else { return false }
        if let last = lastPull, Date().timeIntervalSince(last) < 5 { return false }
        note("started")
        pulling = true
        lastPull = Date()
        defer { pulling = false }
        let tokenKey = "extPullToken"
        var token = store.meta(tokenKey).flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
        }
        let keys = ["kind", "created", "lastUsed", "useCount", "pinned", "folder", "size", "modified",
                    "hash", "title", "label", "pinOrder", "sourceName", "sourceBundle", "thumb", "text", "name"]
        var changed = false
        do {
            var more = true
            while more {
                let r = try await container.privateCloudDatabase.recordZoneChanges(
                    inZoneWith: Self.zoneID, since: token, desiredKeys: keys, resultsLimit: 200)
                let records = r.modificationResultsByID.values.compactMap { try? $0.get().record }
                if !records.isEmpty || !r.deletions.isEmpty {
                    store.batch {
                        for record in records { apply(record) }
                        for d in r.deletions { store.applyRemoteDeletion(recordName: d.recordID.recordName) }
                    }
                    changed = true
                }
                token = r.changeToken
                store.setMeta(tokenKey, try? NSKeyedArchiver.archivedData(withRootObject: r.changeToken,
                                                                         requiringSecureCoding: true))
                more = r.moreComing
                note("page: \(records.count) records, \(r.deletions.count) deletions, more=\(more)")
            }
            note("done, changed=\(changed)")
        } catch let error as CKError where error.code == .changeTokenExpired || error.code == .zoneNotFound {
            store.setMeta(tokenKey, nil)
            note("token reset: \(error)")
        } catch {
            note("error: \(error)")
        }
        return changed
    }

    // MARK: Direct upload (share extension)

    /// Uploads one item right away without the sync engine. Used by the share extension,
    /// which can't keep a CKSyncEngine running. The main app reconciles later.
    func uploadNow(itemUUID: String) async -> Bool {
        guard Self.isEnabled, Pro.canSync else { return false }
        let id = CKRecord.ID(recordName: ClipStore.clipPrefix + itemUUID, zoneID: Self.zoneID)
        guard let record = await MainActor.run(body: { self.record(for: id) }) else { return false }
        do {
            let (saved, _) = try await container.privateCloudDatabase.modifyRecords(saving: [record], deleting: [],
                                                                                    savePolicy: .changedKeys)
            if case .success(let r)? = saved[id] {
                await MainActor.run {
                    self.store.markSaved(recordName: id.recordName, systemFields: Self.systemFields(r),
                                         modified: r["modified"] as? Date)
                }
            }
            removeUploadFile(id.recordName)
            return true
        } catch {
            removeUploadFile(id.recordName)
            return false
        }
    }
}
