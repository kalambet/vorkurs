import Foundation

enum ToolRequirement: Sendable {
    enum Capability: Sendable {
        case read, write, sendMail
    }

    case projectedStatus
    case ownedOperation
    case integration(IntegrationID, Capability)

    static func forTool(_ name: String) -> Self? {
        switch name {
        case "vorkurs_status": .projectedStatus
        case "vorkurs_get_operation": .ownedOperation
        case "mail_list_accounts", "mail_list_mailboxes", "mail_search", "mail_get_message":
            .integration(.mail, .read)
        case "mail_create_draft": .integration(.mail, .write)
        case "mail_prepare_send", "mail_send": .integration(.mail, .sendMail)
        case "calendar_list_calendars", "calendar_list_events": .integration(.calendar, .read)
        case "calendar_create_event", "calendar_update_event": .integration(.calendar, .write)
        case "reminders_list_lists", "reminders_search", "reminders_get": .integration(.reminders, .read)
        case "reminders_create", "reminders_update": .integration(.reminders, .write)
        case "notes_list_accounts", "notes_list_folders", "notes_search", "notes_get_note": .integration(.notes, .read)
        case "obsidian_list_notes", "obsidian_search", "obsidian_read_note": .integration(.obsidian, .read)
        case "notes_create_note": .integration(.notes, .write)
        case "things_list_containers", "things_list_tags", "things_search", "things_get_item": .integration(.things, .read)
        case "things_create_task", "things_create_project": .integration(.things, .write)
        default: nil
        }
    }

    func denial(for grants: ClientGrants, enabled: Set<IntegrationID>) -> String? {
        switch self {
        case .projectedStatus:
            return nil
        case .ownedOperation:
            return enabled.contains(where: { grants[$0].allowsRead }) ? nil : "This credential has no integration access."
        case .integration(let integration, let capability):
            let level = grants[integration]
            guard level.allowsRead else { return "This credential has no access to this integration." }
            guard enabled.contains(integration) else { return "This integration is disabled in Vorkurs." }
            switch capability {
            case .read:
                return nil
            case .write:
                return level.allowsWrite ? nil : "This credential has read-only access."
            case .sendMail:
                guard level.allowsWrite else { return "This credential has read-only access." }
                return grants.allowsMailSend ? nil : "This credential cannot send Mail."
            }
        }
    }
}

enum IntegrationRegistry {
    static func allows(_ name: String, grants: ClientGrants, enabled: Set<IntegrationID>) -> Bool {
        guard let requirement = ToolRequirement.forTool(name) else { return false }
        return requirement.denial(for: grants, enabled: enabled) == nil
    }

    static func authorize(_ name: String, grants: ClientGrants, enabled: Set<IntegrationID>) throws {
        guard let requirement = ToolRequirement.forTool(name) else {
            throw VorkursError.message("Unknown tool.")
        }
        if let message = requirement.denial(for: grants, enabled: enabled) { throw VorkursError.message(message) }
    }
}

public actor IntegrationSwitches {
    private(set) var enabled: Set<IntegrationID>
    private var permits: [IntegrationID: DispatchPermit] = [:]

    public init(enabled: Set<IntegrationID> = [.mail, .calendar]) { self.enabled = enabled }

    public func setEnabled(_ value: Bool, for integration: IntegrationID) {
        guard value != enabled.contains(integration) else { return }
        permits.removeValue(forKey: integration)?.invalidate()
        if value { enabled.insert(integration) } else { enabled.remove(integration) }
    }

    func admission(for name: String) -> (Set<IntegrationID>, DispatchPermit?) {
        guard case .integration(let integration, _) = ToolRequirement.forTool(name), enabled.contains(integration) else {
            return (enabled, nil)
        }
        if let permit = permits[integration] { return (enabled, permit) }
        let permit = DispatchPermit()
        permits[integration] = permit
        return (enabled, permit)
    }
}
