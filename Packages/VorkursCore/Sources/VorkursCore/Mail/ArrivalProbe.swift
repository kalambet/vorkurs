import Foundation
import VorkursArrivalInbox

public enum ArrivalResolution: Sendable {
    case confirmed(mailbox: MailboxInfo, metadata: MailMetadata)
    case notVisibleYet, ambiguous, unavailable
}
public protocol ArrivalReading: Sendable {
    func accounts() async throws -> [MailAccountInfo]
    func inboxes() async throws -> [MailboxInfo]
    func resolveArrival(_ hint: ArrivalEnvelope, in mailbox: MailboxInfo) async throws -> ArrivalResolution
}
enum ArrivalIdentity {
    static func messageID(_ value: String?) -> String? {
        guard var value else { return nil }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("<") && value.hasSuffix(">") { value.removeFirst(); value.removeLast() }
        guard !value.isEmpty, value.utf8.count <= 998, value.contains("@"),
              value.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              !value.contains("<"), !value.contains(">") else { return nil }
        return value
    }
    static func matches(_ hint: ArrivalEnvelope, _ record: MailMetadata) -> Bool {
        guard let id = messageID(hint.messageID), id == messageID(record.rfcID),
              hint.subject == record.subject, ArchiveStore.address(hint.sender) == ArchiveStore.address(record.sender) else { return false }
        if let sent = hint.sentAt, abs(sent.timeIntervalSince1970 - record.sentAt) > 1 { return false }
        if let received = hint.receivedAt, abs(received.timeIntervalSince1970 - record.receivedAt) > 1 { return false }
        return true
    }
}
public struct ArrivalProbeReport: Codable, Sendable {
    public var outcome: String
    public var inboxesIdentified: Int
    public var lookupOperations: Int
    public var totalWorkerOperations: Int
    public var confirmedMatches: Int
    public var elapsedSeconds: Double
    public var callbackAgeSeconds: Double
    public var bodyReads: Int = 0
}
public enum ArrivalProbe {
    public static func run(mail: any ArrivalReading, hint: ArrivalEnvelope) async throws -> ArrivalProbeReport {
        guard ArrivalIdentity.messageID(hint.messageID) != nil else {
            throw VorkursError.message("Arrival has no usable Message-ID; leave it for reconciliation.")
        }
        let started = Date()
        let boxes = try await mail.inboxes()
        guard !boxes.isEmpty else { throw VorkursError.message("Mail did not expose identifiable account inboxes; arrival check is inconclusive.") }
        let accounts = try await mail.accounts()
        let recipients = Set(hint.recipients.map(ArchiveStore.address))
        let preferred = Set(accounts.filter { !Set($0.addresses.map(ArchiveStore.address)).isDisjoint(with: recipients) }.map(\.id))
        let candidates = boxes.sorted {
            if preferred.contains($0.accountID) != preferred.contains($1.accountID) { return preferred.contains($0.accountID) }
            return $0.id < $1.id
        }.prefix(2)
        var matches = 0, lookups = 0, ambiguous = false
        for box in candidates {
            try Task.checkCancellation()
            lookups += 1
            switch try await mail.resolveArrival(hint, in: box) {
            case .confirmed: matches += 1
            case .ambiguous: ambiguous = true
            case .notVisibleYet, .unavailable: break
            }
        }
        return ArrivalProbeReport(outcome: ambiguous || matches > 1 ? "ambiguous" : (matches == 1 ? "confirmedWithinCheckedInboxes" : "notVisibleInCheckedInboxes"),
            inboxesIdentified: boxes.count, lookupOperations: lookups, totalWorkerOperations: lookups + 2, confirmedMatches: matches,
            elapsedSeconds: Date().timeIntervalSince(started), callbackAgeSeconds: started.timeIntervalSince(hint.observedAt))
    }
}
