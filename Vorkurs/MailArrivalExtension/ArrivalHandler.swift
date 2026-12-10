import Foundation
import MailKit
import OSLog
import VorkursArrivalInbox

nonisolated final class ArrivalHandler: NSObject, MEMessageActionHandler {
    private let storageLock = NSLock()
    private var inbox: ArrivalInbox?
    private var retryAfter: TimeInterval = 0
    private let logger = Logger(subsystem: "dev.kalambet.apps.Vorkurs.MailArrivals", category: "capture")
    var requiredHeaders: [String] { ["message-id"] }

    func decideAction(for message: MEMessage, completionHandler: @escaping @Sendable (MEMessageActionDecision?) -> Void) {
        let started = ProcessInfo.processInfo.systemUptime
        defer {
            completionHandler(nil)
            let milliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
            logger.info("Arrival callback finished in \(milliseconds, privacy: .public) ms")
        }
        guard message.state == .received else { return }
        let recipients = message.allRecipientAddresses
        guard recipients.count <= 100 else {
            logger.error("Arrival recipient count exceeds supported bounds; reconciliation required")
            return
        }
        let ids = message.headers?.first { $0.key.lowercased() == "message-id" }?.value ?? []
        let envelope = ArrivalEnvelope(messageID: ids.count == 1 ? ids.first : nil,
            subject: message.subject, sender: message.fromAddress.rawString,
            recipients: recipients.map(\.rawString),
            sentAt: message.__dateSent, receivedAt: message.__dateReceived)
        do { try capture(envelope) }
        catch { logger.error("Arrival storage failed: \(error.localizedDescription, privacy: .public)") }
    }
    private func capture(_ envelope: ArrivalEnvelope) throws {
        guard storageLock.try() else { throw ArrivalInboxError.busy }
        defer { storageLock.unlock() }
        if inbox == nil {
            guard ProcessInfo.processInfo.systemUptime >= retryAfter else { throw ArrivalInboxError.unavailableGroup }
            do { inbox = try ArrivalInbox.sharedContainer() }
            catch {
                retryAfter = ProcessInfo.processInfo.systemUptime + 60
                throw error
            }
        }
        try inbox?.append(envelope)
    }
}
