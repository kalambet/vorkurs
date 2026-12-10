import Foundation

public enum IntegrationID: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
    case mail, calendar, notes, things, reminders, obsidian
}

public enum AccessLevel: String, Codable, CaseIterable, Sendable {
    case off, read, readWrite

    public var allowsRead: Bool { self != .off }
    public var allowsWrite: Bool { self == .readWrite }
}

public struct ClientGrants: Codable, Equatable, Sendable {
    private var integrations: [IntegrationID: AccessLevel]
    public var mailSend: Bool

    public init(integrations: [IntegrationID: AccessLevel] = [:], mailSend: Bool = false) {
        self.integrations = integrations.filter { $0.value != .off }
        self.mailSend = mailSend
    }

    public subscript(integration: IntegrationID) -> AccessLevel {
        get { integrations[integration] ?? .off }
        set {
            integrations[integration] = newValue == .off ? nil : newValue
            if integration == .mail, newValue != .readWrite { mailSend = false }
        }
    }

    public var allowsMailSend: Bool { self[.mail].allowsWrite && mailSend }

    static func legacy(canWrite: Bool) -> Self {
        let level: AccessLevel = canWrite ? .readWrite : .read
        return .init(integrations: [.mail: level, .calendar: level], mailSend: canWrite)
    }

    func validate() throws {
        guard !mailSend || allowsMailSend else {
            throw VorkursError.message("Sending requires Mail read and write access.")
        }
    }
}
