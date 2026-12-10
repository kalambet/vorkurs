import CryptoKit
import Foundation

public struct NativeAppAutomation: Sendable {
    private let notes = AutomationWorkerClient()
    private let things = AutomationWorkerClient()

    public init() {}

    public func check(_ integration: IntegrationID) async throws {
        let target: AutomationTarget
        switch integration {
        case .notes: target = .notes
        case .things: target = .things
        default: throw VorkursError.message("This integration does not use the automation helper.")
        }
        _ = try await request(target, "readiness")
    }

    struct Item: Codable, Sendable {
        let id: String
        let title: String
        var kind: String?
        var folderID: String?
        var defaultFolderID: String?
        var passwordProtected: Bool?
        var shared: Bool?
        var status: String?
    }

    struct Inventory: Encodable, Sendable {
        let items: [Item]
        let truncated: Bool
    }

    struct SearchPage: Encodable, Sendable {
        let items: [Item]
        let candidateCount: Int
        let scannedCount: Int
        let matchedCount: Int
        let omittedProtectedBodies: Int?
        let incomplete: Bool
    }

    struct Note: Encodable, Sendable {
        let item: Item
        let text: String?
        let nextOffset: Int?
        let version: String
        let attachments: [Item]?
        let attachmentsTruncated: Bool
        let appendAndReplaceAvailable = false
    }

    struct ThingsItem: Encodable, Sendable {
        let id: String
        let kind: String
        let title: String
        let notes: String
        let status: String
        let tags: String
        let startDate: String?
        let deadline: String?
        let url: URL?
        let version: String
        let projectID: String?
        let areaID: String?
        let inInbox: Bool
    }

    func accounts() async throws -> Inventory {
        let rows = try await request(.notes, "listaccounts")
        return Inventory(items: try Self.group(rows, width: 3).map {
            Item(id: $0[0], title: $0[1], defaultFolderID: $0[2])
        }, truncated: rows.count >= 300)
    }

    func folders(accountID: String, parentID: String?) async throws -> Inventory {
        let rows = try await request(.notes, "listfolders", [accountID, parentID ?? ""])
        guard let total = rows.first.flatMap(Int.init) else { throw AutomationFailure.transport }
        let items = try Self.group(Array(rows.dropFirst()), width: 3).map {
            Item(id: $0[0], title: $0[1], shared: $0[2] == "true")
        }
        return Inventory(items: items, truncated: total > items.count)
    }

    func searchNotes(accountID: String, folderID: String?, query: String, limit: Int) async throws -> SearchPage {
        try Self.validateSearch(query, limit: limit)
        let rows = try await request(.notes, "searchnotes", [accountID, folderID ?? "", query, String(limit)])
        guard rows.count >= 4, let total = Int(rows[0]), let scanned = Int(rows[1]),
              let hits = Int(rows[2]), let protected = Int(rows[3]) else { throw AutomationFailure.transport }
        let items = try Self.group(Array(rows.dropFirst(4)), width: 5).map(Self.noteMetadata)
        return SearchPage(items: items, candidateCount: total, scannedCount: scanned, matchedCount: hits,
                          omittedProtectedBodies: protected, incomplete: total > scanned || protected > 0 || hits > items.count)
    }

    func note(accountID: String, id: String, offset: Int, limit: Int, version: String?) async throws -> Note {
        guard offset >= 0, (1...64_000).contains(limit), offset == 0 || version != nil else {
            throw VorkursError.message("Use a nonnegative offset, a limit between 1 and 64,000, and a version for later pages.")
        }
        let rows = try await request(.notes, "getnote", [accountID, id])
        guard rows.count >= 6, rows[0] == id else { throw AutomationFailure.transport }
        let metadata = Self.noteMetadata(Array(rows.prefix(5)))
        let currentVersion = try Self.version(Array(rows.prefix(8)))
        guard version == nil || version == currentVersion else {
            throw VorkursError.message("The note changed. Fetch its first page again.")
        }
        if metadata.passwordProtected == true {
            return Note(item: metadata, text: nil, nextOffset: nil, version: currentVersion,
                        attachments: nil, attachmentsTruncated: false)
        }
        guard rows.count >= 9, let attachmentCount = Int(rows[8]) else { throw AutomationFailure.transport }
        let attachments = try Self.group(Array(rows.dropFirst(9)), width: 2).map { Item(id: $0[0], title: $0[1]) }
        let remaining = rows[6].dropFirst(offset)
        let page = String(remaining.prefix(limit))
        return Note(item: metadata, text: page, nextOffset: remaining.count > limit ? offset + limit : nil,
                    version: currentVersion, attachments: attachments, attachmentsTruncated: attachmentCount > attachments.count)
    }

