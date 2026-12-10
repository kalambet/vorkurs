import Foundation

struct IndexingDiagnostic: Codable, Sendable {
    var version = 1
    var occurredAt = Date().timeIntervalSince1970
    var operation: String
    var category = "failure"
    var code: Int?
    var message: String
    var worker: WorkerFailureContext?
    var mailboxID: String?
    var accountID: String?
    var mailboxPath: [String]?
    var offset: Int?
    var requestedCount: Int?
    var pass: Int?
    var expectedCount: Int?
    var observedCount: Int?
    var localMessageID: Int64?
    var outcome: String
    var truncated = false

    init(operation: String, error: any Error, mailbox: MailboxInfo? = nil, outcome: String) {
        self.operation = operation
        message = diagnosticText(error.localizedDescription)
        worker = (error as? MailWorkerFailure)?.context
        code = (error as? MailWorkerFailure)?.numericCode
        occurredAt = worker?.occurredAt ?? Date().timeIntervalSince1970
        mailboxID = mailbox?.id; accountID = mailbox?.accountID; mailboxPath = mailbox?.path
        self.outcome = outcome
        if let failure = error as? MailWorkerFailure {
            category = failure.isNotStarted ? "notStarted" : failure.isTimeout ? "timeout" : "worker"
        }
    }

    mutating func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let original = try encoder.encode(self)
        operation = diagnosticText(operation); message = diagnosticText(message)
        mailboxID = mailboxID.map { diagnosticText($0) }; accountID = accountID.map { diagnosticText($0) }
        mailboxPath = mailboxPath.map { Array($0.prefix(32)).map { diagnosticText($0, limit: 256) } }
        if var detail = worker?.detail {
            detail.message = detail.message.map { diagnosticText($0) }
            detail.briefMessage = detail.briefMessage.map { diagnosticText($0) }
            detail.domain = detail.domain.map { diagnosticText($0) }
            detail.stage = diagnosticText(detail.stage)
            worker?.detail = detail
        }
        truncated = original != (try encoder.encode(self))
        var data = try encoder.encode(self)
        if data.count > 16_384 {
            truncated = true
            message = diagnosticText(message, limit: 256)
            worker?.detail?.message = "[truncated: event size limit]"
            worker?.detail?.briefMessage = nil
            worker?.detail?.domain = nil
            mailboxPath = nil
            mailboxID = mailboxID.map { diagnosticText($0, limit: 256) }
            accountID = accountID.map { diagnosticText($0, limit: 256) }
            data = try encoder.encode(self)
        }
        guard data.count <= 16_384 else { throw VorkursError.message("Diagnostic exceeds event size limit") }
        return String(decoding: data, as: UTF8.self)
    }
}

public struct DiagnosticsStatus: Encodable, Sendable {
    struct Event: Encodable, Sendable {
        var id: Int
        var occurredAt: String
        var detail: IndexingDiagnostic
    }
    struct CurrentError: Encodable, Sendable {
        var mailboxID: String
        var accountID: String
        var path: [String]
        var error: String
        var roundState: String
        var occurredAt: String?
        var timeStatus: String
    }
    var recent: [Event]
    var retainedCount: Int
    var retentionLimit = 1000
    var recentLimit = 10
    var currentErrors: [CurrentError]
    var currentErrorCount: Int
    var currentErrorLimit = 20
    var writeWarning: String?
    var droppedEvents: Int
}

extension ArchiveStore {
    static let diagnosticsSchema = """
    CREATE TABLE indexing_diagnostics(id INTEGER PRIMARY KEY AUTOINCREMENT,occurred_at REAL NOT NULL,mailbox_id TEXT,operation TEXT NOT NULL,detail TEXT NOT NULL);
    CREATE INDEX indexing_diagnostics_mailbox ON indexing_diagnostics(mailbox_id,id);
    PRAGMA user_version=5;
    """

    /// Separate best-effort transaction: diagnostics never replace an indexing result.
    func recordDiagnostic(_ event: IndexingDiagnostic) {
        do {
            try diagnosticsWriteHook?()
            var bounded = event
            let json = try bounded.encoded()
            try db.transaction {
                try db.run("INSERT INTO indexing_diagnostics(occurred_at,mailbox_id,operation,detail) VALUES(?,?,?,?)",
                    [.real(bounded.occurredAt), bounded.mailboxID.map(SQLValue.text) ?? .null, .text(bounded.operation), .text(json)])
                try db.exec("DELETE FROM indexing_diagnostics WHERE id NOT IN (SELECT id FROM indexing_diagnostics ORDER BY id DESC LIMIT 1000)")
            }
            diagnosticsWriteWarning = nil
        } catch {
            diagnosticsDroppedEvents += 1
            diagnosticsWriteWarning = diagnosticText(error.localizedDescription)
        }
    }

    public func diagnosticsStatus() throws -> DiagnosticsStatus {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let recent = try db.run("SELECT id,occurred_at,detail FROM indexing_diagnostics ORDER BY id DESC LIMIT 10").map { row in
            DiagnosticsStatus.Event(id: row.number("id"), occurredAt: formatter.string(from: Date(timeIntervalSince1970: row.decimal("occurred_at"))),
                detail: try JSONDecoder().decode(IndexingDiagnostic.self, from: Data(row.text("detail").utf8)))
        }
        let current = try db.run("SELECT m.id,m.data,m.error,s.state FROM mailboxes m LEFT JOIN sync_mailboxes s ON s.mailbox_id=m.id WHERE m.error IS NOT NULL ORDER BY m.id LIMIT 20").map { row in
            let box = try JSONDecoder().decode(MailboxInfo.self, from: Data(row.text("data").utf8))
            // Old mailbox strings have no reliable time association; history is separate.
            return DiagnosticsStatus.CurrentError(mailboxID: box.id, accountID: box.accountID, path: box.path,
                error: diagnosticText(row.text("error")), roundState: row.text("state"), occurredAt: nil, timeStatus: "unknown; consult timestamped history")
        }
        return DiagnosticsStatus(recent: recent,
            retainedCount: try db.run("SELECT count(*) AS n FROM indexing_diagnostics").first?.number("n") ?? 0,
            currentErrors: current, currentErrorCount: try db.run("SELECT count(*) AS n FROM mailboxes WHERE error IS NOT NULL").first?.number("n") ?? 0,
            writeWarning: diagnosticsWriteWarning, droppedEvents: diagnosticsDroppedEvents)
    }
}
