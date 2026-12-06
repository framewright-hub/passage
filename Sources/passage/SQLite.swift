import Foundation
import SQLite3

struct SQLiteError: Error, CustomStringConvertible {
    let description: String
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class DB {
    private(set) var handle: OpaquePointer?

    init(path: String, readOnly: Bool = false) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        if sqlite3_open_v2(path, &handle, flags, nil) != SQLITE_OK {
            let message = String(cString: sqlite3_errmsg(handle))
            sqlite3_close(handle); handle = nil
            throw SQLiteError(description: "cannot open \(path): \(message)")
        }
        // the indexer writes while the window and the MCP server read: wait a moment instead of failing with "busy"
        sqlite3_busy_timeout(handle, 5000)
    }

    deinit { sqlite3_close(handle) }

    func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            throw SQLiteError(description: "\(msg) in: \(sql.prefix(120))")
        }
    }

    func prepare(_ sql: String) throws -> Stmt {
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) != SQLITE_OK {
            throw SQLiteError(description: "\(String(cString: sqlite3_errmsg(handle))) in: \(sql.prefix(160))")
        }
        return Stmt(stmt!)
    }

    func tableExists(_ name: String) -> Bool {
        guard let s = try? prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?") else { return false }
        s.bind(1, name)
        return s.step()
    }

    var lastInsertID: Int64 { sqlite3_last_insert_rowid(handle) }
}

final class Stmt {
    let raw: OpaquePointer
    init(_ raw: OpaquePointer) { self.raw = raw }
    deinit { sqlite3_finalize(raw) }

    func bind(_ i: Int32, _ v: String?) {
        if let v { sqlite3_bind_text(raw, i, v, -1, SQLITE_TRANSIENT) } else { sqlite3_bind_null(raw, i) }
    }
    func bind(_ i: Int32, _ v: Int64) { sqlite3_bind_int64(raw, i, v) }
    func bind(_ i: Int32, _ v: Double) { sqlite3_bind_double(raw, i, v) }
    func bind(_ i: Int32, _ data: Data) {
        data.withUnsafeBytes { buf in
            _ = sqlite3_bind_blob(raw, i, buf.baseAddress, Int32(buf.count), SQLITE_TRANSIENT)
        }
    }

    @discardableResult
    func step() -> Bool { sqlite3_step(raw) == SQLITE_ROW }

    func run() throws {
        let rc = sqlite3_step(raw)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            throw SQLiteError(description: String(cString: sqlite3_errmsg(sqlite3_db_handle(raw))))
        }
        sqlite3_reset(raw)
        sqlite3_clear_bindings(raw)
    }

    func reset() { sqlite3_reset(raw); sqlite3_clear_bindings(raw) }

    func string(_ c: Int32) -> String? {
        guard let p = sqlite3_column_text(raw, c) else { return nil }
        return String(cString: p)
    }
    func int(_ c: Int32) -> Int64 { sqlite3_column_int64(raw, c) }
    func double(_ c: Int32) -> Double { sqlite3_column_double(raw, c) }
    func data(_ c: Int32) -> Data {
        let n = Int(sqlite3_column_bytes(raw, c))
        guard n > 0, let p = sqlite3_column_blob(raw, c) else { return Data() }
        return Data(bytes: p, count: n)
    }
    func isNull(_ c: Int32) -> Bool { sqlite3_column_type(raw, c) == SQLITE_NULL }
}
