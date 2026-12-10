import Foundation

public struct ArrivalEnvelope: Codable, Sendable, Equatable {
    public let version: Int
    public let receiptID: UUID
    public let observedAt: Date
    public let messageID: String?
    public let subject: String
    public let sender: String
    public let recipients: [String]
    public let sentAt: Date?
    public let receivedAt: Date?

    public init(messageID: String?, subject: String, sender: String, recipients: [String],
                sentAt: Date?, receivedAt: Date?, observedAt: Date = Date(), receiptID: UUID = UUID()) {
        self.version = 1; self.receiptID = receiptID; self.observedAt = observedAt
        self.messageID = messageID; self.subject = subject; self.sender = sender
        self.recipients = recipients; self.sentAt = sentAt; self.receivedAt = receivedAt
    }
    public func encoded() throws -> Data {
        guard version == 1, recipients.count <= 100,
              subject.utf8.count <= 4096, sender.utf8.count <= 1024,
              (messageID?.utf8.count ?? 0) <= 1024,
              recipients.allSatisfy({ $0.utf8.count <= 1024 }),
              observedAt.timeIntervalSince1970.isFinite,
              sentAt?.timeIntervalSince1970.isFinite != false,
              receivedAt?.timeIntervalSince1970.isFinite != false else { throw ArrivalInboxError.invalidEnvelope }
        let data = try JSONEncoder().encode(self)
        guard data.count <= 16_384 else { throw ArrivalInboxError.invalidEnvelope }
        return data
    }
}

public enum ArrivalInboxError: Error, LocalizedError {
    case unavailableGroup, database(Int32), invalidEnvelope, capacity, busy, newerSchema
    public var errorDescription: String? {
        switch self {
        case .unavailableGroup: "Mail arrival shared storage is unavailable."
        case .database(let code): "Mail arrival storage error (SQLite \(code))."
        case .invalidEnvelope: "Mail arrival metadata exceeds supported bounds."
        case .capacity: "Mail arrival inbox is full; reconciliation is required."
        case .busy: "Mail arrival inbox is busy; reconciliation is required."
        case .newerSchema: "Mail arrival inbox requires a newer app version."
        }
    }
}

public struct ArrivalInboxStatus: Codable, Sendable {
    public let instanceID: String
    public let pending: Int
    public let lastCallback: Double?
    /// Lower bound: repeated callback failures coalesce until reconciliation.
    public let rejected: Int
    public let reconciliationRequired: Bool
}
public struct ArrivalReceipt: Sendable {
    public let sequence: Int64
    public let envelope: ArrivalEnvelope
}
