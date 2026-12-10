import Foundation

public struct NativeProbeReport: Codable, Sendable {
    public var metadataRead: Int
    public var bodiesRead: Int
    public var metadataSeconds: Double
    public var bodySeconds: Double
}
public enum NativeProbe {
    public static func run(mail: any MailReading, mailbox: MailboxInfo,
                           progress: @Sendable (String) -> Void = { _ in }) async throws -> NativeProbeReport {
        try Task.checkCancellation()
        progress("Metadata")
        let start = Date()
        let (_, records) = try await mail.metadata(mailbox: mailbox, first: 1, count: 1)
        guard records.count == 1, let record = records.first else {
            throw VorkursError.message("No single message sample was available. Mail access check is inconclusive.")
        }
        let metadataEnd = Date()
        try Task.checkCancellation()
        progress("Body")
        let result = try await mail.body(mailbox: mailbox, id: record.localID)
        guard result.rfcID == record.rfcID, result.subject == record.subject, result.sender == record.sender else {
            throw VorkursError.message("Sample message changed during the check. Please try again later.")
        }
        progress("Complete")
        return NativeProbeReport(metadataRead: 1, bodiesRead: 1, metadataSeconds: metadataEnd.timeIntervalSince(start), bodySeconds: Date().timeIntervalSince(metadataEnd))
    }
}
