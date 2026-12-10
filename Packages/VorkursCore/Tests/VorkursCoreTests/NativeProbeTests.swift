import Foundation
import Testing
@testable import VorkursCore

private actor ProbeMail: MailReading {
    var calls: [String] = []
    var empty = false
    var timeout = false
    func inventory() async throws -> [MailboxInfo] { Issue.record("Probe must not inventory Mail"); return [] }
    func metadata(mailbox: MailboxInfo, first: Int, count: Int) async throws -> (Int, [MailMetadata]) {
        calls.append("metadata:\(first):\(count)")
        if timeout { throw MailWorkerFailure.deadline }
        return (10, empty ? [] : [MailMetadata(localID: 42, rfcID: "id", subject: "Fixture", sender: "fixture@example.test", recipients: "", sentAt: 0, receivedAt: 0, isRead: true, isFlagged: false)])
    }
    func body(mailbox: MailboxInfo, id: Int64) async throws -> BodyResult {
        calls.append("body:\(id)")
        return BodyResult(body: MailBody(text: "", attachments: []), recipients: [], rfcID: "id", subject: "Fixture", sender: "fixture@example.test")
    }
    func configure(empty: Bool, timeout: Bool) { self.empty = empty; self.timeout = timeout }
}
@Test func nativeProbeReadsExactlyOneItemWithoutInventory() async throws {
    let mail = ProbeMail(), box = MailboxInfo(accountID: "fixture", path: ["Inbox"], count: 10)
    let result = try await NativeProbe.run(mail: mail, mailbox: box)
    #expect(result.metadataRead == 1); #expect(result.bodiesRead == 1)
    #expect(await mail.calls == ["metadata:1:1", "body:42"])
}
@Test(arguments: [true, false]) func nativeProbeDoesNotRetryEmptyOrTimedOutSample(_ empty: Bool) async throws {
    let mail = ProbeMail(), box = MailboxInfo(accountID: "fixture", path: ["Inbox"], count: 10)
    await mail.configure(empty: empty, timeout: !empty)
    await #expect(throws: (any Error).self) { try await NativeProbe.run(mail: mail, mailbox: box) }
    #expect(await mail.calls == ["metadata:1:1"])
}
