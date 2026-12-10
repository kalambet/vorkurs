import Foundation

enum MailArgument: Codable, Sendable {
    case text(String), integer(Int), boolean(Bool), strings([String])
}
struct MailRequest: Codable, Sendable { let name: String; let parameters: [MailArgument] }
struct MailErrorDetail: Codable, Sendable {
    var stage: String
    var message: String? = nil
    var briefMessage: String? = nil
    var rangeLocation: Int? = nil
    var rangeLength: Int? = nil
    var domain: String? = nil
    var code: Int? = nil
}
func diagnosticText(_ text: String, limit: Int = 2048) -> String {
    text.count <= limit ? text : String(text.prefix(limit - 12)) + " [truncated]"
}
struct MailReply: Codable, Sendable {
    let value: MailValue?
    let errorCode: Int?
    var errorDetail: MailErrorDetail? = nil
}
struct MailValue: Codable, Sendable {
    var list: [MailValue]? = nil
    var stringValue: String? = nil
    var int32Value: Int32 = 0
    var booleanValue: Bool = false
    var date: Double? = nil
    var dateValue: Date? { date.map { Date(timeIntervalSince1970: $0) } }
    func item(_ n: Int) throws -> MailValue {
        guard let list, n > 0, n <= list.count else { throw MailWireError.invalid }
        return list[n - 1]
    }
    func items() throws -> [MailValue] { guard let list else { throw MailWireError.invalid }; return list }
    func text() throws -> String { guard let stringValue else { throw MailWireError.invalid }; return stringValue }
}
enum MailWireError: Error { case invalid }
