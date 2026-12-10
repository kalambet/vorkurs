import Foundation

public enum SyncPhase: String, Codable, Sendable { case metadata, content, complete }
public enum SyncRunState: String, Codable, Sendable {
    case paused, discovering, running, recovering, waiting, pausing
    public var isActive: Bool { self != .paused && self != .pausing }
}
public struct SyncProgress: Codable, Sendable {
    public var phase: SyncPhase
    public var metadataTotal: Int
    public var metadataCompleted: Int
    public var metadataDeferred: Int
    public var metadataMessages: Int
    public var bodiesTotal: Int
    public var bodiesCompleted: Int
    public var bodiesDeferred: Int
    public var completed: Int { phase == .metadata ? metadataCompleted : bodiesCompleted }
    public var total: Int { phase == .metadata ? metadataTotal : bodiesTotal }
    public var deferred: Int { metadataDeferred + bodiesDeferred }
}
struct RoundMailbox: Sendable { let mailbox: MailboxInfo; let bound: Int }

extension ArchiveStore {
    static let roundSchema = """
    ALTER TABLE messages ADD COLUMN headers TEXT;
    ALTER TABLE messages ADD COLUMN message_bytes INTEGER;
    ALTER TABLE messages ADD COLUMN attachment_metadata TEXT;
    ALTER TABLE messages ADD COLUMN attachment_inventory_state TEXT NOT NULL DEFAULT 'unknown';
    CREATE TABLE sync_round(singleton INTEGER PRIMARY KEY CHECK(singleton=1), phase TEXT NOT NULL, completed_at REAL);
    CREATE TABLE sync_mailboxes(mailbox_id TEXT PRIMARY KEY,data TEXT NOT NULL,bound INTEGER NOT NULL,state TEXT NOT NULL,records INTEGER NOT NULL DEFAULT 0,error TEXT);
    CREATE TABLE sync_bodies(message_id TEXT PRIMARY KEY,state TEXT NOT NULL,error TEXT);
    DELETE FROM scan_checkpoints;
    DELETE FROM scan_observations;
    UPDATE mailboxes SET scanned=NULL,scan_offset=1;
    PRAGMA user_version=3;
    """
    public func probeMailbox() throws -> MailboxInfo? {
        try db.run("SELECT data FROM mailboxes WHERE present=1 AND observed>0 ORDER BY observed,id LIMIT 1").first.map {
            try JSONDecoder().decode(MailboxInfo.self, from: Data($0.text("data").utf8))
        }
    }
    func roundPhase() throws -> SyncPhase? {
        try db.run("SELECT phase FROM sync_round WHERE singleton=1").first.flatMap { SyncPhase(rawValue: $0.text("phase")) }
    }
    func roundDue(interval: TimeInterval = 1800, now: Date = Date()) throws -> Bool {
        guard let phase = try roundPhase() else { return true }
        guard phase == .complete else { return false }
        let row = try db.run("SELECT last_attempt,next_due FROM sync_schedule WHERE singleton=1").first ?? [:]
        if interval == 0 { return true } // Deterministic fixtures; production uses persisted due time.
        guard case .real(let due) = row["next_due"] else { return true }
        return now.timeIntervalSince1970 >= due
    }
    func beginRound(_ boxes: [MailboxInfo], reconciliationInterval: TimeInterval, requiredPasses: Int = 1) throws {
        guard try roundPhase() == nil || roundPhase() == .complete else { return }
        try db.transaction {
            try saveMailboxRows(boxes)
            try db.exec("DELETE FROM sync_mailboxes; DELETE FROM sync_bodies; DELETE FROM sync_round; INSERT INTO sync_round(singleton,phase) VALUES(1,'metadata');")
            try db.run("UPDATE sync_round SET loss_generation=(SELECT loss_generation FROM sync_schedule),required_passes=?", [.integer(Int64(requiredPasses))])
            for box in boxes {
                let checkpoint = try checkpoint(for: box, reconciliationInterval: reconciliationInterval)
                let data = String(decoding: try JSONEncoder().encode(box), as: UTF8.self)
                try db.run("INSERT INTO sync_mailboxes(mailbox_id,data,bound,state) VALUES(?,?,?,?)",
                           [.text(box.id), .text(data), .integer(Int64(checkpoint?.observed ?? box.count)), .text(checkpoint == nil ? "done" : "pending")])
            }
        }
    }
    func recoverSyncClaims() throws {
        try db.exec("""
        UPDATE sync_mailboxes SET state='pending' WHERE state='active';
        UPDATE sync_bodies SET state='done' WHERE state IN ('pending','active') AND message_id IN (SELECT id FROM messages WHERE body_state='available');
        UPDATE sync_bodies SET state='deferred' WHERE state='active' AND message_id IN (SELECT id FROM messages WHERE body_state='emptyUnverified' AND retry_at>strftime('%s','now'));
        UPDATE sync_bodies SET state='pending' WHERE state='active';
        UPDATE arrival_bodies SET state='done' WHERE state IN ('pending','active') AND message_id IN (SELECT id FROM messages WHERE body_state='available');
        UPDATE arrival_bodies SET state='deferred' WHERE state='active' AND message_id IN (SELECT id FROM messages WHERE retry_at>strftime('%s','now') OR body_state='unavailable');
        UPDATE arrival_bodies SET state='pending' WHERE state='active';
        DELETE FROM body_claims;
        """)
        try recoverArrivalClaims()
    }
    func completedRoundMailboxes() throws -> [MailboxInfo] {
        try db.run("SELECT data FROM sync_mailboxes WHERE state='done'").map {
            try JSONDecoder().decode(MailboxInfo.self, from: Data($0.text("data").utf8))
        }
    }
    func claimMailbox() throws -> RoundMailbox? {
        guard try roundPhase() == .metadata,
              let row = try db.run("SELECT * FROM sync_mailboxes WHERE state='pending' ORDER BY turn,bound,mailbox_id LIMIT 1").first else { return nil }
        try db.run("UPDATE sync_mailboxes SET state='active' WHERE mailbox_id=?", [.text(row.text("mailbox_id"))])
        return RoundMailbox(mailbox: try JSONDecoder().decode(MailboxInfo.self, from: Data(row.text("data").utf8)), bound: row.number("bound"))
    }
    func roundRequiredPasses() throws -> Int {
        try db.run("SELECT required_passes FROM sync_round").first?.number("required_passes") ?? 1
    }
    func hasPendingMetadata() throws -> Bool {
        try db.run("SELECT 1 FROM sync_mailboxes WHERE state='pending' LIMIT 1").first != nil
    }
    func yieldMailbox(_ id: String) throws {
        try db.run("UPDATE sync_mailboxes SET state='pending',turn=(SELECT COALESCE(max(turn),0)+1 FROM sync_mailboxes) WHERE mailbox_id=?", [.text(id)])
    }
    func recordMetadataProgress(_ mailboxID: String, count: Int) throws {
        try db.run("UPDATE sync_mailboxes SET records=records+? WHERE mailbox_id=?", [.integer(Int64(count)), .text(mailboxID)])
    }
    func finishMailbox(_ id: String, error: String? = nil) throws {
        try db.run("UPDATE sync_mailboxes SET state=?,error=? WHERE mailbox_id=?", [.text(error == nil ? "done" : "deferred"), error.map(SQLValue.text) ?? .null, .text(id)])
        if let error { try markError(id, error) }
    }
    func enterContentPhase() throws {
        guard try roundPhase() == .metadata else { return }
        guard try db.run("SELECT count(*) AS n FROM sync_mailboxes WHERE state IN ('pending','active')").first?.number("n") == 0 else {
            throw VorkursError.message("Metadata work is still outstanding")
        }
        try db.transaction {
            try db.run("""
            INSERT OR IGNORE INTO sync_bodies(message_id,state)
            SELECT m.id,'pending' FROM messages m JOIN mailboxes b ON b.id=m.mailbox_id
            JOIN sync_mailboxes r ON r.mailbox_id=m.mailbox_id
            WHERE m.source_missing=0 AND m.misses=0 AND b.present=1 AND r.state='done'
              AND m.body_state IN ('pending','emptyUnverified') AND m.retry_at<=?
            """, [.real(Date().timeIntervalSince1970)])
            try db.exec("UPDATE sync_round SET phase='content' WHERE singleton=1")
        }
    }
    /// One owner across arrival and reconciliation references. Actor isolation and
    /// the transaction make selection, claim, and both reference updates indivisible.
    func claimRoundBody() throws -> BodyJob? {
        guard try roundPhase() != .metadata,
              try db.run("SELECT 1 FROM arrival_batches WHERE phase='metadata' LIMIT 1").first == nil else { return nil }
        return try db.transaction {
            for table in ["sync_bodies", "arrival_bodies"] {
                try db.run("UPDATE \(table) SET state='done' WHERE state='pending' AND message_id IN (SELECT id FROM messages WHERE body_state='available')")
                try db.run("""
                UPDATE \(table) SET state='deferred' WHERE state='pending' AND message_id IN (
                  SELECT m.id FROM messages m JOIN mailboxes b ON b.id=m.mailbox_id
                  WHERE m.source_missing<>0 OR m.misses<>0 OR b.present=0 OR m.body_state NOT IN ('pending','emptyUnverified','available') OR m.retry_at>?)
                """, [.real(Date().timeIntervalSince1970)])
            }
            guard let row = try db.run("""
            SELECT m.id,m.local_id,m.rfc_id,m.subject,m.sender,b.data FROM messages m JOIN mailboxes b ON b.id=m.mailbox_id
            WHERE m.id IN (SELECT message_id FROM sync_bodies WHERE state='pending' UNION SELECT message_id FROM arrival_bodies WHERE state='pending')
              AND NOT EXISTS (SELECT 1 FROM body_claims c WHERE c.message_id=m.id)
              AND m.source_missing=0 AND m.misses=0 AND b.present=1
              AND m.body_state IN ('pending','emptyUnverified') AND m.retry_at<=?
            ORDER BY m.attempts,m.received DESC,m.rowid LIMIT 1
            """, [.real(Date().timeIntervalSince1970)]).first else { return nil }
            let id = row.text("id")
            try db.run("INSERT INTO body_claims(message_id) VALUES(?)", [.text(id)])
            for table in ["sync_bodies", "arrival_bodies"] {
                try db.run("UPDATE \(table) SET state='active' WHERE message_id=? AND state='pending'", [.text(id)])
            }
            return BodyJob(id: id, mailbox: try JSONDecoder().decode(MailboxInfo.self, from: Data(row.text("data").utf8)), localID: Int64(row.number("local_id")), rfcID: row.text("rfc_id"), subject: row.text("subject"), sender: row.text("sender"))
        }
    }
    func finishRoundBody(_ id: String, error: String? = nil) throws {
        // Called inside saveBody's transaction, or inside deferBody's transaction.
        for table in ["sync_bodies", "arrival_bodies"] {
            try db.run("UPDATE \(table) SET state=?,error=? WHERE message_id=?", [.text(error == nil ? "done" : "deferred"), error.map(SQLValue.text) ?? .null, .text(id)])
        }
        try db.run("DELETE FROM body_claims WHERE message_id=?", [.text(id)])
    }
    func deferBody(_ id: String, error: String, countAttempt: Bool) throws {
        try db.transaction {
            try finishRoundBody(id, error: error)
            if countAttempt {
                try db.run("UPDATE messages SET attempts=attempts+1,retry_at=? + MIN(86400,60*(1 << MIN(attempts,10))),body_state=CASE WHEN attempts>=4 THEN 'unavailable' ELSE 'pending' END WHERE id=?", [.real(Date().timeIntervalSince1970), .text(id)])
                try bump()
            }
        }
    }
    func hasPendingRoundBodies() throws -> Bool {
        try db.run("SELECT 1 FROM sync_bodies WHERE state IN ('pending','active') LIMIT 1").first != nil
    }
    func hasReadyBodies() throws -> Bool {
        try db.run("SELECT 1 FROM sync_bodies WHERE state='pending' UNION SELECT 1 FROM arrival_bodies WHERE state='pending' LIMIT 1").first != nil
    }
    func completeRound(now: Date = Date(), interval: TimeInterval = 1800) throws {
        guard try roundPhase() == .content else { return }
        guard try db.run("SELECT count(*) AS n FROM sync_bodies WHERE state IN ('pending','active')").first?.number("n") == 0 else {
            throw VorkursError.message("Content work is still outstanding")
        }
        try db.transaction {
            try db.run("UPDATE sync_round SET phase='complete',completed_at=? WHERE singleton=1", [.real(now.timeIntervalSince1970)])
            let incomplete = try db.run("SELECT 1 FROM mailboxes WHERE present=0 OR scanned IS NULL OR error IS NOT NULL LIMIT 1").first != nil
            try db.run("UPDATE sync_schedule SET last_attempt=?,next_due=?,last_success=CASE WHEN ?=0 THEN ? ELSE last_success END,reconciliation_required=CASE WHEN ?=0 AND loss_generation=(SELECT loss_generation FROM sync_round) THEN 0 ELSE reconciliation_required END WHERE singleton=1", [.real(now.timeIntervalSince1970), .real(now.timeIntervalSince1970 + interval), .integer(incomplete ? 1 : 0), .real(now.timeIntervalSince1970), .integer(incomplete ? 1 : 0)])
        }
    }
    public func syncProgress() throws -> SyncProgress? {
        guard let phase = try roundPhase() else { return nil }
        let m = try db.run("SELECT count(*) AS total,sum(state='done') AS done,sum(state='deferred') AS deferred,sum(records) AS records FROM sync_mailboxes").first ?? [:]
        let b = try db.run("SELECT count(*) AS total,sum(state='done') AS done,sum(state='deferred') AS deferred FROM sync_bodies").first ?? [:]
        return SyncProgress(phase: phase, metadataTotal: m.number("total"), metadataCompleted: m.number("done"), metadataDeferred: m.number("deferred"), metadataMessages: m.number("records"), bodiesTotal: b.number("total"), bodiesCompleted: b.number("done"), bodiesDeferred: b.number("deferred"))
    }
}
