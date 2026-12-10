import Foundation
import Testing
import VorkursArrivalInbox
@testable import VorkursCore

private func arrivalRecord(_ id: Int64) -> MailMetadata {
    MailMetadata(localID: id, rfcID: "\(id)@example.test", subject: "Arrival \(id)", sender: "a@example.test", recipients: "", sentAt: 1, receivedAt: Double(id), isRead: false, isFlagged: false)
}
private func arrivalHint(_ id: Int64) -> ArrivalEnvelope {
    ArrivalEnvelope(messageID: "<\(id)@example.test>", subject: "Arrival \(id)", sender: "a@example.test", recipients: [], sentAt: nil, receivedAt: nil)
}
private actor ArrivalMailFixture: MailReading, ArrivalReading {
    let box = MailboxInfo(accountID: "test", path: ["Inbox"], count: 6)
    var events: [String] = []
    var metadataRows = 0
    var active = 0
    var peak = 0
    var bodyBeforeBarrier = false
    var metadataDuringBody = false
    var activeBodies = 0
    var inventories = 0
    var failLookup = false
    func setFailLookup() { failLookup = true }
    func accounts() async throws -> [MailAccountInfo] { [] }
    func inboxes() async throws -> [MailboxInfo] { [box] }
    func inventory() async throws -> [MailboxInfo] { inventories += 1; return [box] }
    func metadata(mailbox: MailboxInfo, first: Int, count: Int) async throws -> (Int, [MailMetadata]) {
        active += 1; peak = max(peak, active)
        defer { active -= 1 }
        metadataDuringBody = metadataDuringBody || activeBodies > 0
        events.append("metadata")
        try await Task.sleep(for: .milliseconds(2))
        let rows = (first..<min(first + count, 7)).map { arrivalRecord(Int64($0)) }
        metadataRows += rows.count
        return (6, rows)
    }
    func resolveArrival(_ hint: ArrivalEnvelope, in mailbox: MailboxInfo) async throws -> ArrivalResolution {
        active += 1; peak = max(peak, active)
        defer { active -= 1 }
        metadataDuringBody = metadataDuringBody || activeBodies > 0
        events.append("arrival")
        if failLookup { throw MailWorkerFailure.appleEvent(-2700) }
        try await Task.sleep(for: .milliseconds(2))
        guard let id = Int64(hint.subject.replacingOccurrences(of: "Arrival ", with: "")) else { return .unavailable }
        return .confirmed(mailbox: box, metadata: arrivalRecord(id))
    }
    func body(mailbox: MailboxInfo, id: Int64) async throws -> BodyResult {
        active += 1; activeBodies += 1; peak = max(peak, active)
        defer { active -= 1; activeBodies -= 1 }
        bodyBeforeBarrier = bodyBeforeBarrier || metadataRows < 12
        events.append("body:\(id)")
        try await Task.sleep(for: .milliseconds(2))
        return BodyResult(body: MailBody(text: "Body", attachments: []), recipients: [], rfcID: "\(id)@example.test", subject: "Arrival \(id)", sender: "a@example.test")
    }
}

@Test(arguments: [1, 2]) func arrivalSchedulerKeepsBarrierAndBounds(_ workers: Int) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    let inbox = try ArrivalInbox(directory: root.appendingPathComponent("inbox"))
    for id in 100..<124 { try inbox.append(arrivalHint(Int64(id))) }
    try await ArrivalImporter(inbox: inbox, store: store).drain()
    let mail = ArrivalMailFixture()
    let index = IngestCoordinator(store: store, mail: mail, maximumConcurrentOperations: workers)
    for _ in 0..<12 { try await index.sweep() }
    #expect(await mail.peak <= workers)
    #expect(await mail.bodyBeforeBarrier == false)
    #expect(await mail.metadataDuringBody == false)
    #expect(await mail.inventories == 1)
    #expect(try await store.arrivalSyncStatus().resolved == 24)
    let events = await mail.events
    let bodies = events.filter { $0.hasPrefix("body:") }
    // This fake resolves arrivals outside its fixed inventory. Those observed
    // absent by both passes remain deferred; later arrivals may fetch bodies.
    #expect(bodies.count > 6)
    #expect(Set(bodies).count == bodies.count)
    #expect(try await store.status().cachedBodies == bodies.count)
    var arrivalsSinceBoundary = 0
    for event in events {
        if event == "arrival" { arrivalsSinceBoundary += 1; #expect(arrivalsSinceBoundary <= 2) }
        else { arrivalsSinceBoundary = 0 }
    }
}

