import Foundation
import Testing
import VorkursArrivalInbox
@testable import VorkursCore

private func arrivalHint(_ id: String = "<fixture@example.test>") -> ArrivalEnvelope {
    ArrivalEnvelope(messageID: id, subject: "Arrival", sender: "Sender <s@example.test>", recipients: ["target@example.test"], sentAt: nil, receivedAt: nil)
}
private actor ArrivalFixture: ArrivalReading {
    var calls: [String] = []
    func accounts() async throws -> [MailAccountInfo] {
        calls.append("accounts")
        return [MailAccountInfo(id: "third", name: "Fixture", addresses: ["target@example.test"])]
    }
    func inboxes() async throws -> [MailboxInfo] {
        calls.append("inboxes")
        return ["first", "second", "third"].map { MailboxInfo(accountID: $0, path: ["Inbox"], count: 0) }
    }
    func resolveArrival(_ hint: ArrivalEnvelope, in mailbox: MailboxInfo) async throws -> ArrivalResolution {
        calls.append(mailbox.accountID); return .notVisibleYet
    }
}
@Test func arrivalProbeOnlyUsesTwoScopedLookupsAndNoBodyAPI() async throws {
    let fixture = ArrivalFixture()
    let report = try await ArrivalProbe.run(mail: fixture, hint: arrivalHint())
    #expect(report.lookupOperations == 2)
    #expect(report.totalWorkerOperations == 4)
    #expect(report.bodyReads == 0)
    #expect(report.outcome == "notVisibleInCheckedInboxes")
    let calls = await fixture.calls
    #expect(calls.prefix(3) == ["inboxes", "accounts", "third"])
    #expect(calls.count == 4)
}
@Test func malformedArrivalDoesNotQueryMail() async throws {
    let fixture = ArrivalFixture()
    await #expect(throws: VorkursError.self) { try await ArrivalProbe.run(mail: fixture, hint: arrivalHint("bad\nmessage-id")) }
    #expect(await fixture.calls.isEmpty)
}
@Test func arrivalIdentityRequiresMetadataAgreement() {
    let hint = arrivalHint()
    var record = MailMetadata(localID: 1, rfcID: "fixture@example.test", subject: "Arrival", sender: "s@example.test", recipients: "", sentAt: 0, receivedAt: 0, isRead: false, isFlagged: false)
    #expect(ArrivalIdentity.matches(hint, record))
    record.subject = "Different"
    #expect(!ArrivalIdentity.matches(hint, record))
    record.subject = "Arrival"; record.rfcID = "other@example.test"
    #expect(!ArrivalIdentity.matches(hint, record))
}
