import Foundation
import CryptoKit

public actor ArchiveStore {
    var diagnosticsWriteWarning: String?
    var diagnosticsDroppedEvents = 0
    var diagnosticsWriteHook: (@Sendable () throws -> Void)?
    var activityWriteWarning: String?
    let db: SQLite
    public let directory: URL
    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("archive.sqlite")
        db = try SQLite(path: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let version = try db.run("PRAGMA user_version").first?.number("user_version") ?? 0
        guard version <= 6 else { throw VorkursError.message("Archive was created by a newer Vorkurs version") }
        if version == 0 { try db.transaction { try db.exec(Self.schema) } }
        if version < 2 { try db.transaction { try db.exec(Self.checkpointSchema) } }
        if version < 3 { try db.transaction { try db.exec(Self.roundSchema) } }
        if version < 4 { try db.transaction { try db.exec(Self.arrivalSchema) } }
        if version < 5 { try db.transaction { try db.exec(Self.diagnosticsSchema) } }
        if version < 6 {
            if version > 0 {
                let folder = directory.appendingPathComponent("Backups", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try db.backup(to: folder.appendingPathComponent("pre-integrations-\(UUID().uuidString).sqlite"))
            }
            try db.transaction { try db.exec(Self.integrationSchema) }
        }
    }
    public static var defaultDirectory: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Vorkurs") }
    private static let schema = """
    CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value INTEGER NOT NULL);
    INSERT OR IGNORE INTO meta VALUES('revision',0);
    CREATE TABLE IF NOT EXISTS mailboxes(id TEXT PRIMARY KEY, data TEXT NOT NULL, observed INTEGER NOT NULL, scanned REAL, error TEXT, scan_offset INTEGER DEFAULT 1);
    CREATE TABLE IF NOT EXISTS messages(rowid INTEGER PRIMARY KEY, id TEXT UNIQUE NOT NULL, locator TEXT UNIQUE NOT NULL, mailbox_id TEXT NOT NULL, local_id INTEGER NOT NULL, rfc_id TEXT NOT NULL, subject TEXT NOT NULL, sender TEXT NOT NULL, sender_address TEXT NOT NULL, correspondents TEXT NOT NULL DEFAULT '', recipients TEXT NOT NULL DEFAULT '[]', sent REAL NOT NULL, received REAL NOT NULL, is_read INTEGER, flagged INTEGER, excluded INTEGER NOT NULL, body TEXT NOT NULL DEFAULT '', body_state TEXT NOT NULL DEFAULT 'pending', attachment_names TEXT NOT NULL DEFAULT '', attachments TEXT NOT NULL DEFAULT '[]', generation TEXT, misses INTEGER NOT NULL DEFAULT 0, source_missing INTEGER NOT NULL DEFAULT 0, attempts INTEGER NOT NULL DEFAULT 0, retry_at REAL NOT NULL DEFAULT 0);
    CREATE INDEX IF NOT EXISTS message_dates ON messages(received DESC,rowid DESC);
    CREATE INDEX IF NOT EXISTS message_source ON messages(mailbox_id,local_id);
    CREATE INDEX IF NOT EXISTS body_queue ON messages(body_state,retry_at);
    CREATE TABLE IF NOT EXISTS operations(key TEXT PRIMARY KEY, principal TEXT NOT NULL, kind TEXT NOT NULL, payload TEXT NOT NULL, status TEXT NOT NULL, result TEXT, created REAL NOT NULL, approved REAL);
    CREATE VIRTUAL TABLE IF NOT EXISTS message_fts USING fts5(subject,correspondents,body,attachment_names,content='messages',content_rowid='rowid',tokenize='unicode61');
    CREATE TRIGGER IF NOT EXISTS message_insert AFTER INSERT ON messages BEGIN
      INSERT INTO message_fts(rowid,subject,correspondents,body,attachment_names) VALUES(new.rowid,new.subject,new.correspondents,new.body,new.attachment_names);
    END;
    CREATE TRIGGER IF NOT EXISTS message_delete AFTER DELETE ON messages BEGIN
      INSERT INTO message_fts(message_fts,rowid,subject,correspondents,body,attachment_names) VALUES('delete',old.rowid,old.subject,old.correspondents,old.body,old.attachment_names);
    END;
    CREATE TRIGGER IF NOT EXISTS message_update AFTER UPDATE OF subject,correspondents,body,attachment_names ON messages BEGIN
      INSERT INTO message_fts(message_fts,rowid,subject,correspondents,body,attachment_names) VALUES('delete',old.rowid,old.subject,old.correspondents,old.body,old.attachment_names);
      INSERT INTO message_fts(rowid,subject,correspondents,body,attachment_names) VALUES(new.rowid,new.subject,new.correspondents,new.body,new.attachment_names);
    END;
    PRAGMA user_version=1;
    """
    public func saveMailboxes(_ boxes: [MailboxInfo]) throws {
        try db.transaction { try saveMailboxRows(boxes) }
    }
    func saveMailboxRows(_ boxes: [MailboxInfo]) throws {
            try db.run("UPDATE mailboxes SET present=0")
            for box in boxes {
                let data = String(decoding: try JSONEncoder().encode(box), as: UTF8.self)
                try db.run("INSERT INTO mailboxes(id,data,observed) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data,observed=excluded.observed,present=1", [.text(box.id), .text(data), .integer(Int64(box.count))])
            }
    }
    public func mailboxes() throws -> [MailboxInfo] {
        try db.run("SELECT data FROM mailboxes ORDER BY id").map { try JSONDecoder().decode(MailboxInfo.self, from: Data($0.text("data").utf8)) }
    }
    public func ingest(_ records: [MailMetadata], mailbox: MailboxInfo, generation: String, nextOffset: Int, checkpoint: ScanCheckpoint? = nil) throws {
        try db.transaction {
            for record in records { _ = try upsertMetadata(record, mailbox: mailbox, generation: generation, checkpoint: checkpoint) }
            try db.run("UPDATE mailboxes SET scan_offset=?,error=NULL WHERE id=?", [.integer(Int64(nextOffset)), .text(mailbox.id)])
            if let checkpoint {
                try saveCheckpoint(checkpoint)
                try recordMetadataProgress(mailbox.id, count: records.count)
            }
            try bump()
        }
    }
    @discardableResult
    func upsertMetadata(_ record: MailMetadata, mailbox: MailboxInfo, generation: String?, checkpoint: ScanCheckpoint? = nil) throws -> String {
        let locator = "\(mailbox.id):\(record.localID):\(record.rfcID):\(record.receivedAt)"
        if let checkpoint {
            try db.run("INSERT OR IGNORE INTO scan_observations(mailbox_id,generation,pass,locator) VALUES(?,?,?,?)", [.text(mailbox.id), .text(checkpoint.generation), .integer(Int64(checkpoint.pass)), .text(locator)])
        }
        try db.run("""
        INSERT INTO messages(id,locator,mailbox_id,local_id,rfc_id,subject,sender,sender_address,correspondents,sent,received,is_read,flagged,excluded,generation)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(locator) DO UPDATE SET subject=excluded.subject,sender=excluded.sender,sender_address=excluded.sender_address,is_read=excluded.is_read,flagged=excluded.flagged,generation=COALESCE(excluded.generation,messages.generation),misses=0,source_missing=0
        """, [.text(UUID().uuidString), .text(locator), .text(mailbox.id), .integer(record.localID), .text(record.rfcID), .text(record.subject), .text(record.sender), .text(Self.address(record.sender)), .text(record.sender), .real(record.sentAt), .real(record.receivedAt), .integer(record.isRead ? 1:0), .integer(record.isFlagged ? 1:0), .integer(mailbox.excludedByDefault ? 1:0), generation.map(SQLValue.text) ?? .null])
        let recipients = try record.recipientAddresses.map { String(decoding: try JSONEncoder().encode($0.map(Self.address)), as: UTF8.self) }
        let attachmentJSON = try record.attachmentMetadata.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        let names = record.attachmentMetadata?.map(\.name)
        let namesJSON = try names.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        try db.run("""
        UPDATE messages SET headers=COALESCE(?,headers),message_bytes=?,
          recipients=COALESCE(?,recipients),correspondents=?,attachment_metadata=?,
          attachment_inventory_state=?,attachments=COALESCE(?,attachments),
          attachment_names=COALESCE(?,attachment_names) WHERE locator=?
        """, [record.headers.map(SQLValue.text) ?? .null, record.messageBytes.map(SQLValue.integer) ?? .null,
               recipients.map(SQLValue.text) ?? .null,
               .text(([record.sender] + (record.recipientAddresses ?? [])).joined(separator: " ")),
               attachmentJSON.map(SQLValue.text) ?? .null,
               .text(record.attachmentMetadata == nil ? "unknown" : "known"),
               namesJSON.map(SQLValue.text) ?? .null, names.map { .text($0.joined(separator: " ")) } ?? .null, .text(locator)])
        guard let id = try db.run("SELECT id FROM messages WHERE locator=?", [.text(locator)]).first?.text("id") else {
            throw VorkursError.message("Metadata record could not be located after saving")
        }
        return id
    }
    public func markError(_ mailboxID: String, _ text: String) throws { try db.run("UPDATE mailboxes SET error=? WHERE id=?", [.text(text), .text(mailboxID)]) }
    public struct BodyJob: Sendable { public var id: String; public var mailbox: MailboxInfo; public var localID: Int64; public var rfcID: String; public var subject: String; public var sender: String }
    public func nextBodyJob() throws -> BodyJob? {
        guard let row = try db.run("SELECT m.id,m.local_id,m.rfc_id,m.subject,m.sender,b.data FROM messages m JOIN mailboxes b ON b.id=m.mailbox_id WHERE m.source_missing=0 AND m.body_state IN ('pending','emptyUnverified') AND m.retry_at<=? ORDER BY m.attempts,m.received DESC LIMIT 1", [.real(Date().timeIntervalSince1970)]).first else { return nil }
        return BodyJob(id: row.text("id"), mailbox: try JSONDecoder().decode(MailboxInfo.self, from: Data(row.text("data").utf8)), localID: Int64(row.number("local_id")), rfcID: row.text("rfc_id"), subject: row.text("subject"), sender: row.text("sender"))
    }
    public func saveBody(_ result: BodyResult, job: BodyJob, finishRound: Bool = false) throws {
        guard result.rfcID == job.rfcID, result.subject == job.subject, result.sender == job.sender else { throw VorkursError.message("Message identity changed; metadata reconciliation required") }
        let empty = result.body.text.isEmpty
        try db.transaction {
            let recipients = String(decoding: try JSONEncoder().encode(result.recipients.map(Self.address)), as: UTF8.self)
            let attachments = String(decoding: try JSONEncoder().encode(result.body.attachments), as: UTF8.self)
            try db.run("UPDATE messages SET body=?,body_state=?,correspondents=CASE WHEN headers IS NULL THEN ? ELSE correspondents END,recipients=CASE WHEN headers IS NULL THEN ? ELSE recipients END,attachment_names=CASE WHEN attachment_inventory_state='known' THEN attachment_names ELSE ? END,attachments=CASE WHEN attachment_inventory_state='known' THEN attachments ELSE ? END,attempts=attempts+1,retry_at=? WHERE id=?", [.text(result.body.text), .text(empty ? "emptyUnverified":"available"), .text(([job.sender] + result.recipients).joined(separator: " ")), .text(recipients), .text(result.body.attachments.joined(separator:" ")), .text(attachments), .real(empty ? Date().timeIntervalSince1970 + 86400 : 0), .text(job.id)])
            if finishRound { try finishRoundBody(job.id, error: empty ? "Message text is not downloaded or is empty" : nil) }
            if empty { try db.run("UPDATE messages SET body_state='unavailable' WHERE id=? AND attempts>=3", [.text(job.id)]) }
            try bump()
        }
    }
    public func failBody(_ id: String) throws {
        try db.transaction {
            try db.run("UPDATE messages SET attempts=attempts+1,retry_at=? + MIN(86400,60*(1 << MIN(attempts,10))),body_state=CASE WHEN attempts>=4 THEN 'unavailable' ELSE 'pending' END WHERE id=?", [.real(Date().timeIntervalSince1970), .text(id)])
            try bump()
        }
    }
    public func status() throws -> ArchiveStatus {
        let m = try db.run("SELECT count(*) AS total,sum(body_state='available') AS cached,sum(body_state IN ('pending','emptyUnverified')) AS pending,sum(body_state='unavailable') AS unavailable,sum(attachment_inventory_state='unknown') AS unknown_attachments FROM messages").first ?? [:]
        let b = try db.run("SELECT count(*) AS total,sum(CASE WHEN present=1 THEN observed ELSE 0 END) AS observed,sum(present=0) AS absent,min(scanned) AS scanned,sum(error IS NOT NULL) AS errors,sum(scanned IS NULL) AS unscanned FROM mailboxes").first ?? [:]
        return ArchiveStatus(messages: m.number("total"), cachedBodies: m.number("cached"), pendingBodies: m.number("pending"), unavailableBodies: m.number("unavailable"), mailboxes: b.number("total"), observedMemberships: b.number("observed"), lastReconciledAt: b.number("unscanned") == 0 && b.number("errors") == 0 && b.number("absent") == 0 && b.decimal("scanned") > 0 ? b.decimal("scanned") : nil, note: "Observed Mail data, not an atomic snapshot. \(b.number("errors")) mailbox errors; \(b.number("unscanned")) not yet reconciled; \(b.number("absent")) previously known mailboxes not currently observed. \(m.number("unknown_attachments")) records have unknown attachment information. Attachment files are not cached.")
    }
    public func rebuild() throws { try db.exec("INSERT INTO message_fts(message_fts) VALUES('rebuild'); INSERT INTO message_fts(message_fts,rank) VALUES('integrity-check',1);") }
    public func retryBodies() throws { try db.transaction { try db.run("UPDATE messages SET body_state='pending',attempts=0,retry_at=0 WHERE source_missing=0 AND body_state IN ('unavailable','emptyUnverified')"); try bump() } }
    func bump() throws { try db.run("UPDATE meta SET value=value+1 WHERE key='revision'") }
    static func address(_ input: String) -> String {
        if let begin = input.lastIndex(of: "<"), let end = input.lastIndex(of: ">"), begin < end { return String(input[input.index(after: begin)..<end]).lowercased() }
        return input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
