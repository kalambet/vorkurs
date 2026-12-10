import Foundation
import Testing
import VorkursArrivalInbox
@testable import VorkursCore

@Test func arrivalImportRecoversBothSidesOfAcknowledgment() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = try ArrivalInbox(directory: root.appendingPathComponent("inbox"))
    let store = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    let envelope = ArrivalEnvelope(messageID: "<fixture@example.test>", subject: "Arrival", sender: "a@example.test", recipients: [], sentAt: nil, receivedAt: nil)
    try inbox.append(envelope)
    let receipt = try #require(try inbox.pending().first)
    // Crash window: archive committed but transport has not been acknowledged.
    try await store.stageArrival(receipt)
    let reopened = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    let importer = ArrivalImporter(inbox: inbox, store: reopened)
    try await importer.drain()
    #expect(try inbox.status().pending == 0)
    #expect(try await reopened.arrivalSyncStatus().pending == 1)
    #expect(try await reopened.unacknowledgedArrivals().isEmpty)
    // Crash window: transport deleted, archive ack flag not committed.
    try SQLite(path: root.appendingPathComponent("archive/archive.sqlite").path).exec("UPDATE arrival_hints SET acked=0")
    try await importer.drain()
    #expect(try await reopened.unacknowledgedArrivals().isEmpty)
    #expect(try await reopened.status().messages == 0)
}
@Test func corruptInboxEnvelopeDoesNotBlockLaterArrivals() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = try ArrivalInbox(directory: root.appendingPathComponent("inbox"))
    let transport = try SQLite(path: root.appendingPathComponent("inbox/arrivals.sqlite").path)
    try transport.exec("INSERT INTO arrivals(receipt,observed,payload) VALUES('corrupt',0,x'00')")
    let envelope = ArrivalEnvelope(messageID: nil, subject: "Valid", sender: "a@example.test", recipients: [], sentAt: nil, receivedAt: nil)
    try inbox.append(envelope)
    let store = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    try await ArrivalImporter(inbox: inbox, store: store).drain()
    #expect(try inbox.status().pending == 0)
    #expect(try await store.arrivalSyncStatus().pending == 1)
    #expect(try await store.arrivalSyncStatus().reconciliationRequired)
}
@Test func schemaThreeUpgradePreservesActiveRound() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root)
    let box = MailboxInfo(accountID: "test", path: ["Inbox"], count: 10)
    try await store.beginRound([box], reconciliationInterval: 0)
    let checkpoint = try #require(try await store.checkpoint(for: box))
    let db = try SQLite(path: root.appendingPathComponent("archive.sqlite").path)
    try removeIntegrationSchema(from: db)
    try db.exec("DROP TABLE indexing_diagnostics; DROP TABLE arrival_sources; DROP TABLE arrival_hints; DROP TABLE arrival_batches; DROP TABLE arrival_batch_hints; DROP TABLE arrival_bodies; DROP TABLE body_claims; DROP TABLE sync_schedule; ALTER TABLE sync_round DROP COLUMN loss_generation; ALTER TABLE sync_round DROP COLUMN required_passes; ALTER TABLE sync_mailboxes DROP COLUMN turn; PRAGMA user_version=3;")
    let reopened = try ArchiveStore(directory: root)
    #expect(try await reopened.roundPhase() == .metadata)
    #expect(try await reopened.checkpoint(for: box)?.generation == checkpoint.generation)
    #expect(try db.run("SELECT required_passes FROM sync_round").first?.number("required_passes") == 1)
}

