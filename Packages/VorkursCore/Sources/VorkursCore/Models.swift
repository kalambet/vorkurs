import Foundation

public enum VorkursError: Error, LocalizedError, Sendable {
    case message(String)
    public var errorDescription: String? { if case let .message(text) = self { text } else { nil } }
}

public struct MailboxInfo: Codable, Sendable, Identifiable {
    public var id: String
    public var accountID: String
    public var path: [String]
    public var count: Int
    public var excludedByDefault: Bool
    public init(accountID: String, path: [String], count: Int) {
        self.accountID = accountID; self.path = path; self.count = count
        self.id = ([accountID] + path).map { Data($0.utf8).base64EncodedString() }.joined(separator: "/")
        excludedByDefault = path.contains { ["trash", "junk", "spam", "deleted messages", "papierkorb", "unerwünscht"].contains($0.lowercased()) }
    }
}
public struct MailAttachmentInfo: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var mimeType: String
    public var approximateBytes: Int64?
    public var downloaded: Bool
}
public struct MailMetadata: Codable, Sendable {
    public var localID: Int64
    public var rfcID: String
    public var subject: String
    public var sender: String
    public var recipients: String
    public var sentAt: Double
    public var receivedAt: Double
    public var isRead: Bool
    public var isFlagged: Bool
    public var headers: String? = nil
    public var recipientAddresses: [String]? = nil
    public var messageBytes: Int64? = nil
    public var attachmentMetadata: [MailAttachmentInfo]? = nil
}
public struct MailBody: Codable, Sendable {
    public var text: String
    public var attachments: [String]
}
public struct MailAccountInfo: Codable, Sendable { public var id: String; public var name: String; public var addresses: [String] }
public struct MailComposition: Codable, Sendable, Equatable {
    public var accountID: String
    public var senderAddress: String?
    public var to: [String]
    public var cc: [String]
    public var bcc: [String]
    public var subject: String
    public var body: String
    public init(accountID: String, senderAddress: String? = nil, to: [String], cc: [String] = [], bcc: [String] = [], subject: String, body: String) {
        self.accountID = accountID; self.senderAddress = senderAddress; self.to = to; self.cc = cc; self.bcc = bcc; self.subject = subject; self.body = body
    }
    public func validate() throws {
        guard !accountID.isEmpty, !to.isEmpty, to.count + cc.count + bcc.count <= 100,
              subject.utf8.count <= 4096, body.utf8.count <= 500_000 else { throw VorkursError.message("Invalid message size, account or recipients.") }
        for address in to + cc + bcc + (senderAddress.map { [$0] } ?? []) {
            guard address.contains("@"), address.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil, address.utf8.count < 320 else { throw VorkursError.message("Invalid recipient address.") }
        }
        guard subject.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { throw VorkursError.message("Subject must be one line.") }
    }
}
public struct ArchiveStatus: Codable, Sendable {
    public var messages: Int
    public var cachedBodies: Int
    public var pendingBodies: Int
    public var unavailableBodies: Int
    public var mailboxes: Int
    public var observedMemberships: Int
    public var lastReconciledAt: Double?
    public var note: String
}
public struct SearchOptions: Codable, Sendable {
    public var query: String = ""
    public var accountID: String?
    public var mailboxID: String?
    public var sender: String?
    public var recipient: String?
    public var after: Double?
    public var before: Double?
    public var includeTrash: Bool = false
    public var currentlyInMailOnly: Bool = false
    public var limit: Int = 25
    public var cursor: String?
    public init() {}
}
public struct SearchHit: Codable, Sendable {
    public var id: String
    public var subject: String
    public var sender: String
    public var receivedAt: Double
    public var snippet: String
    public var bodyState: String
    public var sourceMissing: Bool
    public var mailboxID: String
}
public struct SearchPage: Codable, Sendable {
    public var hits: [SearchHit]
    public var nextCursor: String?
    public var coverage: ArchiveStatus
}
public struct CachedMessage: Codable, Sendable {
    public var id: String
    public var subject: String
    public var sender: String
    public var recipients: String
    public var body: String
    public var bodyState: String
    public var nextOffset: Int?
    public var attachmentNames: [String]
    public var attachmentMetadata: [MailAttachmentInfo]? = nil
    public var headers: String? = nil
    public var messageBytes: Int64? = nil
    public var sourceMissing: Bool
}
