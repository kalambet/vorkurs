import Foundation

public struct ScanCheckpoint: Codable, Sendable {
    var mailboxID: String
    var generation: String
    var pass: Int
    var nextOffset: Int
    var observed: Int
    var unstable: Bool
    var batchSize: Int
    var lastObservedCount: Int? = nil
}
extension ArchiveStore {
    static let checkpointSchema = """
    ALTER TABLE mailboxes ADD COLUMN present INTEGER NOT NULL DEFAULT 1;
    CREATE TABLE scan_checkpoints(mailbox_id TEXT PRIMARY KEY, data TEXT NOT NULL);
    CREATE TABLE scan_observations(mailbox_id TEXT NOT NULL,generation TEXT NOT NULL,pass INTEGER NOT NULL,locator TEXT NOT NULL,PRIMARY KEY(mailbox_id,generation,pass,locator));
    CREATE TABLE source_checks(id TEXT PRIMARY KEY,checked REAL NOT NULL);
    CREATE INDEX IF NOT EXISTS body_priority ON messages(attempts,received DESC) WHERE body_state IN ('pending','emptyUnverified');
    UPDATE mailboxes SET scanned=NULL,scan_offset=1;
    UPDATE messages SET misses=0;
    PRAGMA user_version=2;
    """
    func checkpoint(for mailbox: MailboxInfo, now: Date = Date(), reconciliationInterval: TimeInterval = 1_800) throws -> ScanCheckpoint? {
        if let row = try db.run("SELECT data FROM scan_checkpoints WHERE mailbox_id=?", [.text(mailbox.id)]).first {
            var checkpoint = try JSONDecoder().decode(ScanCheckpoint.self, from: Data(row.text("data").utf8))
            if checkpoint.observed != mailbox.count { checkpoint.unstable = true; checkpoint.observed = mailbox.count }
            return checkpoint
        }
        let last = try db.run("SELECT scanned FROM mailboxes WHERE id=?", [.text(mailbox.id)]).first?.decimal("scanned") ?? 0
        guard now.timeIntervalSince1970 - last >= reconciliationInterval else { return nil }
        let checkpoint = ScanCheckpoint(mailboxID: mailbox.id, generation: UUID().uuidString, pass: 0, nextOffset: 1, observed: mailbox.count, unstable: false, batchSize: 5)
        try saveCheckpoint(checkpoint)
        return checkpoint
    }
    func saveCheckpoint(_ checkpoint: ScanCheckpoint) throws {
        let data = String(decoding: try JSONEncoder().encode(checkpoint), as: UTF8.self)
        try db.run("INSERT INTO scan_checkpoints(mailbox_id,data) VALUES(?,?) ON CONFLICT(mailbox_id) DO UPDATE SET data=excluded.data", [.text(checkpoint.mailboxID), .text(data)])
    }
    /// Both complete passes must observe exactly the same identity set. Equal
    /// counts alone cannot establish stable coverage when mail arrives or moves.
    func completePass(_ checkpoint: ScanCheckpoint, mailbox: MailboxInfo, finishRoundMailbox: Bool = false) throws {
        guard checkpoint.nextOffset > checkpoint.observed else { throw VorkursError.message("Cannot finish an incomplete mailbox scan") }
        var diagnosticIssue: String?
        try db.transaction {
            var issue: String? = checkpoint.unstable ? "Source changed during scan; reconciliation pending" : nil
            if checkpoint.pass == 0 {
                var next = checkpoint; next.pass = 1; next.nextOffset = 1
                try saveCheckpoint(next)
            } else {
                let args: [SQLValue] = [.text(mailbox.id), .text(checkpoint.generation)]
                let difference = try db.run("""
                SELECT count(*) AS n FROM (
                  SELECT locator FROM scan_observations WHERE mailbox_id=?1 AND generation=?2 GROUP BY locator HAVING count(DISTINCT pass)<>2
                )
                """, args).first?.number("n") ?? 1
                let observedRows = try db.run("SELECT count(*) AS n FROM scan_observations WHERE mailbox_id=? AND generation=?", args).first?.number("n") ?? 0
                let stable = !checkpoint.unstable && difference == 0 && observedRows == checkpoint.observed * 2
                if stable {
                    try db.run("UPDATE messages SET misses=misses+1 WHERE mailbox_id=? AND COALESCE(generation,'')<>?", [.text(mailbox.id), .text(checkpoint.generation)])
                    try db.run("UPDATE mailboxes SET scanned=?,scan_offset=1,error=NULL WHERE id=?", [.real(Date().timeIntervalSince1970), .text(mailbox.id)])
                } else {
                    issue = "Source changed during scan; reconciliation pending"
                    try db.run("UPDATE mailboxes SET error='Source changed during scan; reconciliation pending',scanned=NULL WHERE id=?", [.text(mailbox.id)])
                }
                try db.run("DELETE FROM scan_checkpoints WHERE mailbox_id=?", [.text(mailbox.id)])
                try db.run("DELETE FROM scan_observations WHERE mailbox_id=?", [.text(mailbox.id)])
                try bump()
            }
            if finishRoundMailbox { try finishMailbox(mailbox.id, error: issue) }
            diagnosticIssue = issue
        }
        if let diagnosticIssue {
            var event = IndexingDiagnostic(operation: "reconciliation", error: VorkursError.message(diagnosticIssue), mailbox: mailbox, outcome: "reconciliationPending")
            event.category = "sourceChanged"; event.pass = checkpoint.pass
            event.expectedCount = checkpoint.observed; event.observedCount = checkpoint.lastObservedCount
            recordDiagnostic(event)
        }
    }
}
