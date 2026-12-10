import Foundation

public struct PreparedMessage: Codable, Sendable, Identifiable {
    public var id: String
    public var principal: String
    public var message: MailComposition
    public var state: String
    public var created: Double
    public var expiresAt: Date { Date(timeIntervalSince1970: created + 600) }
}
public struct OperationOutcome: Codable, Sendable {
    public var id: String
    public var state: String
    public var result: String?
    public var knownItemID: String?
}

extension ArchiveStore {
    public func prepareSend(_ message: MailComposition, principal: String, key: String) throws -> PreparedMessage {
        try message.validate(); try validateKey(key)
        let payload = try encoded(message)
        if let prior = try db.run("SELECT * FROM operations WHERE key=?", [.text(key)]).first {
            guard prior.text("principal") == principal, prior.text("payload") == payload, prior.text("kind") == "send" else { throw VorkursError.message("Operation key already used with different arguments") }
            return try prepared(prior)
        }
        try db.run("INSERT INTO operations(key,principal,kind,payload,status,created) VALUES(?,?,'send',?,'prepared',?)", [.text(key), .text(principal), .text(payload), .real(Date().timeIntervalSince1970)])
        return PreparedMessage(id: key, principal: principal, message: message, state: "prepared", created: Date().timeIntervalSince1970)
    }
    public func pendingSends() throws -> [PreparedMessage] {
        try db.run("SELECT * FROM operations WHERE kind='send' AND status='prepared' AND created>? ORDER BY created", [.real(Date().timeIntervalSince1970 - 600)]).map(prepared)
    }
    public func approveSend(id: String, now: Date = .now) throws {
        let timestamp = now.timeIntervalSince1970
        let recorded = try db.run("""
            UPDATE operations SET status='approved',approved=?
            WHERE key=? AND kind='send' AND status='prepared' AND created>? RETURNING key
            """, [.real(timestamp), .text(id), .real(timestamp - 600)])
        guard !recorded.isEmpty else {
            throw VorkursError.message("This send request has expired or is no longer waiting for approval.")
        }
    }
    public func denySend(id: String) throws { try db.run("UPDATE operations SET status='denied' WHERE key=? AND kind='send' AND status IN ('prepared','approved')", [.text(id)]) }
    public func claimSend(id: String, principal: String) throws -> MailComposition {
        try db.transaction {
            guard let row = try db.run("SELECT * FROM operations WHERE key=?", [.text(id)]).first, row.text("principal") == principal, row.text("kind") == "send" else { throw VorkursError.message("Unknown send operation") }
            guard row.text("status") == "approved", row.decimal("created") > Date().timeIntervalSince1970 - 600 else { throw VorkursError.message("Message must be approved in Vorkurs, within ten minutes; current state: \(row.text("status"))") }
            try db.run("UPDATE operations SET status='sending' WHERE key=?", [.text(id)])
            return try JSONDecoder().decode(MailComposition.self, from: Data(row.text("payload").utf8))
        }
    }
    public func claimOperation<T: Encodable>(key: String, principal: String, kind: String, payload: T) throws -> OperationOutcome? {
        try validateKey(key)
        let json = try encoded(payload)
        return try db.transaction {
            if let row = try db.run("SELECT * FROM operations WHERE key=?", [.text(key)]).first {
                guard row.text("principal") == principal, row.text("kind") == kind, row.text("payload") == json else { throw VorkursError.message("Operation key reused for different content") }
                return operationOutcome(key, row)
            }
            try db.run("INSERT INTO operations(key,principal,kind,payload,status,created) VALUES(?,?,?,?,'executing',?)", [.text(key), .text(principal), .text(kind), .text(json), .real(Date().timeIntervalSince1970)])
            return nil
        }
    }
    public func outcome(id: String, principal: String, kind: String? = nil) throws -> OperationOutcome {
        guard let row = try db.run("SELECT status,result,kind,known_item_id FROM operations WHERE key=? AND principal=?", [.text(id), .text(principal)]).first else { throw VorkursError.message("Unknown operation") }
        guard kind == nil || row.text("kind") == kind else { throw VorkursError.message("Operation kind does not match") }
        return operationOutcome(id, row)
    }
    func matchingOperation<T: Encodable>(key: String, principal: String, kind: String, payload: T) throws -> OperationOutcome? {
        try validateKey(key)
        let json = try encoded(payload)
        guard let row = try db.run("SELECT principal,kind,payload,status,result,known_item_id FROM operations WHERE key=?", [.text(key)]).first else { return nil }
        guard row.text("principal") == principal, row.text("kind") == kind, row.text("payload") == json else {
            throw VorkursError.message("Operation key reused for different content")
        }
        return operationOutcome(key, row)
    }

    func scopedOutcome(id: String, principal: String, grants: ClientGrants, enabled: Set<IntegrationID>) throws -> OperationOutcome {
        let unavailable = VorkursError.message("Unknown operation")
        guard let row = try db.run("SELECT status,result,kind,known_item_id FROM operations WHERE key=? AND principal=?", [.text(id), .text(principal)]).first else {
            throw unavailable
        }
        let kind = row.text("kind")
        let tool = kind == "draft" ? "mail_create_draft" : (kind == "send" ? "mail_send" : kind)
        guard case .integration(let integration, _) = ToolRequirement.forTool(tool),
              enabled.contains(integration), grants[integration].allowsRead else { throw unavailable }
        return operationOutcome(id, row)
    }

    private func operationOutcome(_ id: String, _ row: [String: SQLValue]) -> OperationOutcome {
        let knownID = row.text("known_item_id")
        return OperationOutcome(id: id, state: row.text("status"), result: row.text("result"),
                                knownItemID: knownID.isEmpty ? nil : knownID)
    }

    func recordKnownItem(_ itemID: String, for operationID: String) throws {
        try db.run("UPDATE operations SET known_item_id=? WHERE key=? AND status='executing'",
                   [.text(itemID), .text(operationID)])
    }

    func rejectOperation(id: String, reason: String) throws {
        try db.run("UPDATE operations SET status='rejected',result=? WHERE key=? AND status='executing'", [.text(reason), .text(id)])
    }
    public func completeOperation(id: String, result: String, uncertain: Bool = false) throws {
        try db.run("UPDATE operations SET status=?,result=? WHERE key=? AND status IN ('sending','executing')", [.text(uncertain ? "uncertain":"completed"), .text(result), .text(id)])
    }
    public func recoverOperations() throws {
        try db.run("UPDATE operations SET status='uncertain',result='App stopped before outcome was recorded; do not retry automatically.' WHERE status IN ('sending','executing')")
    }
    private func prepared(_ row: [String: SQLValue]) throws -> PreparedMessage {
        PreparedMessage(id: row.text("key"), principal: row.text("principal"), message: try JSONDecoder().decode(MailComposition.self, from: Data(row.text("payload").utf8)), state: row.text("status"), created: row.decimal("created"))
    }
    private func validateKey(_ key: String) throws {
        guard key.count >= 16, key.count <= 100, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { throw VorkursError.message("Use a unique operation key (16–100 letters, digits or hyphens)") }
    }
    private func encoded<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
