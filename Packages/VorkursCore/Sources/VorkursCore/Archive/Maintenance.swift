import Foundation

public struct PurgePreview: Sendable { public let count: Int; public let revision: Int }
extension ArchiveStore {
    public func backup() throws -> URL {
        let folder = directory.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = folder.appendingPathComponent("Vorkurs-\(UUID().uuidString).sqlite")
        try db.backup(to: url)
        return url
    }
    public func previewPurge() throws -> PurgePreview {
        PurgePreview(count: try db.run("SELECT count(*) AS n FROM messages WHERE source_missing=1").first?.number("n") ?? 0,
                     revision: try db.run("SELECT value FROM meta WHERE key='revision'").first?.number("value") ?? 0)
    }
    public func purge(_ preview: PurgePreview) throws {
        try db.transaction {
            let current = try previewPurge()
            guard current.revision == preview.revision, current.count == preview.count else { throw VorkursError.message("Archive changed; review a fresh purge preview") }
            try db.run("DELETE FROM source_checks WHERE id IN (SELECT id FROM messages WHERE source_missing=1)")
            try db.run("DELETE FROM messages WHERE source_missing=1")
            try bump()
        }
    }
    func missingCandidate(in boxes: [MailboxInfo]) throws -> BodyJob? {
        guard !boxes.isEmpty else { return nil }
        let placeholders = Array(repeating: "?", count: boxes.count).joined(separator: ",")
        let parameters: [SQLValue] = [.real(Date().timeIntervalSince1970 - 300)] + boxes.map { .text($0.id) }
        guard let row = try db.run("SELECT m.id,m.local_id,m.rfc_id,m.subject,m.sender,b.data FROM messages m JOIN mailboxes b ON b.id=m.mailbox_id LEFT JOIN source_checks c ON c.id=m.id WHERE m.misses>=2 AND m.source_missing=0 AND COALESCE(c.checked,0)<? AND m.mailbox_id IN (\(placeholders)) ORDER BY COALESCE(c.checked,0),m.rowid LIMIT 1", parameters).first else { return nil }
        let mailbox = try JSONDecoder().decode(MailboxInfo.self, from: Data(row.text("data").utf8))
        try db.run("INSERT INTO source_checks(id,checked) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET checked=excluded.checked", [.text(row.text("id")), .real(Date().timeIntervalSince1970)])
        return BodyJob(id: row.text("id"), mailbox: mailbox, localID: Int64(row.number("local_id")), rfcID: row.text("rfc_id"), subject: row.text("subject"), sender: row.text("sender"))
    }
    func recordPresence(_ presence: MailPresence, job: BodyJob) throws {
        guard presence != .unknown else { return }
        try db.transaction {
            switch presence {
            case .absent:
                try db.run("UPDATE messages SET source_missing=1,body_state=CASE WHEN body_state='available' THEN body_state ELSE 'unavailable' END WHERE id=? AND misses>=2", [.text(job.id)])
            case .present: try db.run("UPDATE messages SET misses=0,source_missing=0 WHERE id=?", [.text(job.id)])
            case .unknown: break
            }
            try bump()
        }
    }
}
