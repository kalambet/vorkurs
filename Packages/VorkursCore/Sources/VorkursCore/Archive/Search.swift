import Foundation
import CryptoKit

extension ArchiveStore {
    private struct Cursor: Codable { var revision: Int; var offset: Int; var fingerprint: String }
    public func search(_ options: SearchOptions) throws -> SearchPage {
        guard options.query.utf8.count <= 4096, (1...100).contains(options.limit) else { throw VorkursError.message("Query or page size exceeds limits") }
        let revision = try db.run("SELECT value FROM meta WHERE key='revision'").first?.number("value") ?? 0
        var canonical = options; canonical.cursor = nil
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let fingerprint = SHA256.hash(data: try encoder.encode(canonical)).map { String(format: "%02x", $0) }.joined()
        var offset = 0
        if let token = options.cursor {
            guard let data = Data(base64Encoded: token), let cursor = try? JSONDecoder().decode(Cursor.self, from: data), cursor.fingerprint == fingerprint, cursor.revision == revision, (0...1_000_000).contains(cursor.offset) else { throw VorkursError.message("Search changed or cursor is invalid; start a fresh search") }
            offset = cursor.offset
        }
        var clauses: [String] = []; var args: [SQLValue] = []
        let words = options.query.split(whereSeparator: { $0.isWhitespace }).map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let fullText = !words.isEmpty
        if fullText { clauses.append("message_fts MATCH ?"); args.append(.text(words.joined(separator: " AND "))) }
        if !options.includeTrash { clauses.append("m.excluded=0") }
        if options.currentlyInMailOnly { clauses.append("m.source_missing=0 AND m.misses=0 AND b.present=1") }
        if let mailbox = options.mailboxID { clauses.append("m.mailbox_id=?"); args.append(.text(mailbox)) }
        if let account = options.accountID { clauses.append("json_extract(b.data,'$.accountID')=?"); args.append(.text(account)) }
        if let sender = options.sender { clauses.append("m.sender_address=?"); args.append(.text(Self.address(sender))) }
        if let recipient = options.recipient { clauses.append("EXISTS(SELECT 1 FROM json_each(m.recipients) WHERE value=?)"); args.append(.text(Self.address(recipient))) }
        if let after = options.after { clauses.append("m.received>=?"); args.append(.real(after)) }
        if let before = options.before { clauses.append("m.received<?"); args.append(.real(before)) }
        let join = fullText ? "JOIN message_fts ON message_fts.rowid=m.rowid" : ""
        let snippet = fullText ? "snippet(message_fts,2,'','', ' … ',32)" : "substr(m.body,1,240)"
        let predicate = clauses.isEmpty ? "1" : clauses.joined(separator: " AND ")
        args += [.integer(Int64(options.limit + 1)), .integer(Int64(offset))]
        let rows = try db.run("SELECT m.id,m.subject,m.sender,m.received,m.body_state,m.source_missing,m.mailbox_id,\(snippet) AS excerpt FROM messages m JOIN mailboxes b ON b.id=m.mailbox_id \(join) WHERE \(predicate) ORDER BY m.received DESC,m.rowid DESC LIMIT ? OFFSET ?", args)
        let hits = rows.prefix(options.limit).map { row in SearchHit(id: row.text("id"), subject: row.text("subject"), sender: row.text("sender"), receivedAt: row.decimal("received"), snippet: row.text("excerpt"), bodyState: row.text("body_state"), sourceMissing: row.number("source_missing") != 0, mailboxID: row.text("mailbox_id")) }
        let next = rows.count > options.limit ? try JSONEncoder().encode(Cursor(revision: revision, offset: offset + options.limit, fingerprint: fingerprint)).base64EncodedString() : nil
        return SearchPage(hits: hits, nextCursor: next, coverage: try status())
    }
    public func message(id: String, offset: Int = 0, limit: Int = 16_000) throws -> CachedMessage {
        guard offset >= 0, (1...32_000).contains(limit), let row = try db.run("SELECT * FROM messages WHERE id=?", [.text(id)]).first else { throw VorkursError.message("Unknown message or invalid body range") }
        let text = row.text("body")
        guard let start = text.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex) else { throw VorkursError.message("Body offset beyond message") }
        let end = text.index(start, offsetBy: limit, limitedBy: text.endIndex) ?? text.endIndex
        var result = CachedMessage(id: id, subject: row.text("subject"), sender: row.text("sender"), recipients: row.text("recipients"), body: String(text[start..<end]), bodyState: row.text("body_state"), nextOffset: end < text.endIndex ? offset + limit : nil, attachmentNames: (try? JSONDecoder().decode([String].self, from: Data(row.text("attachments").utf8))) ?? [], sourceMissing: row.number("source_missing") != 0)
        if row.text("attachment_inventory_state") == "known" {
            result.attachmentMetadata = try JSONDecoder().decode([MailAttachmentInfo].self, from: Data(row.text("attachment_metadata").utf8))
        }
        if case .text(let headers) = row["headers"] { result.headers = headers }
        if case .integer(let bytes) = row["message_bytes"] { result.messageBytes = bytes }
        return result
    }
}
