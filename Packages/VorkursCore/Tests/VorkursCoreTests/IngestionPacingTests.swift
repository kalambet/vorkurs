import Foundation
import Testing
@testable import VorkursCore

private func fixtureMetadata(_ id: Int) -> MailMetadata {
    var result = MailMetadata(localID: Int64(id), rfcID: "rfc-\(id)", subject: "Fixture", sender: "fixture@example.test", recipients: "", sentAt: 0, receivedAt: 0, isRead: true, isFlagged: false)
    result.headers = "Message-ID: rfc-\(id)"
    result.recipientAddresses = ["recipient@example.test"]
    result.messageBytes = 100
    result.attachmentMetadata = [MailAttachmentInfo(id: "attachment-\(id)", name: "invoice.pdf", mimeType: "application/pdf", approximateBytes: 50, downloaded: false)]
    return result
}
private actor RoundMail: MailReading {
    var inventories = 0
    var metadataCalls = 0
    var metadataRecords = 0
    var bodies: [String] = []
    var bodySawIncompleteMetadata = false
    var blockBodies = false
    var failMetadata = false
    var failBody: MailWorkerFailure?
    var count = 6
    var observedExtra = 0
    func inventory() async throws -> [MailboxInfo] {
        inventories += 1
        return [MailboxInfo(accountID: "fixture", path: ["A"], count: count), MailboxInfo(accountID: "fixture", path: ["B"], count: count)]
    }
    func metadata(mailbox: MailboxInfo, first: Int, count: Int) async throws -> (Int, [MailMetadata]) {
        metadataCalls += 1
        if failMetadata { throw MailWorkerFailure.deadline }
        try await Task.sleep(for: .milliseconds(5))
        let rows = (first..<min(first + count, self.count + 1)).map { fixtureMetadata($0) }
        metadataRecords += rows.count
        return (self.count + observedExtra, rows)
    }
    func body(mailbox: MailboxInfo, id: Int64) async throws -> BodyResult {
        if metadataRecords < count * 4 { bodySawIncompleteMetadata = true }
        bodies.append("\(mailbox.id):\(id)")
        if blockBodies { try await Task.sleep(for: .seconds(30)) }
        if let failBody { throw failBody }
        return BodyResult(body: MailBody(text: "Body fixture", attachments: []), recipients: [], rfcID: "rfc-\(id)", subject: "Fixture", sender: "fixture@example.test")
    }
    func setBlocked(_ value: Bool) { blockBodies = value }
    func setMetadataFailure(_ value: Bool) { failMetadata = value }
    func setBodyFailure(_ value: MailWorkerFailure?) { failBody = value }
    func setCount(_ value: Int) { count = value }
    func setChurn() { observedExtra = 1 }
}
private var everyRoundPolicy: MailAutomationPolicy {
    var policy = MailAutomationPolicy(); policy.reconciliationInterval = 0
    return policy
}

@Test func metadataBarrierAndDistinctContentClaims() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), mail = RoundMail()
    let index = IngestCoordinator(store: store, mail: mail, policy: everyRoundPolicy)
    try await index.sweep()
    #expect(await mail.metadataRecords == 24)
    #expect(await mail.bodySawIncompleteMetadata == false)
    let bodies = await mail.bodies
    #expect(bodies.count == 12); #expect(Set(bodies).count == 12)
    #expect(try await store.syncProgress()?.phase == .complete)
    #expect(try await store.syncProgress()?.bodiesCompleted == 12)
    #expect(try await store.status().cachedBodies == 12)
    var query = SearchOptions(); query.query = "invoice"
    #expect(try await store.search(query).hits.count == 12)
    query.query = ""; query.recipient = "recipient@example.test"
    let hit = try #require(try await store.search(query).hits.first)
    let cached = try await store.message(id: hit.id)
    #expect(cached.attachmentMetadata?.first?.approximateBytes == 50)
    #expect(cached.attachmentMetadata?.first?.downloaded == false)
    #expect(cached.messageBytes == 100)
    // Subsequent metadata rounds do not fetch already cached bodies.
    try await index.sweep()
    #expect(await mail.bodies.count == 12)
    #expect(try await store.status().lastReconciledAt != nil)
}

