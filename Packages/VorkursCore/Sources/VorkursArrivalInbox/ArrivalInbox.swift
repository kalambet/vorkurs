import Foundation
import CSQLite

/// Every access to the connection is serialized; callback admission never waits on the local lock.
public final class ArrivalInbox: @unchecked Sendable {
    public static let groupIdentifier = "6TAUQFD29R.dev.kalambet.apps.Vorkurs.Arrivals"
    private var db: OpaquePointer?
    private let lock = NSLock()
    private let capacity: Int
    public static func sharedContainer() throws -> ArrivalInbox {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier) else {
            throw ArrivalInboxError.unavailableGroup
        }
        return try ArrivalInbox(directory: folder.appendingPathComponent("ArrivalInbox", isDirectory: true))
    }
    public init(directory: URL, capacity: Int = 4096) throws {
        self.capacity = min(4096, max(1, capacity))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = directory.appendingPathComponent("arrivals.sqlite").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let code = sqlite3_errcode(db); sqlite3_close(db); db = nil
            throw ArrivalInboxError.database(code)
        }
        do {
            sqlite3_busy_timeout(db, 50)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA wal_autocheckpoint=0;")
            guard try scalar("PRAGMA user_version") <= 1 else { throw ArrivalInboxError.newerSchema }
            try exec("""
            BEGIN IMMEDIATE;
            CREATE TABLE IF NOT EXISTS arrivals(sequence INTEGER PRIMARY KEY AUTOINCREMENT,receipt TEXT UNIQUE NOT NULL,observed REAL NOT NULL,payload BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS metrics(singleton INTEGER PRIMARY KEY CHECK(singleton=1),last_callback REAL,rejected INTEGER NOT NULL DEFAULT 0,needs_reconciliation INTEGER NOT NULL DEFAULT 0);
            INSERT OR IGNORE INTO metrics(singleton) VALUES(1);
            PRAGMA user_version=1;
            COMMIT;
            """)
            // Early feasibility builds used the same envelope format without loss status.
            if try scalar("SELECT count(*) FROM pragma_table_info('metrics') WHERE name='needs_reconciliation'") == 0 {
                try exec("ALTER TABLE metrics ADD COLUMN needs_reconciliation INTEGER NOT NULL DEFAULT 0")
            }
            if try scalar("SELECT count(*) FROM pragma_table_info('metrics') WHERE name='instance_id'") == 0 {
                try exec("ALTER TABLE metrics ADD COLUMN instance_id TEXT")
            }
            let identity = try prepare("UPDATE metrics SET instance_id=? WHERE instance_id IS NULL")
            defer { sqlite3_finalize(identity) }
            try bind(UUID().uuidString, at: 1, to: identity)
            guard sqlite3_step(identity) == SQLITE_DONE else { throw failure() }
        } catch { sqlite3_close(db); db = nil; throw error }
    }
    deinit { sqlite3_close(db) }

    public func append(_ envelope: ArrivalEnvelope) throws {
        guard lock.try() else { throw ArrivalInboxError.busy }
        defer { lock.unlock() }
        let data: Data
        do { data = try envelope.encoded() }
        catch { try? exec("UPDATE metrics SET rejected=rejected+1,needs_reconciliation=1 WHERE singleton=1 AND needs_reconciliation=0"); throw error }
        try exec("BEGIN IMMEDIATE")
        do {
            let duplicate = try prepare("SELECT 1 FROM arrivals WHERE receipt=?")
            defer { sqlite3_finalize(duplicate) }
            try bind(envelope.receiptID.uuidString, at: 1, to: duplicate)
            if sqlite3_step(duplicate) == SQLITE_ROW { try exec("COMMIT"); return }
            let count = try scalar("SELECT count(*) FROM arrivals")
            if count >= capacity {
                try exec("UPDATE metrics SET rejected=rejected+1,needs_reconciliation=1 WHERE singleton=1 AND needs_reconciliation=0; COMMIT;")
                throw ArrivalInboxError.capacity
            }
            let statement = try prepare("INSERT OR IGNORE INTO arrivals(receipt,observed,payload) VALUES(?,?,?)")
            defer { sqlite3_finalize(statement) }
            try bind(envelope.receiptID.uuidString, at: 1, to: statement)
            guard sqlite3_bind_double(statement, 2, envelope.observedAt.timeIntervalSince1970) == SQLITE_OK else { throw failure() }
            let result = data.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32($0.count), transient) }
            guard result == SQLITE_OK, sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
            let update = try prepare("UPDATE metrics SET last_callback=MAX(COALESCE(last_callback,0),?) WHERE singleton=1")
            defer { sqlite3_finalize(update) }
            guard sqlite3_bind_double(update, 1, envelope.observedAt.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_step(update) == SQLITE_DONE else { throw failure() }
            try exec("COMMIT")
        } catch { try? exec("ROLLBACK"); throw error }
    }
    public func pending(limit: Int = 16) throws -> [ArrivalReceipt] {
        lock.lock(); defer { lock.unlock() }
        var rows: [ArrivalReceipt] = [], corrupt: [Int64] = []
        do {
            let statement = try prepare("SELECT sequence,payload,receipt FROM arrivals ORDER BY sequence LIMIT ?")
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int(statement, 1, Int32(min(64, max(1, limit))))
            var result = sqlite3_step(statement)
            while result == SQLITE_ROW {
                let sequence = sqlite3_column_int64(statement, 0)
                do {
                    let size = Int(sqlite3_column_bytes(statement, 1))
                    guard size > 0, size <= 16_384, let bytes = sqlite3_column_blob(statement, 1) else { throw ArrivalInboxError.invalidEnvelope }
                    let envelope = try JSONDecoder().decode(ArrivalEnvelope.self, from: Data(bytes: bytes, count: size))
                    _ = try envelope.encoded()
                    guard let receipt = sqlite3_column_text(statement, 2),
                          String(cString: receipt) == envelope.receiptID.uuidString else { throw ArrivalInboxError.invalidEnvelope }
                    rows.append(ArrivalReceipt(sequence: sequence, envelope: envelope))
                } catch { corrupt.append(sequence) }
                result = sqlite3_step(statement)
            }
            guard result == SQLITE_DONE else { throw failure() }
        }
        if !corrupt.isEmpty {
            try exec("BEGIN IMMEDIATE")
            do {
                for sequence in corrupt { try exec("DELETE FROM arrivals WHERE sequence=\(sequence)") }
                try exec("UPDATE metrics SET rejected=rejected+\(corrupt.count),needs_reconciliation=1 WHERE singleton=1; COMMIT;")
            } catch { try? exec("ROLLBACK"); throw error }
        }
        return rows
    }
    /// Acknowledge only the observed cumulative loss count. A newer loss remains pending.
    public func acknowledgeLosses(through count: Int) throws {
        lock.lock(); defer { lock.unlock() }
        let statement = try prepare("UPDATE metrics SET needs_reconciliation=0 WHERE singleton=1 AND rejected=?")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(count))
        guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
    }
    public func contains(receiptID: UUID) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        let statement = try prepare("SELECT 1 FROM arrivals WHERE receipt=?")
        defer { sqlite3_finalize(statement) }
        try bind(receiptID.uuidString, at: 1, to: statement)
        let result = sqlite3_step(statement)
        guard result == SQLITE_ROW || result == SQLITE_DONE else { throw failure() }
        return result == SQLITE_ROW
    }
    public func status() throws -> ArrivalInboxStatus {
        lock.lock(); defer { lock.unlock() }
        let count = try scalar("SELECT count(*) FROM arrivals")
        let statement = try prepare("SELECT last_callback,rejected,needs_reconciliation,instance_id FROM metrics WHERE singleton=1")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw failure() }
        guard let instance = sqlite3_column_text(statement, 3) else { throw failure() }
        return ArrivalInboxStatus(instanceID: String(cString: instance), pending: count, lastCallback: sqlite3_column_type(statement, 0) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 0), rejected: Int(sqlite3_column_int64(statement, 1)), reconciliationRequired: sqlite3_column_int(statement, 2) != 0)
    }
    /// Call only after the host has committed this receipt to its archive.
    public func acknowledge(_ receipt: ArrivalReceipt) throws {
        lock.lock(); defer { lock.unlock() }
        let statement = try prepare("DELETE FROM arrivals WHERE sequence=? AND receipt=?")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, receipt.sequence)
        try bind(receipt.envelope.receiptID.uuidString, at: 2, to: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
    }
    public func maintain(now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        let statement = try prepare("DELETE FROM arrivals WHERE observed<?")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, now.timeIntervalSince1970 - 7 * 86400)
        try exec("BEGIN IMMEDIATE")
        do {
            guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
            let removed = sqlite3_changes(db)
            try exec("UPDATE metrics SET rejected=rejected+\(removed),needs_reconciliation=MAX(needs_reconciliation,\(removed)>0) WHERE singleton=1; COMMIT;")
        } catch { try? exec("ROLLBACK"); throw error }
        sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_PASSIVE, nil, nil)
    }
    private var transient: sqlite3_destructor_type { unsafeBitCast(-1, to: sqlite3_destructor_type.self) }
    private func bind(_ text: String, at index: Int32, to statement: OpaquePointer) throws {
        let status = text.withCString { sqlite3_bind_text(statement, index, $0, Int32(text.utf8.count), transient) }
        guard status == SQLITE_OK else { throw failure() }
    }
    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        return statement
    }
    private func scalar(_ sql: String) throws -> Int {
        let statement = try prepare(sql); defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw failure() }
        return Int(sqlite3_column_int64(statement, 0))
    }
    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }
    private func failure() -> ArrivalInboxError { .database(sqlite3_errcode(db)) }
}