    func verifyCreatedNote(accountID: String, folderID: String, id: String, title: String, text: String) async throws {
        let rows = try await request(.notes, "getnote", [accountID, id])
        guard rows.count >= 9, rows[0] == id, rows[1] == folderID, rows[2] == title,
              rows[3] == "false", rows[4] == "false" else { throw AutomationFailure.transport }
        let expected = title + "\n" + Self.normalizedNewlines(text)
        let actual = Self.normalizedNewlines(rows[6])
        guard actual == expected || actual == expected + "\n" || (text.isEmpty && actual == title) else {
            throw AutomationFailure.transport
        }
    }

    func containers() async throws -> Inventory {
        let rows = try await request(.things, "listcontainers")
        let items = try Self.group(rows, width: 3).map { Item(id: $0[0], title: $0[1], kind: $0[2]) }
        return Inventory(items: items, truncated: items.count >= 100)
    }

    func tags() async throws -> Inventory {
        let rows = try await request(.things, "listtags")
        return Inventory(items: try Self.group(rows, width: 2).map { Item(id: $0[0], title: $0[1]) },
                         truncated: rows.count >= 200)
    }

    func searchThings(scopeID: String, kind: String, query: String, state: String, limit: Int) async throws -> SearchPage {
        try Self.validateSearch(query, limit: limit)
        guard ["list", "project", "area"].contains(kind), ["open", "completed", "canceled", "all"].contains(state) else {
            throw VorkursError.message("Choose a supported Things container and task state.")
        }
        let rows = try await request(.things, "searchitems", [scopeID, kind, query, state, String(limit)])
        guard rows.count >= 3, let total = Int(rows[0]), let scanned = Int(rows[1]), let hits = Int(rows[2]) else {
            throw AutomationFailure.transport
        }
        let items = try Self.group(Array(rows.dropFirst(3)), width: 4).map {
            Item(id: $0[0], title: $0[1], kind: $0[3], status: $0[2])
        }
        return SearchPage(items: items, candidateCount: total, scannedCount: scanned,
                          matchedCount: hits, omittedProtectedBodies: nil, incomplete: total > scanned || hits > items.count)
    }

    func thingsItem(id: String, kind: String) async throws -> ThingsItem {
        guard ["task", "project"].contains(kind) else { throw VorkursError.message("Choose task or project.") }
        let values = try await request(.things, "getitem", [id, kind])
        guard values.count == 11, values[0] == id else { throw AutomationFailure.transport }
        var link = URLComponents()
        link.scheme = "things"
        link.host = "show"
        link.queryItems = [URLQueryItem(name: "id", value: id)]
        return ThingsItem(id: id, kind: kind, title: values[1], notes: values[2], status: values[3],
                          tags: values[4], startDate: values[5].isEmpty ? nil : values[5],
                          deadline: values[6].isEmpty ? nil : values[6], url: link.url,
                          version: try Self.version(values), projectID: values[8].isEmpty ? nil : values[8],
                          areaID: values[9].isEmpty ? nil : values[9], inInbox: values[10] == "true")
    }

    func create(_ target: AutomationTarget, operation: String, arguments: [String], authorize: @Sendable () async throws -> Void) async throws -> [String] {
        let worker = target == .notes ? notes : things
        return try await worker.call(.init(target: target, operation: operation, arguments: arguments), authorize: authorize)
    }

    static func noteHTML(title: String, text: String) throws -> String {
        try validateText(title: title, text: text)
        guard !title.contains(where: \.isNewline) else { throw VorkursError.message("The note title must stay on one line.") }
        let lines = normalizedNewlines(text).components(separatedBy: "\n")
        return ([title] + lines).map { line in
            if line.isEmpty { return "<div><br></div>" }
            let escaped = line.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            return "<div>\(escaped)</div>"
        }.joined()
    }

    private static func normalizedNewlines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    static func validateText(title: String, text: String) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.count <= 4_096, text.count <= 100_000 else {
            throw VorkursError.message("Use a title of 1–4,096 characters and text of up to 100,000 characters.")
        }
    }

    private func request(_ target: AutomationTarget, _ operation: String, _ arguments: [String] = []) async throws -> [String] {
        let worker = target == .notes ? notes : things
        return try await worker.call(.init(target: target, operation: operation, arguments: arguments))
    }

    private static func group(_ values: [String], width: Int) throws -> [[String]] {
        guard values.count.isMultiple(of: width) else { throw AutomationFailure.transport }
        return stride(from: 0, to: values.count, by: width).map { Array(values[$0..<($0 + width)]) }
    }

    private static func noteMetadata(_ fields: [String]) -> Item {
        Item(id: fields[0], title: fields[2], folderID: fields[1],
             passwordProtected: fields[3] == "true", shared: fields[4] == "true")
    }

    private static func version(_ values: [String]) throws -> String {
        let encoded = try JSONEncoder().encode(values)
        return SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined()
    }

    private static func validateSearch(_ query: String, limit: Int) throws {
        guard (1...100).contains(limit), query.count <= 500 else {
            throw VorkursError.message("Use a limit between 1 and 100 and a query of up to 500 characters.")
        }
    }
}
