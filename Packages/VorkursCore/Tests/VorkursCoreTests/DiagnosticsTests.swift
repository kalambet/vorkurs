import Foundation
import Testing
@testable import VorkursCore

extension ArchiveStore {
    func failDiagnosticWrites(_ fail: Bool) {
        if fail { diagnosticsWriteHook = { throw VorkursError.message("fixture write failure") } }
        else { diagnosticsWriteHook = nil }
    }
}

@Test func diagnosticsMigrationPreservesActiveRoundAndLegacyErrors() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root)
    let box = MailboxInfo(accountID: "test", path: ["Inbox"], count: 10)
    try await store.beginRound([box], reconciliationInterval: 0)
    let before = try #require(try await store.checkpoint(for: box))
    try await store.markError(box.id, "legacy error")
    let db = try SQLite(path: root.appendingPathComponent("archive.sqlite").path)
    try removeIntegrationSchema(from: db)
    try db.exec("DROP TABLE indexing_diagnostics; PRAGMA user_version=4;")
    let reopened = try ArchiveStore(directory: root)
    #expect(try await reopened.roundPhase() == .metadata)
    #expect(try await reopened.checkpoint(for: box)?.generation == before.generation)
    #expect(try await reopened.checkpoint(for: box)?.nextOffset == before.nextOffset)
    #expect(try db.run("PRAGMA user_version").first?.number("user_version") == 6)
    let status = try await reopened.diagnosticsStatus()
    #expect(status.retainedCount == 0)
    #expect(status.currentErrors.first?.occurredAt == nil)
    #expect(status.currentErrors.first?.error == "legacy error")
}

@Test func diagnosticsHistoryIsBoundedDurableAndIndependentOfCurrentErrors() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root)
    let box = MailboxInfo(accountID: "fixture", path: ["Archive"], count: 1)
    try await store.saveMailboxes([box])
    for i in 0..<1002 {
        var event = IndexingDiagnostic(operation: "metadataBatch", error: MailWorkerFailure.appleEvent(-2700), mailbox: box, outcome: "deferred")
        event.occurredAt = Double(2000 - i)
        await store.recordDiagnostic(event)
    }
    let reopened = try ArchiveStore(directory: root)
    var status = try await reopened.diagnosticsStatus()
    #expect(status.retainedCount == 1000)
    #expect(status.recent.count == 10)
    #expect(status.recent.first?.id == 1002)
    #expect(status.recent.first?.occurredAt == "1970-01-01T00:16:39.000Z")
    #expect(status.currentErrors.isEmpty)
    try await reopened.beginRound([box], reconciliationInterval: 0)
    try await reopened.ingest([], mailbox: box, generation: "fixture", nextOffset: 1)
    status = try await reopened.diagnosticsStatus()
    #expect(status.retainedCount == 1000)
    let db = try SQLite(path: root.appendingPathComponent("archive.sqlite").path)
    #expect(try db.run("SELECT min(id) AS n FROM indexing_diagnostics").first?.number("n") == 3)
}

@Test func diagnosticsFailureDoesNotReplaceIndexingFailure() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root)
    await store.failDiagnosticWrites(true)
    let source = DiagnosticMail()
    let index = IngestCoordinator(store: store, mail: source)
    do { try await index.sweep(); Issue.record("Expected timeout") }
    catch let error as MailWorkerFailure { #expect(error.isTimeout) }
    let status = try await store.diagnosticsStatus()
    #expect(status.droppedEvents == 1)
    #expect(status.writeWarning == "fixture write failure")
    #expect(try await store.syncProgress()?.metadataDeferred == 1)
    await store.failDiagnosticWrites(false)
    await store.recordDiagnostic(IndexingDiagnostic(operation: "fixture", error: MailWorkerFailure.deadline, outcome: "deferred"))
    #expect(try await store.diagnosticsStatus().writeWarning == nil)
    #expect(try await store.diagnosticsStatus().droppedEvents == 1)
}

private actor DiagnosticMail: MailReading {
    let box = MailboxInfo(accountID: "fixture", path: ["Archive"], count: 8)
    func inventory() async throws -> [MailboxInfo] { [box] }
    func metadata(mailbox: MailboxInfo, first: Int, count: Int) async throws -> (Int, [MailMetadata]) { throw MailWorkerFailure.deadline }
    func body(mailbox: MailboxInfo, id: Int64) async throws -> BodyResult { throw MailWorkerFailure.appleEvent(-2700) }
}

@Test func diagnosticsMetadataAttemptUsesOriginalBatchAndIsRecordedOnce() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root), source = DiagnosticMail()
    await #expect(throws: MailWorkerFailure.self) { try await IngestCoordinator(store: store, mail: source).sweep() }
    let status = try await store.diagnosticsStatus()
    #expect(status.retainedCount == 1)
    let event = try #require(status.recent.first?.detail)
    #expect(event.offset == 1)
    #expect(event.requestedCount == 5)
    #expect(event.pass == 0)
    #expect(event.expectedCount == 8)
    #expect(event.category == "timeout")
    #expect(try await store.checkpoint(for: source.box)?.batchSize == 2)
}

@Test func diagnosticsEventSizeIsBounded() throws {
    var event = IndexingDiagnostic(operation: "metadataBatch", error: MailWorkerFailure.deadline, outcome: "deferred")
    event.worker = WorkerFailureContext(operation: "metadataBatch", occurredAt: 1, elapsedMilliseconds: 10, deadlineSeconds: 45,
        detail: MailErrorDetail(stage: "execute", message: String(repeating: "🛑", count: 5000), briefMessage: String(repeating: "x", count: 5000)))
    event.mailboxPath = Array(repeating: String(repeating: "🛑", count: 300), count: 40)
    let json = try event.encoded()
    #expect(json.utf8.count <= 16_384)
    let decoded = try JSONDecoder().decode(IndexingDiagnostic.self, from: Data(json.utf8))
    #expect(decoded.truncated)
}