@Test func interruptedContentRoundResumesWithoutInventoryOrMetadata() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), mail = RoundMail()
    await mail.setBlocked(true)
    let index = IngestCoordinator(store: store, mail: mail, policy: everyRoundPolicy)
    let task = Task { try await index.sweep() }
    for _ in 0..<200 {
        if await mail.bodies.count >= 2 { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(try await store.syncProgress()?.phase == .content)
    let reopened = try ArchiveStore(directory: directory), resumedSource = RoundMail()
    try await IngestCoordinator(store: reopened, mail: resumedSource).sweep()
    #expect(await resumedSource.inventories == 0)
    #expect(await resumedSource.metadataCalls == 0)
    #expect(try await reopened.status().cachedBodies == 12)
    #expect(try await reopened.syncProgress()?.phase == .complete)
}

@Test func metadataTimeoutShrinksCheckpointAndDefersInsteadOfLooping() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), mail = RoundMail()
    await mail.setMetadataFailure(true)
    let index = IngestCoordinator(store: store, mail: mail, policy: everyRoundPolicy)
    await #expect(throws: MailWorkerFailure.self) { try await index.sweep() }
    #expect(await mail.bodies.isEmpty)
    let db = try SQLite(path: directory.appendingPathComponent("archive.sqlite").path)
    let checkpoints = try db.run("SELECT data FROM scan_checkpoints")
    #expect(!checkpoints.isEmpty)
    for row in checkpoints {
        let cp = try JSONDecoder().decode(ScanCheckpoint.self, from: Data(row.text("data").utf8))
        #expect(cp.nextOffset == 1); #expect(cp.batchSize <= 5)
    }
    await mail.setMetadataFailure(false)
    try await index.sweep()
    #expect(try await store.syncProgress()?.metadataDeferred ?? 0 > 0)
    #expect(try await store.syncProgress()?.phase == .complete)
}

@Test(arguments: [MailWorkerFailure.deadline, .appleEvent(-1712), .busy, .queueExpired])
func serviceBodyFailuresPreserveAttempts(_ failure: MailWorkerFailure) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), mail = RoundMail()
    await mail.setBodyFailure(failure)
    await #expect(throws: MailWorkerFailure.self) { try await IngestCoordinator(store: store, mail: mail).sweep() }
    let db = try SQLite(path: directory.appendingPathComponent("archive.sqlite").path)
    #expect(try db.run("SELECT sum(attempts) AS n FROM messages").first?.number("n") == 0)
    #expect(try await store.syncProgress()?.phase == .content)
    let diagnostics = try await store.diagnosticsStatus()
    #expect(diagnostics.recent.contains { $0.detail.operation == "readBody" && $0.detail.localMessageID != nil })
}

@Test func metadataChurnDoesNotExtendRoundOrProveAbsence() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), mail = RoundMail()
    await mail.setChurn()
    try await IngestCoordinator(store: store, mail: mail).sweep()
    #expect(await mail.metadataRecords == 12)
    #expect(try await store.syncProgress()?.metadataDeferred == 2)
    #expect(try await store.status().lastReconciledAt == nil)
    let diagnostics = try await store.diagnosticsStatus()
    #expect(diagnostics.recent.contains { $0.detail.category == "sourceChanged" && $0.detail.observedCount != $0.detail.expectedCount })
}

