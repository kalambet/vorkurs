import Foundation
import CryptoKit
import VorkursArrivalInbox

public struct ArrivalSyncStatus: Codable, Sendable {
    public var pending: Int
    public var unresolved: Int
    public var resolved: Int
    public var lastCallback: Double?
    public var reconciliationRequired: Bool
    public var lastAttemptCompleted: Double?
    public var lastSuccessfulReconciliation: Double?
    public var nextReconciliationDue: Double?
}
struct ArrivalJob: Sendable { let id: Int64; let hint: ArrivalEnvelope; let attempts: Int }

extension ArchiveStore {
    static let arrivalSchema = """
    CREATE TABLE arrival_hints(id INTEGER PRIMARY KEY AUTOINCREMENT,receipt TEXT UNIQUE NOT NULL,envelope TEXT NOT NULL,observed REAL NOT NULL,state TEXT NOT NULL DEFAULT 'pending',attempts INTEGER NOT NULL DEFAULT 0,retry_at REAL NOT NULL DEFAULT 0,acked INTEGER NOT NULL DEFAULT 0,error TEXT,fingerprint TEXT NOT NULL,last_turn INTEGER NOT NULL DEFAULT 0);
    CREATE INDEX arrival_due ON arrival_hints(state,retry_at,id);
    CREATE INDEX IF NOT EXISTS messages_rfc_lookup ON messages(rfc_id);
    CREATE TABLE arrival_sources(mailbox_id TEXT PRIMARY KEY,data TEXT NOT NULL,addresses TEXT NOT NULL);
    CREATE TABLE arrival_batches(id INTEGER PRIMARY KEY AUTOINCREMENT,phase TEXT NOT NULL,created REAL NOT NULL,dispatched INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE arrival_batch_hints(batch_id INTEGER NOT NULL,hint_id INTEGER NOT NULL,state TEXT NOT NULL,PRIMARY KEY(batch_id,hint_id));
    CREATE TABLE arrival_bodies(message_id TEXT PRIMARY KEY,state TEXT NOT NULL,error TEXT);
    CREATE TABLE body_claims(message_id TEXT PRIMARY KEY);
    CREATE TABLE sync_schedule(singleton INTEGER PRIMARY KEY CHECK(singleton=1),last_attempt REAL,last_success REAL,next_due REAL,reconciliation_required INTEGER NOT NULL DEFAULT 0,imported_losses INTEGER NOT NULL DEFAULT 0,imported_instance TEXT,loss_generation INTEGER NOT NULL DEFAULT 0);
    INSERT INTO sync_schedule(singleton,last_attempt,next_due) SELECT 1,completed_at,completed_at+1800 FROM sync_round WHERE phase='complete';
    INSERT OR IGNORE INTO sync_schedule(singleton) VALUES(1);
    ALTER TABLE sync_round ADD COLUMN loss_generation INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE sync_round ADD COLUMN required_passes INTEGER NOT NULL DEFAULT 1;
    ALTER TABLE sync_mailboxes ADD COLUMN turn INTEGER NOT NULL DEFAULT 0;
    PRAGMA user_version=4;
    """
    /// Archive commit precedes transport acknowledgement; a replay is harmless.
    public func stagedArrivalForProbe() throws -> ArrivalEnvelope? {
        try db.run("SELECT envelope FROM arrival_hints ORDER BY id DESC LIMIT 1").first.map {
            try JSONDecoder().decode(ArrivalEnvelope.self, from: Data($0.text("envelope").utf8))
        }
    }
    public func stageArrival(_ receipt: ArrivalReceipt) throws {
        let hint = receipt.envelope
        let data = try hint.encoded()
        let fingerprint = SHA256.hash(data: Data([hint.messageID ?? "", hint.sender, hint.subject,
            hint.sentAt.map { String($0.timeIntervalSince1970) } ?? "",
            hint.receivedAt.map { String($0.timeIntervalSince1970) } ?? "", hint.recipients.sorted().joined(separator: "\u{1}")].joined(separator: "\u{0}").utf8)).map { String(format: "%02x", $0) }.joined()
        try db.transaction {
            if try db.run("SELECT 1 FROM arrival_hints WHERE receipt=?", [.text(hint.receiptID.uuidString)]).first != nil { return }
            let count = try db.run("SELECT count(*) AS n FROM arrival_hints WHERE state IN ('pending','active','deferred')").first?.number("n") ?? 0
            guard count < 4096 else { throw VorkursError.message("Arrival staging is full; reconciliation is required") }
            try db.run("INSERT INTO arrival_hints(receipt,envelope,observed,fingerprint) VALUES(?,?,?,?)",
                       [.text(hint.receiptID.uuidString), .text(String(decoding: data, as: UTF8.self)), .real(hint.observedAt.timeIntervalSince1970), .text(fingerprint)])
        }
    }
    public func acknowledgeArrival(_ id: UUID) throws {
        try db.run("UPDATE arrival_hints SET acked=1 WHERE receipt=?", [.text(id.uuidString)])
    }
    public func unacknowledgedArrivals() throws -> [UUID] {
        try db.run("SELECT receipt FROM arrival_hints WHERE acked=0 ORDER BY id LIMIT 64").compactMap { UUID(uuidString: $0.text("receipt")) }
    }
    public func requireArrivalReconciliation() throws {
        try db.exec("UPDATE sync_schedule SET reconciliation_required=1,loss_generation=loss_generation+1 WHERE singleton=1")
    }
    func importArrivalLosses(from inbox: ArrivalInbox) throws {
        let status = try inbox.status()
        let previous = try db.run("SELECT imported_losses,imported_instance FROM sync_schedule").first ?? [:]
        let changedInstance = previous.text("imported_instance") != status.instanceID
        guard changedInstance || status.rejected > previous.number("imported_losses") else { return }
        let newLoss = status.rejected > 0
        try db.transaction {
            // Clear transport accounting before advancing the archive generation, within
            // this actor's transaction. No reconciliation can start between these steps.
            // A crash rolls back imported_losses; the cumulative inbox count replays it.
            try inbox.acknowledgeLosses(through: status.rejected)
            try db.run("UPDATE sync_schedule SET imported_losses=?,imported_instance=?,reconciliation_required=MAX(reconciliation_required,?),loss_generation=loss_generation+? WHERE singleton=1", [.integer(Int64(status.rejected)), .text(status.instanceID), .integer(newLoss ? 1 : 0), .integer(newLoss ? 1 : 0)])
        }
    }
    public func pruneArrivalReceipts(now: Date = Date()) throws {
        try db.transaction {
            let old = try db.run("SELECT count(*) AS n FROM arrival_hints WHERE acked=1 AND observed<? AND state<>'resolved'", [.real(now.timeIntervalSince1970 - 7 * 86400)]).first?.number("n") ?? 0
            if old > 0 { try requireArrivalReconciliation() }
            try db.run("DELETE FROM arrival_hints WHERE acked=1 AND observed<? AND state<>'active'", [.real(now.timeIntervalSince1970 - 7 * 86400)])
            try db.exec("DELETE FROM arrival_batch_hints WHERE hint_id NOT IN (SELECT id FROM arrival_hints); DELETE FROM arrival_batches WHERE phase='complete' AND id NOT IN (SELECT batch_id FROM arrival_batch_hints);")
        }
    }
    public func arrivalSyncStatus() throws -> ArrivalSyncStatus {
        let row = try db.run("SELECT sum(state IN ('pending','active')) AS pending,sum(state='deferred') AS unresolved,sum(state='resolved') AS resolved,max(observed) AS callback FROM arrival_hints").first ?? [:]
        let schedule = try db.run("SELECT * FROM sync_schedule WHERE singleton=1").first ?? [:]
        func date(_ key: String, _ record: [String: SQLValue]) -> Double? {
            if case .null = record[key] { return nil }; return record[key]?.double
        }
        return ArrivalSyncStatus(pending: row.number("pending"), unresolved: row.number("unresolved"), resolved: row.number("resolved"), lastCallback: date("callback",row), reconciliationRequired: schedule.number("reconciliation_required") != 0, lastAttemptCompleted: date("last_attempt",schedule), lastSuccessfulReconciliation: date("last_success",schedule), nextReconciliationDue: date("next_due",schedule))
    }
}