@Test func arrivalUpsertPreservesScanAndCachedBody() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    let inbox = try ArrivalInbox(directory: root.appendingPathComponent("inbox"))
    let box = MailboxInfo(accountID: "test", path: ["Inbox"], count: 1)
    try await store.beginRound([box], reconciliationInterval: 0)
    var checkpoint = try #require(try await store.checkpoint(for: box))
    checkpoint.nextOffset = 2
    let record = MailMetadata(localID: 1, rfcID: "fixture@example.test", subject: "Arrival", sender: "a@example.test", recipients: "", sentAt: 1, receivedAt: 2, isRead: false, isFlagged: false)
    try await store.ingest([record], mailbox: box, generation: checkpoint.generation, nextOffset: 2, checkpoint: checkpoint)
    let db = try SQLite(path: root.appendingPathComponent("archive/archive.sqlite").path)
    try db.exec("UPDATE messages SET body='cached text',body_state='available',attempts=2; UPDATE mailboxes SET error='unrelated scan error'")
    let hint = ArrivalEnvelope(messageID: "<fixture@example.test>", subject: "Arrival", sender: "a@example.test", recipients: [], sentAt: nil, receivedAt: nil)
    try inbox.append(hint)
    try await ArrivalImporter(inbox: inbox, store: store).drain()
    let batch = try #require(try await store.beginArrivalBatch())
    let job = try #require(try await store.claimArrival(in: batch))
    try await store.saveArrival(job, mailbox: box, metadata: record)
    try await store.finishArrivalBatch(batch)
    let row = try #require(try db.run("SELECT * FROM messages").first)
    #expect(row.text("generation") == checkpoint.generation)
    #expect(row.text("body") == "cached text")
    #expect(row.number("attempts") == 2)
    #expect(try await store.checkpoint(for: box)?.nextOffset == 2)
    #expect(try db.run("SELECT count(*) AS n FROM scan_observations").first?.number("n") == 1)
    #expect(try db.run("SELECT error FROM mailboxes").first?.text("error") == "unrelated scan error")
    #expect(try db.run("SELECT state FROM arrival_bodies").first?.text("state") == "done")
    #expect(try await store.arrivalSyncStatus().resolved == 1)
}

@Test func arrivalRetriesAreBoundedAndYieldToNewHints() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    let inbox = try ArrivalInbox(directory: root.appendingPathComponent("inbox"))
    for _ in 0..<18 {
        try inbox.append(ArrivalEnvelope(messageID: "<fixture@example.test>", subject: "Arrival", sender: "a@example.test", recipients: [], sentAt: nil, receivedAt: nil))
    }
    try await ArrivalImporter(inbox: inbox, store: store).drain()
    let now = Date()
    let batch = try #require(try await store.beginArrivalBatch(now: now))
    let first = try #require(try await store.claimArrival(in: batch))
    try await store.deferArrival(first, reason: "not visible", retry: true, now: now)
    try await store.finishArrivalBatch(batch)
    let secondBatch = try #require(try await store.beginArrivalBatch(now: now.addingTimeInterval(11)))
    let next = try #require(try await store.claimArrival(in: secondBatch))
    #expect(next.id != first.id)
    let db = try SQLite(path: root.appendingPathComponent("archive/archive.sqlite").path)
    #expect(try db.run("SELECT count(*) AS n FROM arrival_batch_hints WHERE batch_id=?", [.integer(batch)]).first?.number("n") == 16)
    #expect(try db.run("SELECT attempts FROM arrival_hints WHERE id=?", [.integer(first.id)]).first?.number("attempts") == 1)
    try await store.recoverArrivalClaims()
    #expect(try db.run("SELECT count(*) AS n FROM arrival_hints WHERE state='active'").first?.number("n") == 0)
}

@Test func inboxLockFailureKeepsCommittedReceiptsAndSchemaSkewIsRejected() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = try ArrivalInbox(directory: root)
    let hint = ArrivalEnvelope(messageID: nil, subject: "Arrival", sender: "a@example.test", recipients: [], sentAt: nil, receivedAt: nil)
    try inbox.append(hint)
    let db = try SQLite(path: root.appendingPathComponent("arrivals.sqlite").path)
    try db.exec("BEGIN IMMEDIATE")
    let started = Date()
    #expect(throws: ArrivalInboxError.self) { try inbox.append(ArrivalEnvelope(messageID: nil, subject: "Blocked", sender: "a@example.test", recipients: [], sentAt: nil, receivedAt: nil)) }
    #expect(Date().timeIntervalSince(started) < 1)
    try db.exec("ROLLBACK")
    #expect(try inbox.pending().map(\.envelope.receiptID) == [hint.receiptID])
    try db.exec("PRAGMA user_version=2")
    #expect(throws: ArrivalInboxError.self) { _ = try ArrivalInbox(directory: root) }
    #expect(try db.run("PRAGMA user_version").first?.number("user_version") == 2)
}

