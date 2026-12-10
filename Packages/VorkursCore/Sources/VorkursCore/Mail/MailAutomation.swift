import Foundation
import VorkursArrivalInbox

public struct BodyResult: Sendable {
    public var body: MailBody
    public var recipients: [String]
    public var rfcID: String
    public var subject: String
    public var sender: String
}
public enum MailPresence: Sendable { case present, absent, unknown }
public protocol MailReading: Sendable {
    func accounts() async throws -> [MailAccountInfo]
    func presence(job: ArchiveStore.BodyJob) async throws -> MailPresence
    func inventory() async throws -> [MailboxInfo]
    func metadata(mailbox: MailboxInfo, first: Int, count: Int) async throws -> (Int, [MailMetadata])
    func body(mailbox: MailboxInfo, id: Int64) async throws -> BodyResult
}
public extension MailReading {
    func accounts() async throws -> [MailAccountInfo] { [] }
    func presence(job: ArchiveStore.BodyJob) async throws -> MailPresence { .unknown }
}
public protocol MailWriting: MailReading { func compose(_ message: MailComposition, send: Bool) async throws -> Int }
public final class MailAutomation: Sendable, MailWriting, ArrivalReading {
    private let client: MailWorkerClient
    public init(maximumConcurrentOperations: Int = 2) {
        var policy = MailAutomationPolicy()
        policy.maximumConcurrentOperations = min(2, max(1, maximumConcurrentOperations))
        client = MailWorkerClient(policy: policy)
    }
    private func call<T: Sendable>(_ name: String, parameters: [MailArgument] = [], decode: @escaping @Sendable (MailValue) throws -> T) async throws -> T {
        try Task.checkCancellation()
        return try decode(await client.call(MailRequest(name: name, parameters: parameters)))
    }
    public func accounts() async throws -> [MailAccountInfo] {
        try await call("listAccounts") { result in
            try result.items().map { row in MailAccountInfo(id: try row.item(1).text(), name: try row.item(2).text(), addresses: try row.item(3).items().map { try $0.text() }) }
        }
    }
    public func ping() async throws -> Int { try await call("ping") { Int($0.int32Value) } }
    public func inventory() async throws -> [MailboxInfo] {
        try await call("inventory") { result in
            try result.items().map { row in
                MailboxInfo(accountID: try row.item(1).text(), path: try row.item(2).items().map { try $0.text() }, count: Int(try row.item(3).int32Value))
            }
        }
    }
    public func count(mailbox: MailboxInfo) async throws -> Int {
        try await call("mailboxCount", parameters: [.text(mailbox.accountID), .strings(mailbox.path)]) { Int($0.int32Value) }
    }
    public func metadata(mailbox: MailboxInfo, first: Int, count: Int) async throws -> (Int, [MailMetadata]) {
        try await call("metadataBatch", parameters: [.text(mailbox.accountID), .strings(mailbox.path), .integer(first), .integer(min(100, max(1, count)))]) { result in
            let total = Int(try result.item(1).int32Value)
            let records = try result.item(2).items().map { row in
                try Self.decodeMetadata(row)
            }
            return (total, records)
        }
    }

    private static func decodeMetadata(_ row: MailValue) throws -> MailMetadata {
        var record = MailMetadata(localID: Int64(try row.item(1).int32Value), rfcID: try row.item(2).stringValue ?? "", subject: try row.item(3).stringValue ?? "", sender: try row.item(4).stringValue ?? "", recipients: "", sentAt: try row.item(5).dateValue?.timeIntervalSince1970 ?? 0, receivedAt: try row.item(6).dateValue?.timeIntervalSince1970 ?? 0, isRead: try row.item(7).booleanValue, isFlagged: try row.item(8).booleanValue)
        record.headers = try row.item(9).text()
        record.recipientAddresses = try row.item(10).items().map { try $0.text() }
        let size = Int64(try row.item(11).int32Value)
        record.messageBytes = size >= 0 ? size : nil
        if try row.item(13).booleanValue {
            record.attachmentMetadata = try row.item(12).items().map { attachment in
                let bytes = Int64(try attachment.item(4).int32Value)
                return MailAttachmentInfo(id: try attachment.item(1).text(), name: try attachment.item(2).text(),
                          mimeType: try attachment.item(3).text(), approximateBytes: bytes >= 0 ? bytes : nil,
                          downloaded: try attachment.item(5).booleanValue)
            }
        }
        return record
    }
    public func inboxes() async throws -> [MailboxInfo] {
        try await call("listInboxes") { result in
            try result.items().map { row in
                MailboxInfo(accountID: try row.item(1).text(), path: try row.item(2).items().map { try $0.text() }, count: 0)
            }
        }
    }
    public func resolveArrival(_ hint: ArrivalEnvelope, in mailbox: MailboxInfo) async throws -> ArrivalResolution {
        guard let messageID = ArrivalIdentity.messageID(hint.messageID) else { return .unavailable }
        return try await call("resolveArrival", parameters: [.text(mailbox.accountID), .strings(mailbox.path), .text(messageID)]) { result in
            switch try result.item(1).text() {
            case "notVisibleYet": return .notVisibleYet
            case "ambiguous": return .ambiguous
            case "confirmed":
                let record = try Self.decodeMetadata(result.item(2))
                guard ArrivalIdentity.matches(hint, record) else { return .ambiguous }
                return .confirmed(mailbox: mailbox, metadata: record)
            default: throw VorkursError.message("Unknown arrival lookup result")
            }
        }
    }
    public func body(mailbox: MailboxInfo, id: Int64) async throws -> BodyResult {
        guard let localID = Int(exactly: id), Int32(exactly: localID) != nil else { throw VorkursError.message("Message locator outside supported range") }
        return try await call("readBody", parameters: [.text(mailbox.accountID), .strings(mailbox.path), .integer(localID)]) { result in
            BodyResult(body: MailBody(text: try result.item(1).text(), attachments: try result.item(2).items().map { try $0.text() }), recipients: try result.item(3).items().map { try $0.text() }, rfcID: try result.item(4).stringValue ?? "", subject: try result.item(5).stringValue ?? "", sender: try result.item(6).stringValue ?? "")
        }
    }
    public func presence(job: ArchiveStore.BodyJob) async throws -> MailPresence {
        guard Int32(exactly: job.localID) != nil else { return .unknown }
        return try await call("locateMessage", parameters: [.text(job.mailbox.accountID), .strings(job.mailbox.path), .integer(Int(job.localID))]) { result in
            guard try result.item(1).booleanValue else { return .absent }
            let rfc = try result.item(2).text()
            if rfc == job.rfcID, try result.item(3).text() == job.subject, try result.item(4).text() == job.sender { return .present }
            return !rfc.isEmpty && !job.rfcID.isEmpty && rfc != job.rfcID ? .absent : .unknown
        }
    }
    public func compose(_ message: MailComposition, send: Bool) async throws -> Int {
        try message.validate()
        guard let sender = message.senderAddress, !sender.isEmpty else { throw VorkursError.message("An explicit sender address is required") }
        return try await call("compose", parameters: [.text(message.accountID), .text(sender), .strings(message.to), .strings(message.cc), .strings(message.bcc), .text(message.subject), .text(message.body), .boolean(send)]) { Int($0.int32Value) }
    }
}
