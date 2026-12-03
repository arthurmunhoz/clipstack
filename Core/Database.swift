import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum DBError: Error, CustomStringConvertible {
    case open(String), prepare(String), exec(String)
    var description: String {
        switch self {
        case .open(let m), .prepare(let m), .exec(let m): return m
        }
    }
}

enum SQLValue {
    case int(Int64), double(Double), text(String), blob(Data), null

    static func text(_ s: String?) -> SQLValue { s.map { .text($0) } ?? .null }
    static func int(_ i: Int64?) -> SQLValue { i.map { .int($0) } ?? .null }
    static func blob(_ d: Data?) -> SQLValue { d.map { .blob($0) } ?? .null }
}

/// Minimal synchronous SQLite wrapper. All access happens on the main thread.
final class Database {
    private(set) var handle: OpaquePointer?

    init(path: String) throws {
        if sqlite3_open(path, &handle) != SQLITE_OK {
            throw DBError.open(String(cString: sqlite3_errmsg(handle)))
        }
        // The iOS app, keyboard, widget and share extension may open the same file at once.
        sqlite3_busy_timeout(handle, 3000)
        try exec("PRAGMA journal_mode=WAL")
        try exec("PRAGMA foreign_keys=ON")
    }

    deinit { sqlite3_close(handle) }

    func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(err)
            throw DBError.exec(msg)
        }
    }

    func execute(_ sql: String, _ args: [SQLValue] = []) throws {
        let st = try Statement(self, sql)
        st.bind(args)
        let rc = sqlite3_step(st.stmt)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            throw DBError.exec(String(cString: sqlite3_errmsg(handle)))
        }
    }

    func query(_ sql: String, _ args: [SQLValue] = [], _ row: (Statement) -> Void) throws {
        let st = try Statement(self, sql)
        st.bind(args)
        while sqlite3_step(st.stmt) == SQLITE_ROW { row(st) }
    }

    var lastInsertID: Int64 { sqlite3_last_insert_rowid(handle) }

    func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            try body()
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }
}

final class Statement {
    let stmt: OpaquePointer

    init(_ db: Database, _ sql: String) throws {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db.handle, sql, -1, &s, nil) == SQLITE_OK, let s else {
            throw DBError.prepare(String(cString: sqlite3_errmsg(db.handle)) + " — " + sql)
        }
        stmt = s
    }

    deinit { sqlite3_finalize(stmt) }

    func bind(_ args: [SQLValue]) {
        for (i, v) in args.enumerated() {
            let idx = Int32(i + 1)
            switch v {
            case .int(let x): sqlite3_bind_int64(stmt, idx, x)
            case .double(let x): sqlite3_bind_double(stmt, idx, x)
            case .text(let x): sqlite3_bind_text(stmt, idx, x, -1, SQLITE_TRANSIENT)
            case .blob(let d):
                if d.isEmpty {
                    sqlite3_bind_zeroblob(stmt, idx, 0)
                } else {
                    d.withUnsafeBytes { p in
                        _ = sqlite3_bind_blob(stmt, idx, p.baseAddress, Int32(d.count), SQLITE_TRANSIENT)
                    }
                }
            case .null: sqlite3_bind_null(stmt, idx)
            }
        }
    }

    func isNull(_ c: Int32) -> Bool { sqlite3_column_type(stmt, c) == SQLITE_NULL }
    func int(_ c: Int32) -> Int64 { sqlite3_column_int64(stmt, c) }
    func double(_ c: Int32) -> Double { sqlite3_column_double(stmt, c) }
    func text(_ c: Int32) -> String? {
        guard let p = sqlite3_column_text(stmt, c) else { return nil }
        return String(cString: p)
    }
    func blob(_ c: Int32) -> Data? {
        if isNull(c) { return nil }
        let n = Int(sqlite3_column_bytes(stmt, c))
        guard n > 0, let p = sqlite3_column_blob(stmt, c) else { return Data() }
        return Data(bytes: p, count: n)
    }
}