@Test func concurrentArrivalCallbacksPreserveEveryAcceptedReceipt() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = try ArrivalInbox(directory: root)
    let accepted = await withTaskGroup(of: UUID?.self, returning: [UUID].self) { group in
        for _ in 0..<32 {
            group.addTask {
                let hint = ArrivalEnvelope(messageID: nil, subject: "Arrival", sender: "a@example.test", recipients: [], sentAt: nil, receivedAt: nil)
                do { try inbox.append(hint); return hint.receiptID } catch { return nil }
            }
        }
        var ids: [UUID] = []
        for await id in group { if let id { ids.append(id) } }
        return ids
    }
    #expect(!accepted.isEmpty)
    let reopened = try ArrivalInbox(directory: root)
    #expect(Set(try reopened.pending(limit: 64).map(\.envelope.receiptID)) == Set(accepted))
}

@Test func failedArchiveCommitLeavesTransportReceiptForReplay() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = try ArrivalInbox(directory: root.appendingPathComponent("inbox"))
    let store = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    let hint = ArrivalEnvelope(messageID: nil, subject: "Arrival", sender: "a@example.test", recipients: [], sentAt: nil, receivedAt: nil)
    try inbox.append(hint)
    let db = try SQLite(path: root.appendingPathComponent("archive/archive.sqlite").path)
    try db.exec("CREATE TRIGGER simulate_storage_failure BEFORE INSERT ON arrival_hints BEGIN SELECT RAISE(ABORT,'storage failure'); END")
    let importer = ArrivalImporter(inbox: inbox, store: store)
    await #expect(throws: VorkursError.self) { try await importer.drain() }
    #expect(try inbox.pending().first?.envelope.receiptID == hint.receiptID)
    try db.exec("DROP TRIGGER simulate_storage_failure")
    try await importer.drain()
    #expect(try inbox.pending().isEmpty)
    #expect(try await store.arrivalSyncStatus().pending == 1)
}

@Test func lossHandoffReplaysAndDistinguishesLaterFailures() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = try ArrivalInbox(directory: root.appendingPathComponent("inbox"), capacity: 1)
    let store = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    func hint() -> ArrivalEnvelope { ArrivalEnvelope(messageID: nil, subject: "Arrival", sender: "a@example.test", recipients: [], sentAt: nil, receivedAt: nil) }
    try inbox.append(hint())
    #expect(throws: ArrivalInboxError.self) { try inbox.append(hint()) }
    // Crash window after transport loss ack; cumulative count must still replay.
    try inbox.acknowledgeLosses(through: 1)
    try await store.importArrivalLosses(from: inbox)
    let db = try SQLite(path: root.appendingPathComponent("archive/archive.sqlite").path)
    #expect(try db.run("SELECT loss_generation FROM sync_schedule").first?.number("loss_generation") == 1)
    try await store.importArrivalLosses(from: inbox)
    #expect(try db.run("SELECT loss_generation FROM sync_schedule").first?.number("loss_generation") == 1)
    #expect(throws: ArrivalInboxError.self) { try inbox.append(hint()) }
    try inbox.acknowledgeLosses(through: 1)
    #expect(try inbox.status().reconciliationRequired)
    try await store.importArrivalLosses(from: inbox)
    #expect(try db.run("SELECT loss_generation FROM sync_schedule").first?.number("loss_generation") == 2)
}