/// One importer per host; no Mail requests and no dependency on the service being unpaused.
public actor ArrivalImporter {
    private let inbox: ArrivalInbox
    private let store: ArchiveStore
    private var draining = false
    private var lastMaintenance: TimeInterval = 0
    public init(inbox: ArrivalInbox, store: ArchiveStore) { self.inbox = inbox; self.store = store }
    public func drain(now: Date = Date()) async throws {
        guard !draining else { return }
        draining = true; defer { draining = false }
        if now.timeIntervalSince1970 - lastMaintenance >= 60 {
            try inbox.maintain(now: now)
            try await store.pruneArrivalReceipts(now: now)
            lastMaintenance = now.timeIntervalSince1970
        }
        try await store.importArrivalLosses(from: inbox)
        for receipt in try inbox.pending(limit: 64) {
            do { try await store.stageArrival(receipt) }
            catch { try? await store.requireArrivalReconciliation(); throw error }
            try inbox.acknowledge(receipt)
            try await store.acknowledgeArrival(receipt.envelope.receiptID)
        }
        // Recover a crash after inbox deletion but before the archive acknowledgment.
        for id in try await store.unacknowledgedArrivals() {
            if try !inbox.contains(receiptID: id) { try await store.acknowledgeArrival(id) }
        }
        try await store.importArrivalLosses(from: inbox)

    }
}