@Test func sharedBodyClaimAndEmptyDeferralAreAtomicAcrossOrigins() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    let inbox = try ArrivalInbox(directory: root.appendingPathComponent("inbox"))
    let box = MailboxInfo(accountID: "test", path: ["Inbox"], count: 1)
    try await store.beginRound([box], reconciliationInterval: 0)
    try await store.ingest([arrivalRecord(1)], mailbox: box, generation: "fixture", nextOffset: 2)
    try inbox.append(arrivalHint(1))
    try await ArrivalImporter(inbox: inbox, store: store).drain()
    let batch = try #require(try await store.beginArrivalBatch())
    let arrival = try #require(try await store.claimArrival(in: batch))
    try await store.saveArrival(arrival, mailbox: box, metadata: arrivalRecord(1))
    #expect(try await store.claimRoundBody() == nil)
    try await store.finishArrivalBatch(batch)
    #expect(try await store.claimRoundBody() == nil)
    try await store.finishMailbox(box.id)
    try await store.enterContentPhase()
    let job = try #require(try await store.claimRoundBody())
    #expect(try await store.claimRoundBody() == nil)
    try await store.saveBody(BodyResult(body: MailBody(text: "", attachments: []), recipients: [], rfcID: job.rfcID, subject: job.subject, sender: job.sender), job: job, finishRound: true)
    let db = try SQLite(path: root.appendingPathComponent("archive/archive.sqlite").path)
    for table in ["sync_bodies", "arrival_bodies"] {
        #expect(try db.run("SELECT state FROM \(table)").first?.text("state") == "deferred")
    }
    #expect(try db.run("SELECT count(*) AS n FROM body_claims").first?.number("n") == 0)
    let reopened = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    try await reopened.recoverSyncClaims()
    #expect(try await reopened.claimRoundBody() == nil)
}

@Test func reconciliationScheduleSurvivesRestartAndDeferredAttempts() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root)
    let box = MailboxInfo(accountID: "test", path: ["Inbox"], count: 1)
    try await store.beginRound([box], reconciliationInterval: 0, requiredPasses: 2)
    try await store.finishMailbox(box.id, error: "Offline")
    try await store.enterContentPhase()
    let ended = Date(timeIntervalSince1970: 10000)
    try await store.completeRound(now: ended)
    let reopened = try ArchiveStore(directory: root)
    #expect(try await reopened.roundDue(now: ended.addingTimeInterval(1799)) == false)
    #expect(try await reopened.roundDue(now: ended.addingTimeInterval(1800)))
    #expect(try await reopened.arrivalSyncStatus().lastAttemptCompleted == 10000)
    #expect(try await reopened.arrivalSyncStatus().lastSuccessfulReconciliation == nil)
    try await reopened.beginRound([box], reconciliationInterval: 0, requiredPasses: 2)
    #expect(try await reopened.roundDue(now: ended.addingTimeInterval(86400)) == false)
}

@Test func identicalHintsNeverSuppressAnotherAccountMembership() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    let inbox = try ArrivalInbox(directory: root.appendingPathComponent("inbox"))
    let a = MailboxInfo(accountID: "A", path: ["Inbox"], count: 1)
    let b = MailboxInfo(accountID: "B", path: ["Inbox"], count: 1)
    try await store.beginRound([a, b], reconciliationInterval: 0)
    try inbox.append(arrivalHint(1)); try inbox.append(arrivalHint(1))
    try await ArrivalImporter(inbox: inbox, store: store).drain()
    let batch = try #require(try await store.beginArrivalBatch())
    let first = try #require(try await store.claimArrival(in: batch))
    try await store.recordArrivalOperation(in: batch)
    try await store.saveArrival(first, mailbox: a, metadata: arrivalRecord(1))
    #expect(try await store.arrivalSyncStatus().pending == 1)
    let second = try #require(try await store.claimArrival(in: batch))
    try await store.recordArrivalOperation(in: batch)
    try await store.saveArrival(second, mailbox: b, metadata: arrivalRecord(1))
    let reopened = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    #expect(try await reopened.remainingArrivalOperations(in: batch) == 0)
    #expect(try await reopened.status().messages == 2)
    #expect(try await reopened.arrivalSyncStatus().resolved == 2)
}

@Test func arrivalLookupFailureIsDiagnosedOncePerAttempt() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root.appendingPathComponent("archive"))
    let inbox = try ArrivalInbox(directory: root.appendingPathComponent("inbox"))
    try inbox.append(arrivalHint(100))
    try await ArrivalImporter(inbox: inbox, store: store).drain()
    let mail = ArrivalMailFixture()
    await mail.setFailLookup()
    try await IngestCoordinator(store: store, mail: mail, maximumConcurrentOperations: 1).sweep()
    let status = try await store.diagnosticsStatus()
    let attempts = await mail.events.filter { $0 == "arrival" }.count
    #expect(attempts > 0)
    #expect(status.retainedCount == attempts)
    #expect(status.recent.allSatisfy { $0.detail.operation == "resolveArrival" && $0.detail.code == -2700 })
}
