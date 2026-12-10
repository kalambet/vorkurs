import Foundation
import Testing
@testable import VorkursCore

private func record(_ id: Int64) -> MailMetadata {
    MailMetadata(localID: id, rfcID: "rfc-\(id)", subject: "Fixture", sender: "fixture@example.test", recipients: "", sentAt: Double(id), receivedAt: Double(id), isRead: true, isFlagged: false)
}
private actor FixtureMail: MailReading {
    var rows = (1...8).map { record(Int64($0)) }
    var calls: [Int] = []
    var empty = false
    var churnOnSecondPass = false
    var box = MailboxInfo(accountID: "fixture", path: ["Archive"], count: 8)
    var offline = false
    func inventory() async throws -> [MailboxInfo] {
        if offline { throw VorkursError.message("Fixture account offline") }
        var observed = box; observed.count = rows.count
        return [observed]
    }
    func metadata(mailbox: MailboxInfo, first: Int, count: Int) async throws -> (Int, [MailMetadata]) {
        calls.append(first)
        if churnOnSecondPass && calls.count == 3 { rows[0] = record(99) }
        if empty { return (rows.count, []) }
        return (rows.count, Array(rows.dropFirst(first - 1).prefix(count)))
    }
    func body(mailbox: MailboxInfo, id: Int64) async throws -> BodyResult {
        BodyResult(body: MailBody(text: "Fixture body", attachments: []), recipients: [], rfcID: "rfc-\(id)", subject: "Fixture", sender: "fixture@example.test")
    }
    func setEmpty(_ value: Bool) { empty = value }
    func replaceFirst() { churnOnSecondPass = true }
    func setOffline(_ value: Bool) { offline = value }
    func rename() { box = MailboxInfo(accountID: box.accountID, path: ["Renamed"], count: rows.count) }
    func arriveAndRemove() { rows.removeFirst(); rows.append(record(99)); rows.append(record(100)) }
}
@Test func interruptedScanResumesAndPreservesBodies() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = FixtureMail()
    let store = try ArchiveStore(directory: directory)
    try await IngestCoordinator(store: store, mail: source, policy: immediateIngestPolicy).sweep()
    #expect(try await store.status().messages == 8)
    #expect(try await store.status().cachedBodies == 8)
    let reopened = try ArchiveStore(directory: directory)
    let resumed = IngestCoordinator(store: reopened, mail: source, policy: immediateIngestPolicy)
    try await resumed.sweep()
    #expect(await source.calls == [1, 6, 1, 6, 1, 6, 1, 6])
    #expect(try await reopened.status().cachedBodies == 8)
    try await resumed.sweep(); try await resumed.sweep()
    #expect(try await reopened.status().lastReconciledAt != nil)
    #expect(try await reopened.status().messages == 8)
}
@Test func prematureEmptyBatchDoesNotCompleteScan() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = FixtureMail(), store = try ArchiveStore(directory: directory)
    let index = IngestCoordinator(store: store, mail: source, policy: immediateIngestPolicy)
    try await index.sweep()
    await source.setEmpty(true)
    try await index.sweep()
    #expect(try await store.status().lastReconciledAt == nil)
    #expect(try await store.status().note.contains("1 mailbox errors"))
    let box = await source.box
    #expect(try await store.checkpoint(for: box)?.nextOffset == 1)
}
@Test func equalCountChurnDoesNotEstablishCoverage() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = FixtureMail(), store = try ArchiveStore(directory: directory)
    let index = IngestCoordinator(store: store, mail: source, policy: immediateIngestPolicy)
    await source.replaceFirst()
    try await index.sweep()
    #expect(try await store.status().lastReconciledAt == nil)
    #expect(try await store.status().note.contains("1 mailbox errors"))
    #expect(try await store.status().messages == 9)
}
@Test func migrationPreservesCacheAndRejectsFutureSchema() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = FixtureMail(), store = try ArchiveStore(directory: directory)
    try await IngestCoordinator(store: store, mail: source, policy: immediateIngestPolicy).sweep()
    let db = try SQLite(path: directory.appendingPathComponent("archive.sqlite").path)
    try removeIntegrationSchema(from: db)
    try db.exec("DROP TABLE indexing_diagnostics; DROP TABLE arrival_sources; DROP TABLE arrival_hints; DROP TABLE arrival_batches; DROP TABLE arrival_batch_hints; DROP TABLE arrival_bodies; DROP TABLE body_claims; DROP TABLE sync_schedule; DROP TABLE sync_round; DROP TABLE sync_mailboxes; DROP TABLE sync_bodies; ALTER TABLE messages DROP COLUMN headers; ALTER TABLE messages DROP COLUMN message_bytes; ALTER TABLE messages DROP COLUMN attachment_metadata; ALTER TABLE messages DROP COLUMN attachment_inventory_state; DROP TABLE scan_checkpoints; DROP TABLE scan_observations; DROP TABLE source_checks; ALTER TABLE mailboxes DROP COLUMN present; PRAGMA user_version=1;")
    try db.exec("UPDATE mailboxes SET scanned=123; UPDATE messages SET misses=3;")
    let migrated = try ArchiveStore(directory: directory)
    #expect(try await migrated.status().cachedBodies == 8)
    #expect(try await migrated.status().lastReconciledAt == nil)
    #expect(try db.run("SELECT sum(misses) AS n FROM messages").first?.number("n") == 0)
    #expect(try db.run("PRAGMA user_version").first?.number("user_version") == 6)
    try db.exec("PRAGMA user_version=99")
    #expect(throws: VorkursError.self) { try ArchiveStore(directory: directory) }
    #expect(try db.run("PRAGMA user_version").first?.number("user_version") == 99)
}
@Test func backupAndExplicitPurgePreserveRetainedMail() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = FixtureMail(), store = try ArchiveStore(directory: directory)
    try await IngestCoordinator(store: store, mail: source, policy: immediateIngestPolicy).sweep()
    let db = try SQLite(path: directory.appendingPathComponent("archive.sqlite").path)
    try db.run("UPDATE messages SET misses=2 WHERE local_id=1")
    let job = try #require(try await store.missingCandidate(in: source.inventory()))
    try await store.recordPresence(.unknown, job: job)
    #expect(try await store.previewPurge().count == 0)
    try await store.recordPresence(.absent, job: job)
    #expect(try await store.status().cachedBodies == 8)
    let backup = try await store.backup()
    let copy = try SQLite(path: backup.path)
    #expect(try copy.run("SELECT count(*) AS n FROM messages").first?.number("n") == 8)
    let preview = try await store.previewPurge()
    #expect(preview.count == 1)
    try await store.purge(preview)
    #expect(try await store.status().messages == 7)
    #expect(try copy.run("SELECT count(*) AS n FROM messages").first?.number("n") == 8)
    try await store.rebuild()
    await #expect(throws: VorkursError.self) { try await store.purge(preview) }
}
@Test func disappearedMailboxIsRetainedButNotClaimedCurrent() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), source = FixtureMail()
    try await IngestCoordinator(store: store, mail: source, policy: immediateIngestPolicy).sweep()
    try await store.saveMailboxes([])
    #expect(try await store.search(SearchOptions()).hits.count == 8)
    var current = SearchOptions(); current.currentlyInMailOnly = true
    #expect(try await store.search(current).hits.isEmpty)
    #expect(try await store.status().observedMemberships == 0)
    #expect(try await store.status().lastReconciledAt == nil)
}
@Test func lowSpaceStopsBeforeReadingMailAndEmptyBodiesStayUnverified() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), source = FixtureMail()
    let paused = IngestCoordinator(store: store, mail: source, reserveBytes: Int64.max)
    await #expect(throws: VorkursError.self) { try await paused.sweep() }
    #expect(await source.calls.isEmpty)
    let box = await source.box
    try await store.saveMailboxes([box])
    try await store.ingest([record(1)], mailbox: box, generation: "empty", nextOffset: 2)
    let job = try #require(try await store.nextBodyJob())
    let empty = BodyResult(body: MailBody(text: "", attachments: []), recipients: [], rfcID: job.rfcID, subject: job.subject, sender: job.sender)
    try await store.saveBody(empty, job: job)
    #expect(try await store.status().cachedBodies == 0)
    #expect(try await store.status().pendingBodies == 1)
    try await store.saveBody(empty, job: job); try await store.saveBody(empty, job: job)
    #expect(try await store.status().unavailableBodies == 1)
    try await store.retryBodies()
    #expect(try await store.status().pendingBodies == 1)
}
@Test func onlyOneApplicationOwnsAnArchive() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    do {
        let first = try ApplicationLock(directory: directory)
        #expect(throws: VorkursError.self) { try ApplicationLock(directory: directory) }
        withExtendedLifetime(first) {}
    }
    let resumed = try ApplicationLock(directory: directory)
    withExtendedLifetime(resumed) {}
}
@Test func offlineRenameAndArrivalRetainPreviousCache() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), source = FixtureMail()
    let index = IngestCoordinator(store: store, mail: source, policy: immediateIngestPolicy)
    try await index.sweep()
    await source.setOffline(true)
    await #expect(throws: VorkursError.self) { try await index.sweep() }
    #expect(try await store.status().cachedBodies == 8)
    await source.setOffline(false); await source.arriveAndRemove()
    try await index.sweep(); try await index.sweep()
    #expect(try await store.status().lastReconciledAt != nil)
    let beforeRename = try await store.status().messages
    await source.rename(); try await index.sweep()
    #expect(try await store.status().messages > beforeRename)
    #expect(try await store.status().note.contains("1 previously known mailboxes"))
}
@Test func missingRFCIdentifiersDoNotCollapseDistinctMessages() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory)
    let box = MailboxInfo(accountID: "fixture", path: ["Archive"], count: 2)
    try await store.saveMailboxes([box])
    var first = record(1), second = record(2)
    first.rfcID = ""; second.rfcID = ""
    try await store.ingest([first, second], mailbox: box, generation: "fixture", nextOffset: 3)
    #expect(try await store.status().messages == 2)
}

private var immediateIngestPolicy: MailAutomationPolicy {
    var policy = MailAutomationPolicy()
    policy.reconciliationInterval = 0
    return policy
}