extension ArchiveStore {
    func saveArrivalSources(_ boxes: [MailboxInfo], accounts: [MailAccountInfo]) throws {
        try db.transaction {
            try db.exec("DELETE FROM arrival_sources")
            for box in boxes {
                guard try db.run("SELECT 1 FROM mailboxes WHERE id=? AND present=1", [.text(box.id)]).first != nil else { continue }
                let addresses = accounts.first { $0.id == box.accountID }?.addresses ?? []
                try db.run("INSERT INTO arrival_sources(mailbox_id,data,addresses) VALUES(?,?,?)", [.text(box.id), .text(String(decoding: try JSONEncoder().encode(box), as: UTF8.self)), .text(String(decoding: try JSONEncoder().encode(addresses), as: UTF8.self))])
            }
        }
    }
    func hasArrivalSources() throws -> Bool { try db.run("SELECT 1 FROM arrival_sources LIMIT 1").first != nil }
    func hasPendingArrivals(now: Date = Date()) throws -> Bool {
        try db.run("SELECT 1 FROM arrival_hints WHERE state='pending' AND acked=1 AND retry_at<=? UNION SELECT 1 FROM arrival_batches WHERE phase='metadata' LIMIT 1", [.real(now.timeIntervalSince1970)]).first != nil
    }
    func arrivalCandidate(_ job: ArrivalJob) throws -> MailboxInfo? {
        let recipients = Set(job.hint.recipients.map(Self.address))
        let rows = try db.run("SELECT s.data,s.addresses FROM arrival_sources s JOIN mailboxes b ON b.id=s.mailbox_id WHERE b.present=1")
        let candidates = try rows.map { row -> (MailboxInfo, Bool) in
            let box = try JSONDecoder().decode(MailboxInfo.self, from: Data(row.text("data").utf8))
            let addresses = try JSONDecoder().decode([String].self, from: Data(row.text("addresses").utf8))
            return (box, !Set(addresses.map(Self.address)).isDisjoint(with: recipients))
        }.sorted { $0.1 != $1.1 ? $0.1 : $0.0.id < $1.0.id }
        guard !candidates.isEmpty else { return nil }
        // First retry allows Mail's delivery/rules to finish in the preferred inbox.
        let position = job.attempts <= 2 ? 0 : min(1, candidates.count - 1)
        return candidates[position].0
    }
    func beginArrivalBatch(now: Date = Date()) throws -> Int64? {
        if let row = try db.run("SELECT id FROM arrival_batches WHERE phase='metadata' ORDER BY id LIMIT 1").first { return Int64(row.number("id")) }
        let hints = try db.run("SELECT id FROM arrival_hints WHERE state='pending' AND acked=1 AND retry_at<=? ORDER BY last_turn,id LIMIT 16", [.real(now.timeIntervalSince1970)])
        guard !hints.isEmpty else { return nil }
        return try db.transaction {
            try db.run("INSERT INTO arrival_batches(phase,created) VALUES('metadata',?)", [.real(now.timeIntervalSince1970)])
            let id = Int64(try db.run("SELECT last_insert_rowid() AS id").first?.number("id") ?? 0)
            for hint in hints { try db.run("INSERT INTO arrival_batch_hints(batch_id,hint_id,state) VALUES(?,?,'pending')", [.integer(id), .integer(Int64(hint.number("id")))]) }
            return id
        }
    }
    func remainingArrivalOperations(in batch: Int64) throws -> Int {
        max(0, 2 - (try db.run("SELECT dispatched FROM arrival_batches WHERE id=?", [.integer(batch)]).first?.number("dispatched") ?? 2))
    }
    func recordArrivalOperation(in batch: Int64) throws {
        guard try remainingArrivalOperations(in: batch) > 0 else { throw VorkursError.message("Arrival slice lookup budget exhausted") }
        try db.run("UPDATE arrival_batches SET dispatched=dispatched+1 WHERE id=?", [.integer(batch)])
    }
    func claimArrival(in batch: Int64) throws -> ArrivalJob? {
        guard let row = try db.run("SELECT h.* FROM arrival_hints h JOIN arrival_batch_hints j ON j.hint_id=h.id WHERE j.batch_id=? AND j.state='pending' AND h.state='pending' ORDER BY h.last_turn,h.id LIMIT 1", [.integer(batch)]).first else { return nil }
        let hint = try JSONDecoder().decode(ArrivalEnvelope.self, from: Data(row.text("envelope").utf8))
        let id = Int64(row.number("id"))
        try db.transaction {
            try db.run("UPDATE arrival_hints SET state='active',attempts=attempts+1,last_turn=(SELECT COALESCE(max(last_turn),0)+1 FROM arrival_hints) WHERE id=?", [.integer(id)])
            try db.run("UPDATE arrival_batch_hints SET state='active' WHERE batch_id=? AND hint_id=?", [.integer(batch), .integer(id)])
        }
        return ArrivalJob(id: id, hint: hint, attempts: row.number("attempts") + 1)
    }
    func deferArrival(_ job: ArrivalJob, reason: String, retry: Bool, now: Date = Date()) throws {
        try db.transaction {
            try db.run("UPDATE arrival_hints SET state=?,retry_at=?,error=? WHERE id=?", [.text(retry && job.attempts < 3 ? "pending" : "deferred"), .real(now.timeIntervalSince1970 + (job.attempts == 1 ? 10 : 60)), .text(reason), .integer(job.id)])
            try db.run("UPDATE arrival_batch_hints SET state='deferred' WHERE hint_id=? AND state='active'", [.integer(job.id)])
        }
    }
    func saveArrival(_ job: ArrivalJob, mailbox: MailboxInfo, metadata: MailMetadata) throws {
        guard metadata.localID > 0, ArrivalIdentity.matches(job.hint, metadata),
              try db.run("SELECT 1 FROM mailboxes WHERE id=? AND present=1", [.text(mailbox.id)]).first != nil else {
            throw VorkursError.message("Arrival source identity is not confirmed")
        }
        try db.transaction {
            let id = try upsertMetadata(metadata, mailbox: mailbox, generation: nil)
            try db.run("UPDATE arrival_hints SET state='resolved',error=NULL WHERE id=?", [.integer(job.id)])
            try db.run("UPDATE arrival_batch_hints SET state='done' WHERE hint_id IN (SELECT id FROM arrival_hints WHERE state='resolved') AND state IN ('pending','active')")
            try db.run("INSERT OR IGNORE INTO arrival_bodies(message_id,state) SELECT id,CASE WHEN body_state='available' THEN 'done' WHEN body_state IN ('pending','emptyUnverified') AND retry_at<=? THEN 'pending' ELSE 'deferred' END FROM messages WHERE id=? ON CONFLICT(message_id) DO UPDATE SET state=CASE WHEN arrival_bodies.state='active' THEN 'active' ELSE excluded.state END", [.real(Date().timeIntervalSince1970), .text(id)])
            try bump()
        }
    }
    func finishArrivalBatch(_ id: Int64) throws {
        guard try db.run("SELECT 1 FROM arrival_batch_hints WHERE batch_id=? AND state='active' LIMIT 1", [.integer(id)]).first == nil else {
            throw VorkursError.message("Arrival metadata is still active")
        }
        // Unattempted snapshot members remain pending for the next finite slice.
        try db.run("UPDATE arrival_batches SET phase='complete' WHERE id=?", [.integer(id)])
    }
    func recoverArrivalClaims() throws {
        try db.exec("UPDATE arrival_hints SET state='pending',attempts=MAX(0,attempts-1) WHERE state='active'; UPDATE arrival_batch_hints SET state='pending' WHERE state='active';")
    }
    func reconcileArrivalHints() throws {
        guard try db.run("SELECT 1 FROM sync_mailboxes WHERE state<>'done' LIMIT 1").first == nil,
              try db.run("SELECT 1 FROM mailboxes WHERE present=0 OR scanned IS NULL OR error IS NOT NULL LIMIT 1").first == nil else { return }
        let hints = try db.run("SELECT id,envelope FROM arrival_hints WHERE state IN ('pending','deferred') ORDER BY id LIMIT 4096")
        for row in hints {
            let hint = try JSONDecoder().decode(ArrivalEnvelope.self, from: Data(row.text("envelope").utf8))
            guard let rfc = ArrivalIdentity.messageID(hint.messageID) else { continue }
            let candidates = try db.run("SELECT id,subject,sender,sent,received FROM messages WHERE (rfc_id=? OR rfc_id=?) AND source_missing=0 AND misses=0", [.text(rfc), .text("<\(rfc)>")]).filter {
                $0.text("subject") == hint.subject && Self.address($0.text("sender")) == Self.address(hint.sender)

            }
            // Compare optional timestamps separately; all current memberships participate.
            let matches = candidates.filter { candidate in
                (hint.sentAt.map { abs($0.timeIntervalSince1970 - candidate.decimal("sent")) <= 1 } ?? true)
                && (hint.receivedAt.map { abs($0.timeIntervalSince1970 - candidate.decimal("received")) <= 1 } ?? true)
            }
            if matches.count == 1 { try db.run("UPDATE arrival_hints SET state='resolved',error=NULL WHERE id=?", [.integer(Int64(row.number("id")))]) }
        }
    }
}
