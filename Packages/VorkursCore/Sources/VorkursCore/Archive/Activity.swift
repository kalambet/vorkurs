import Foundation

public struct ClientActivityEvent: Identifiable, Sendable {
    public let id: Int
    public let principal: String
    public let integration: IntegrationID
    public let action: String
    public let outcome: String
    public let occurredAt: Date
    public let elapsedMilliseconds: Int
}

extension ArchiveStore {
    public func recordDeniedRequest(principal: String, integration: IntegrationID) {
        recordClientActivity(principal: principal, integration: integration, action: "Access denied",
                             outcome: "Rejected", elapsedMilliseconds: 0)
    }

    func recordClientActivity(
        principal: String, integration: IntegrationID?, action: String, outcome: String,
        elapsedMilliseconds: Int, date: Date = .now
    ) {
        let now = date.timeIntervalSince1970
        do {
            try db.transaction {
                try db.run("""
                    INSERT INTO client_last_request(principal,occurred_at) VALUES(?,?)
                    ON CONFLICT(principal) DO UPDATE SET occurred_at=excluded.occurred_at
                    WHERE excluded.occurred_at > client_last_request.occurred_at
                    """, [.text(principal), .real(now)])
                if let integration {
                    try db.run("""
                        INSERT INTO client_activity(principal,integration,action,outcome,occurred_at,elapsed_ms)
                        VALUES(?,?,?,?,?,?)
                        """, [.text(principal), .text(integration.rawValue), .text(action), .text(outcome),
                              .real(now), .integer(Int64(elapsedMilliseconds))])
                }
                try db.run("DELETE FROM client_activity WHERE occurred_at < ?", [.real(now - 604_800)])
                try db.run("DELETE FROM client_activity WHERE id IN (SELECT id FROM client_activity ORDER BY id DESC LIMIT -1 OFFSET 1000)")
            }
            activityWriteWarning = nil
        } catch { activityWriteWarning = "Recent client activity could not be recorded." }
    }

    public func clientActivity(limit: Int = 100, since: Date = .now.addingTimeInterval(-604_800)) throws -> [ClientActivityEvent] {
        try db.run("""
            SELECT id,principal,integration,action,outcome,occurred_at,elapsed_ms
            FROM client_activity WHERE occurred_at >= ? ORDER BY id DESC LIMIT ?
            """, [.real(since.timeIntervalSince1970), .integer(Int64(min(1000, max(1, limit))))]).compactMap { row in
                guard let integration = IntegrationID(rawValue: row.text("integration")) else { return nil }
                return ClientActivityEvent(id: row.number("id"), principal: row.text("principal"),
                                           integration: integration, action: row.text("action"), outcome: row.text("outcome"),
                                           occurredAt: Date(timeIntervalSince1970: row.decimal("occurred_at")),
                                           elapsedMilliseconds: row.number("elapsed_ms"))
            }
    }

    public func clientLastRequests() throws -> [String: Date] {
        try db.run("SELECT principal,occurred_at FROM client_last_request").reduce(into: [:]) { requests, row in
            requests[row.text("principal")] = Date(timeIntervalSince1970: row.decimal("occurred_at"))
        }
    }

    public func clientActivityWarning() -> String? { activityWriteWarning }

    public func forgetClientLastRequest(_ principal: String) throws {
        try db.run("DELETE FROM client_last_request WHERE principal=?", [.text(principal)])
    }
}