@Test func phaseTransitionRejectsOutstandingMetadataAndClaimsRecover() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), mail = RoundMail()
    try await store.beginRound(mail.inventory(), reconciliationInterval: 0)
    let first = try #require(try await store.claimMailbox())
    let second = try #require(try await store.claimMailbox())
    #expect(first.mailbox.id != second.mailbox.id)
    #expect(try await store.claimMailbox() == nil)
    await #expect(throws: VorkursError.self) { try await store.enterContentPhase() }
    let reopened = try ArchiveStore(directory: directory)
    try await reopened.recoverSyncClaims()
    #expect(try await reopened.claimMailbox() != nil)
}

@Test func schemaTwoMigrationPreservesBodiesAndMarksAttachmentsUnknown() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), mail = RoundMail()
    try await IngestCoordinator(store: store, mail: mail).sweep()
    let db = try SQLite(path: directory.appendingPathComponent("archive.sqlite").path)
    try removeIntegrationSchema(from: db)
    try db.exec("DROP TABLE indexing_diagnostics; DROP TABLE arrival_sources; DROP TABLE arrival_hints; DROP TABLE arrival_batches; DROP TABLE arrival_batch_hints; DROP TABLE arrival_bodies; DROP TABLE body_claims; DROP TABLE sync_schedule; DROP TABLE sync_round; DROP TABLE sync_mailboxes; DROP TABLE sync_bodies; ALTER TABLE messages DROP COLUMN headers; ALTER TABLE messages DROP COLUMN message_bytes; ALTER TABLE messages DROP COLUMN attachment_metadata; ALTER TABLE messages DROP COLUMN attachment_inventory_state; PRAGMA user_version=2;")
    // Simulate one partly scanned v2 mailbox and another recently reconciled one.
    let boxes = try await mail.inventory()
    var checkpoint = try #require(try await store.checkpoint(for: boxes[0], reconciliationInterval: 0))
    checkpoint.pass = 1; checkpoint.nextOffset = 6
    try await store.saveCheckpoint(checkpoint)
    try db.exec("UPDATE mailboxes SET scanned=strftime('%s','now')")
    let reopened = try ArchiveStore(directory: directory)
    #expect(try db.run("SELECT count(*) AS n FROM scan_checkpoints").first?.number("n") == 0)
    #expect(try db.run("SELECT count(*) AS n FROM mailboxes WHERE scanned IS NULL").first?.number("n") == 2)
    #expect(try await reopened.status().cachedBodies == 12)
    #expect(try db.run("SELECT count(*) AS n FROM messages WHERE attachment_inventory_state='unknown'").first?.number("n") == 12)
    #expect(try db.run("PRAGMA user_version").first?.number("user_version") == 6)
    let refreshed = RoundMail()
    try await IngestCoordinator(store: reopened, mail: refreshed).sweep()
    #expect(await refreshed.metadataRecords == 24)
    #expect(await refreshed.bodies.isEmpty)
    #expect(try db.run("SELECT count(*) AS n FROM messages WHERE attachment_inventory_state='known'").first?.number("n") == 12)
}

@Test func emptyBodyRoundOutcomeIsAtomicAndSurvivesRestart() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), mail = RoundMail()
    await mail.setBlocked(true)
    let index = IngestCoordinator(store: store, mail: mail)
    let task = Task { try await index.sweep() }
    for _ in 0..<200 {
        if await mail.bodies.count >= 2 { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    task.cancel(); _ = try? await task.value
    let job = try #require(try await store.claimRoundBody())
    let result = BodyResult(body: MailBody(text: "", attachments: []), recipients: [], rfcID: job.rfcID, subject: job.subject, sender: job.sender)
    try await store.saveBody(result, job: job, finishRound: true)
    let reopened = try ArchiveStore(directory: directory)
    try await reopened.recoverSyncClaims()
    let db = try SQLite(path: directory.appendingPathComponent("archive.sqlite").path)
    #expect(try db.run("SELECT state FROM sync_bodies WHERE message_id=?", [.text(job.id)]).first?.text("state") == "deferred")
    #expect(try await reopened.syncProgress()?.bodiesDeferred == 1)
}
