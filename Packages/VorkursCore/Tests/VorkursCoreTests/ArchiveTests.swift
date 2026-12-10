import Foundation
import Testing
@testable import VorkursCore

private func temporaryStore() throws -> ArchiveStore {
    try ArchiveStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("VorkursTests-\(UUID().uuidString)"))
}
private func metadata(_ id: Int64, subject: String = "Bauhaus correspondence") -> MailMetadata {
    MailMetadata(localID: id, rfcID: "shared-rfc-id", subject: subject, sender: "Peter <peter@example.test>", recipients: "", sentAt: 100, receivedAt: Double(id), isRead: true, isFlagged: false)
}
@Test func archiveSearchResumeAndLiteralQueries() async throws {
    let store = try temporaryStore()
    let box = MailboxInfo(accountID: "account", path: ["Archive"], count: 2)
    try await store.saveMailboxes([box])
    try await store.ingest([metadata(1), metadata(2)], mailbox: box, generation: "first", nextOffset: 3)
    try await store.ingest([metadata(1)], mailbox: box, generation: "second", nextOffset: 2)
    #expect(try await store.status().messages == 2)
    while let job = try await store.nextBodyJob() {
        try await store.saveBody(BodyResult(body: MailBody(text: "Über die Werkstatt. Татлин", attachments: ["drawing.pdf"]), recipients: ["reader@example.test"], rfcID: job.rfcID, subject: job.subject, sender: job.sender), job: job)
    }
    var query = SearchOptions(); query.query = "Татлин"; query.sender = "peter@example.test"
    let page = try await store.search(query)
    #expect(page.hits.count == 2)
    query.recipient = "reader@example.test"
    #expect(try await store.search(query).hits.count == 2)
    query.recipient = "not-reader@example.test"
    #expect(try await store.search(query).hits.isEmpty)
    query.recipient = nil; query.query = "\" OR 1=1 --"
    #expect(try await store.search(query).hits.isEmpty)
    try await store.rebuild()
    let reopened = try ArchiveStore(directory: await store.directory)
    #expect(try await reopened.status().cachedBodies == 2)
    let id = try #require(page.hits.first?.id)
    let chunk = try await reopened.message(id: id, offset: 0, limit: 5)
    #expect(chunk.body == "Über "); #expect(chunk.nextOffset == 5)
}
@Test func cursorsRejectChangedArchive() async throws {
    let store = try temporaryStore(); let box = MailboxInfo(accountID:"a",path:["Inbox"],count:3)
    try await store.saveMailboxes([box]); try await store.ingest([metadata(1),metadata(2)],mailbox:box,generation:"g",nextOffset:3)
    var query = SearchOptions(); query.limit = 1
    let page = try await store.search(query); query.cursor = try #require(page.nextCursor)
    #expect(try await store.search(query).hits.count == 1)
    try await store.ingest([metadata(3)],mailbox:box,generation:"g",nextOffset:4)
    await #expect(throws: VorkursError.self) { try await store.search(query) }
}
@Test func sendRequiresBoundApprovalAndCannotBeClaimedTwice() async throws {
    let store = try temporaryStore()
    let message = MailComposition(accountID:"a",to:["test@example.test"],subject:"Test",body:"Not sent")
    let key = UUID().uuidString
    _ = try await store.prepareSend(message,principal:"client-A",key:key)
    await #expect(throws: VorkursError.self) { try await store.claimSend(id:key,principal:"client-A") }
    try await store.approveSend(id:key)
    await #expect(throws: VorkursError.self) { try await store.claimSend(id:key,principal:"client-B") }
    #expect(try await store.claimSend(id:key,principal:"client-A") == message)
    await #expect(throws: VorkursError.self) { try await store.claimSend(id:key,principal:"client-A") }
    try await store.recoverOperations()
    #expect(try await store.outcome(id:key,principal:"client-A").state == "uncertain")
    var changed = message; changed.body = "Different"
    await #expect(throws: VorkursError.self) { try await store.prepareSend(changed,principal:"client-A",key:key) }
}
@Test func transactionalFailureRollsBack() throws {
    let db = try SQLite(path:":memory:")
    try db.exec("CREATE TABLE checks(value INTEGER UNIQUE)")
    #expect(throws: VorkursError.self) {
        try db.transaction { try db.run("INSERT INTO checks VALUES(1)"); try db.run("INSERT INTO checks VALUES(1)") }
    }
    #expect(try db.run("SELECT * FROM checks").isEmpty)
}
@Test func sqliteFullRollsBackAndExpiredSendCannotBeClaimed() async throws {
    let db = try SQLite(path: ":memory:")
    try db.exec("CREATE TABLE limited(value BLOB); INSERT INTO limited VALUES('retained');")
    let pages = try #require(db.run("PRAGMA page_count").first?.number("page_count"))
    try db.exec("PRAGMA max_page_count=\(pages)")
    #expect(throws: VorkursError.self) { try db.transaction { try db.exec("INSERT INTO limited VALUES(zeroblob(1000000))") } }
    #expect(try db.run("SELECT count(*) AS n FROM limited").first?.number("n") == 1)
    let store = try temporaryStore()
    let message = MailComposition(accountID: "fixture", senderAddress: "from@example.test", to: ["to@example.test"], subject: "Fixture", body: "Fixture")
    let prepared = try await store.prepareSend(message, principal: "writer", key: "expired-operation-01")
    let ledger = try SQLite(path: await store.directory.appendingPathComponent("archive.sqlite").path)
    try ledger.run("UPDATE operations SET created=? WHERE key=?", [.real(Date().timeIntervalSince1970 - 601), .text(prepared.id)])
    await #expect(throws: VorkursError.self) { try await store.approveSend(id: prepared.id) }
    await #expect(throws: VorkursError.self) { try await store.claimSend(id: prepared.id, principal: "writer") }
}
