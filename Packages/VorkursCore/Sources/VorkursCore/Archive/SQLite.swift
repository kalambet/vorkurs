import Foundation
import CSQLite

enum SQLValue: Sendable {
    case text(String), integer(Int64), real(Double), null
    var string: String { switch self { case .text(let s): s; case .integer(let n): String(n); case .real(let n): String(n); case .null: "" } }
    var int: Int { Int(string) ?? 0 }
    var double: Double { Double(string) ?? 0 }
}
// SQLite is opened FULLMUTEX. The recursive lock also serializes multi-statement transactions.
final class SQLite: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    init(path: String) throws {
        guard sqlite3_libversion_number() >= 3_051_003 else { throw VorkursError.message("SQLite 3.51.3 or newer required") }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { throw VorkursError.message("Cannot open archive") }
        sqlite3_busy_timeout(db, 3000)
        try exec("PRAGMA foreign_keys=ON; PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;")
    }
    deinit { sqlite3_close(db) }
    func exec(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }
    @discardableResult func run(_ sql: String, _ values: [SQLValue] = []) throws -> [[String: SQLValue]] {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            let index = Int32(i + 1)
            let status: Int32
            switch value {
            case .text(let s): status = s.withCString { sqlite3_bind_text(statement, index, $0, Int32(s.utf8.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            case .integer(let n): status = sqlite3_bind_int64(statement, index, n)
            case .real(let n): status = sqlite3_bind_double(statement, index, n)
            case .null: status = sqlite3_bind_null(statement, index)
            }
            guard status == SQLITE_OK else { throw failure() }
        }
        var rows: [[String: SQLValue]] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            var row: [String: SQLValue] = [:]
            for i in 0..<sqlite3_column_count(statement) {
                let key = String(cString: sqlite3_column_name(statement, i))
                switch sqlite3_column_type(statement, i) {
                case SQLITE_INTEGER: row[key] = .integer(sqlite3_column_int64(statement, i))
                case SQLITE_FLOAT: row[key] = .real(sqlite3_column_double(statement, i))
                case SQLITE_TEXT:
                    if let text = sqlite3_column_text(statement, i) { row[key] = .text(String(decoding: UnsafeBufferPointer(start: text, count: Int(sqlite3_column_bytes(statement, i))), as: UTF8.self)) }
                default: row[key] = .null
                }
            }
            rows.append(row); status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw failure() }
        return rows
    }
    func transaction<T>(_ block: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE")
        do { let value = try block(); try exec("COMMIT"); return value }
        catch { try? exec("ROLLBACK"); throw error }
    }
    func backup(to url: URL) throws {
        lock.lock(); defer { lock.unlock() }
        guard !FileManager.default.fileExists(atPath: url.path) else { throw VorkursError.message("Backup destination already exists") }
        var destination: OpaquePointer?
        guard sqlite3_open_v2(url.path, &destination, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(destination); throw VorkursError.message("Cannot create archive backup")
        }
        var succeeded = false
        defer { sqlite3_close(destination); if !succeeded { try? FileManager.default.removeItem(at: url) } }
        guard let backup = sqlite3_backup_init(destination, "main", db, "main") else { throw VorkursError.message("Cannot initialize archive backup") }
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        var result: Int32
        repeat {
            result = sqlite3_backup_step(backup, 256)
            if result == SQLITE_BUSY || result == SQLITE_LOCKED { Thread.sleep(forTimeInterval: 0.01) }
        } while [SQLITE_OK, SQLITE_BUSY, SQLITE_LOCKED].contains(result) && ProcessInfo.processInfo.systemUptime < deadline
        let finished = sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE, finished == SQLITE_OK else { throw VorkursError.message("Archive backup did not complete") }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        succeeded = true
    }
    private func failure() -> VorkursError { .message("Archive operation failed (SQLite \(sqlite3_errcode(db))). No changes from the failed transaction were committed.") }
}
extension Dictionary where Key == String, Value == SQLValue {
    func text(_ key: String) -> String { self[key]?.string ?? "" }
    func number(_ key: String) -> Int { self[key]?.int ?? 0 }
    func decimal(_ key: String) -> Double { self[key]?.double ?? 0 }
}
