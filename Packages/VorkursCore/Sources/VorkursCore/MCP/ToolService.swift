import Foundation
import MCP
import VorkursArrivalInbox

public actor ToolService {
    private let store: ArchiveStore
    private let mail: any MailWriting
    private let calendar: any CalendarProviding
    private let index: IngestCoordinator
    private let obsidian: ObsidianVault
    private let reminders: RemindersService
    private let automation: NativeAppAutomation
    private let switches: IntegrationSwitches
    private let credentials: CredentialStore?
    private let arrivalInbox: ArrivalInbox?
    private let arrivalStorage: String
    private let arrivalExtensionVersion: String?
    public init(store: ArchiveStore, mail: any MailWriting, calendar: any CalendarProviding, index: IngestCoordinator, arrivalInbox: ArrivalInbox? = nil, arrivalStorage: String = "Not checked", arrivalExtensionVersion: String? = nil, reminders: RemindersService = .init(), automation: NativeAppAutomation = .init(), switches: IntegrationSwitches = .init(), credentials: CredentialStore? = nil, obsidian: ObsidianVault = .init()) {
        self.arrivalInbox = arrivalInbox
        self.arrivalStorage = arrivalStorage
        self.arrivalExtensionVersion = arrivalExtensionVersion
        self.store = store
        self.mail = mail
        self.calendar = calendar
        self.index = index
        self.obsidian = obsidian
        self.reminders = reminders
        self.automation = automation
        self.switches = switches
        self.credentials = credentials
    }
    public func call(_ name: String, arguments a: [String: Value], client: ClientCredential) async throws -> CallTool.Result {
        let started = ProcessInfo.processInfo.systemUptime
        do {
            let result = try await perform(name, arguments: a, client: client)
            var outcome = "Succeeded"
            if let key = a["operationID"]?.stringValue, name != "vorkurs_get_operation",
               let operation = try? await store.outcome(id: key, principal: client.id) {
                switch operation.state {
                case "uncertain": outcome = "Uncertain"
                case "rejected", "denied": outcome = "Rejected"
                case "prepared", "approved", "executing", "sending": outcome = "Pending"
                default: break
                }
            }
            await recordActivity(name, principal: client.id, started: started, outcome: outcome)
            return result
        } catch {
            await recordActivity(name, principal: client.id, started: started, outcome: "Failed")
            throw error
        }
    }

    private func recordActivity(_ name: String, principal: String, started: Double, outcome: String) async {
        guard let requirement = ToolRequirement.forTool(name) else { return }
        let integration: IntegrationID?
        if case .integration(let target, _) = requirement { integration = target } else { integration = nil }
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
        await store.recordClientActivity(principal: principal, integration: integration, action: name,
                                         outcome: outcome, elapsedMilliseconds: elapsed)
    }

    private func perform(_ name: String, arguments a: [String: Value], client: ClientCredential) async throws -> CallTool.Result {
        try Task.checkCancellation()
        guard let tool = ToolCatalog.all.first(where: { $0.name == name }) else { throw VorkursError.message("Unknown tool") }
        let enabled = await switches.enabled
        try IntegrationRegistry.authorize(name, grants: client.grants, enabled: enabled)
        try ToolCatalog.validate(.object(a), schema: tool.inputSchema)
        switch name {
        case "vorkurs_status":
            return try ToolCatalog.result(await projectedStatus(for: client.grants, enabled: enabled))
        case "vorkurs_get_operation":
            return try ToolCatalog.result(await store.scopedOutcome(id: a.required("operationID"), principal: client.id,
                                                                   grants: client.grants, enabled: enabled))
        case "mail_list_accounts": return try ToolCatalog.result(await mail.accounts())
        case "mail_list_mailboxes": return try ToolCatalog.result(await store.mailboxes())
        case "mail_search":
            var options = SearchOptions()
            options.query = a["query"]?.stringValue ?? ""; options.accountID = a["accountID"]?.stringValue; options.mailboxID = a["mailboxID"]?.stringValue
            options.sender = a["sender"]?.stringValue; options.recipient = a["recipient"]?.stringValue
            options.after = try a["after"]?.stringValue.map { try CalendarService.date($0).timeIntervalSince1970 }
            options.before = try a["before"]?.stringValue.map { try CalendarService.date($0).timeIntervalSince1970 }
            options.limit = a["limit"]?.intValue ?? 25; options.cursor = a["cursor"]?.stringValue
            options.includeTrash = a["includeTrash"]?.boolValue ?? false; options.currentlyInMailOnly = a["currentlyInMailOnly"]?.boolValue ?? false
            return try ToolCatalog.result(await store.search(options))
        case "mail_get_message": return try ToolCatalog.result(await store.message(id: a.required("id"), offset: a["offset"]?.intValue ?? 0, limit: a["limit"]?.intValue ?? 16_000))
        case "mail_prepare_send":
            let message = try composition(a)
            try await validateSender(message)
            return try ToolCatalog.result(await store.prepareSend(message, principal: client.id, key: a.required("operationID")))
        case "mail_send":
            let id = try a.required("operationID")
            let prior = try await store.outcome(id: id, principal: client.id, kind: "send")
            if ["completed", "uncertain", "sending"].contains(prior.state) { return try ToolCatalog.result(prior) }
            let message = try await store.claimSend(id: id, principal: client.id)
            do { try Task.checkCancellation(); let result = try await mail.compose(message, send: true); try await store.completeOperation(id: id, result: "Mail accepted send for outgoing message \(result). Delivery is not confirmed.") }
            catch { try await store.completeOperation(id: id, result: "Send outcome uncertain. Check Mail Sent/Outbox before taking further action.", uncertain: true) }
            return try ToolCatalog.result(await store.outcome(id: id, principal: client.id))
        case "mail_create_draft":
            let message = try composition(a); let id = try a.required("operationID")
            if let prior = try await store.claimOperation(key: id, principal: client.id, kind: "draft", payload: message) { return try ToolCatalog.result(prior) }
            do { try await validateSender(message); try Task.checkCancellation(); let result = try await mail.compose(message, send: false); try await store.completeOperation(id: id, result: "Draft created: \(result)") }
            catch { try await store.completeOperation(id: id, result: "Draft outcome uncertain. Check Mail Drafts; do not retry blindly.", uncertain: true) }
            return try ToolCatalog.result(await store.outcome(id: id, principal: client.id))
        case "calendar_list_calendars": return try ToolCatalog.result(await calendar.calendars())
        case "calendar_list_events": return try ToolCatalog.result(await calendar.events(start: a.required("start"), end: a.required("end"), calendarID: a["calendarID"]?.stringValue))
        case "reminders_list_lists": return try ToolCatalog.result(await reminders.lists())
        case "reminders_get": return try ToolCatalog.result(await reminders.get(a.required("id")))
        case "reminders_search":
            let query = try JSONDecoder().decode(ReminderQuery.self, from: JSONEncoder().encode(a))
            return try ToolCatalog.result(await reminders.search(query))
        case "reminders_create", "reminders_update":
            return try await writeReminder(name, arguments: a, client: client)
        case "obsidian_list_notes", "obsidian_search":
            let query = try name == "obsidian_search" ? a.required("query") : nil
            return try ToolCatalog.result(await obsidian.list(query: query, cursor: a["cursor"]?.stringValue,
                                                              limit: a["limit"]?.intValue ?? 25))
        case "obsidian_read_note":
            return try ToolCatalog.result(await obsidian.read(path: a.required("path"), offset: a["offset"]?.intValue ?? 0,
                                                              limit: a["limit"]?.intValue ?? 16_000))
        case "notes_list_accounts": return try ToolCatalog.result(await automation.accounts())
        case "notes_list_folders":
            return try ToolCatalog.result(await automation.folders(accountID: a.required("accountID"), parentID: a["parentFolderID"]?.stringValue))
        case "notes_search":
            return try ToolCatalog.result(await automation.searchNotes(accountID: a.required("accountID"),
                                                                      folderID: a["folderID"]?.stringValue,
                                                                      query: a["query"]?.stringValue ?? "", limit: a["limit"]?.intValue ?? 25))
        case "notes_get_note":
            return try ToolCatalog.result(await automation.note(accountID: a.required("accountID"), id: a.required("id"),
                                                               offset: a["offset"]?.intValue ?? 0, limit: a["limit"]?.intValue ?? 16_000,
                                                               version: a["expectedVersion"]?.stringValue))
        case "things_list_containers": return try ToolCatalog.result(await automation.containers())
        case "things_list_tags": return try ToolCatalog.result(await automation.tags())
        case "things_search":
            return try ToolCatalog.result(await automation.searchThings(scopeID: a.required("scopeID"), kind: a.required("scopeKind"),
                                                                       query: a["query"]?.stringValue ?? "", state: a["state"]?.stringValue ?? "all",
                                                                       limit: a["limit"]?.intValue ?? 25))
        case "things_get_item": return try ToolCatalog.result(await automation.thingsItem(id: a.required("id"), kind: a.required("kind")))
        case "notes_create_note", "things_create_task", "things_create_project":
            return try await createAutomationItem(name, arguments: a, client: client)
        case "calendar_create_event", "calendar_update_event":
            let id = try a.required("operationID")
            guard let input = a["event"] else { throw VorkursError.message("Event required") }
            let event = try JSONDecoder().decode(EventInput.self, from: JSONEncoder().encode(input))
            if let prior = try await store.claimOperation(key: id, principal: client.id, kind: name, payload: a) { return try ToolCatalog.result(prior) }
            do {
                try Task.checkCancellation()
                let result: EventInfo
                if name == "calendar_create_event" { result = try await calendar.create(event) }
                else { result = try await calendar.update(id: a.required("id"), expectedVersion: a.required("expectedVersion"), input: event, scope: a.required("scope"), occurrenceStart: a["occurrenceStart"]?.stringValue) }
                try await store.completeOperation(id: id, result: String(decoding: try JSONEncoder().encode(result), as: UTF8.self))
            } catch { try await store.completeOperation(id: id, result: error.localizedDescription, uncertain: true) }
            return try ToolCatalog.result(await store.outcome(id: id, principal: client.id))
        default: throw VorkursError.message("Unknown tool")
        }
    }

    private struct ProjectedStatus: Encodable {
        var app = "Vorkurs"
        var version = "0.1.0"
        var diagnostics: DiagnosticsStatus?
        var archive: ArchiveStatus?
        var indexState: String?
        var indexError: String?
        var calendarPermission: String?
        var remindersPermission: String?
        var obsidianEnabled: Bool?
        var notesEnabled: Bool?
        var thingsEnabled: Bool?
        var syncProgress: SyncProgress?
        var arrivals: ArrivalSyncStatus?
        var arrivalCapture: ArrivalInboxStatus?
        var arrivalStorage: String?
        var arrivalExtensionVersion: String?
    }

    private func projectedStatus(for grants: ClientGrants, enabled: Set<IntegrationID>) async throws -> ProjectedStatus {
        var result = ProjectedStatus()
        if grants[.calendar].allowsRead { result.calendarPermission = enabled.contains(.calendar) ? await calendar.permission() : "disabled" }
        if grants[.reminders].allowsRead { result.remindersPermission = enabled.contains(.reminders) ? await reminders.permission() : "disabled" }
        if grants[.obsidian].allowsRead { result.obsidianEnabled = enabled.contains(.obsidian) }
        if grants[.notes].allowsRead { result.notesEnabled = enabled.contains(.notes) }
        if grants[.things].allowsRead { result.thingsEnabled = enabled.contains(.things) }
        guard grants[.mail].allowsRead, enabled.contains(.mail) else { return result }
        result.diagnostics = try await store.diagnosticsStatus()
        result.archive = try await store.status()
        result.indexState = await index.state
        result.indexError = await index.lastError
        result.syncProgress = try await store.syncProgress()
        result.arrivals = try await store.arrivalSyncStatus()
        result.arrivalStorage = arrivalStorage
        result.arrivalExtensionVersion = arrivalExtensionVersion
        do { result.arrivalCapture = try arrivalInbox?.status() }
        catch { result.arrivalStorage = error.localizedDescription }
        return result
    }

    private func writeReminder(_ name: String, arguments: [String: Value], client: ClientCredential) async throws -> CallTool.Result {
        let key = try arguments.required("operationID")
        if let prior = try await store.matchingOperation(key: key, principal: client.id, kind: name, payload: arguments) {
            return try ToolCatalog.result(prior)
        }
        let creating = name == "reminders_create"
        let id = try arguments.required(creating ? "listID" : "id")
        let version = try creating ? nil : arguments.required("expectedVersion")
        guard let input = arguments[creating ? "reminder" : "changes"] else {
            throw VorkursError.message("Reminder fields are required.")
        }
        let patch = try JSONDecoder().decode(ReminderPatch.self, from: JSONEncoder().encode(input))
        try patch.validate(isCreate: creating)
        if let version { try await reminders.validateUpdate(id, version: version) }
        else { try await reminders.validateDestination(id) }
        if let prior = try await store.claimOperation(key: key, principal: client.id, kind: name, payload: arguments) {
            return try ToolCatalog.result(prior)
        }
        do { try await recheckDispatch(name, client: client) }
        catch {
            try await store.rejectOperation(id: key, reason: "The request lost access before it reached Reminders.")
            return try ToolCatalog.result(await store.outcome(id: key, principal: client.id))
        }
        do {
            let item: ReminderItem
            if let version { item = try await reminders.update(id, version: version, patch: patch) }
            else { item = try await reminders.create(listID: id, patch: patch) }
            try await store.recordKnownItem(item.id, for: key)
            guard patch.matches(item), !creating || item.listID == id else {
                throw VorkursError.message("Reminders returned different saved values.")
            }
            let data = try JSONEncoder().encode(item)
            try await store.completeOperation(id: key, result: String(decoding: data, as: UTF8.self))
        } catch {
            try await store.completeOperation(id: key, result: "Check the Reminders list before retrying this operation.", uncertain: true)
        }
        return try ToolCatalog.result(await store.outcome(id: key, principal: client.id))
    }

    private func recheckDispatch(_ name: String, client: ClientCredential) async throws {
        let latest: ClientCredential
        if let credentials {
            guard let current = await credentials.client(id: client.id) else {
                throw VorkursError.message("Credential revoked.")
            }
            latest = current
        } else { latest = client }
        try IntegrationRegistry.authorize(name, grants: latest.grants, enabled: await switches.enabled)
        try Task.checkCancellation()
    }

    private func createAutomationItem(_ name: String, arguments: [String: Value], client: ClientCredential) async throws -> CallTool.Result {
        let key = try arguments.required("operationID")
        if let prior = try await store.matchingOperation(key: key, principal: client.id, kind: name, payload: arguments) {
            return try ToolCatalog.result(prior)
        }
        let title = try arguments.required("title")
        let target: AutomationTarget
        let operation: String
        let fields: [String]
        switch name {
        case "notes_create_note":
            target = .notes
            operation = "createnote"
            fields = try [arguments.required("accountID"), arguments.required("folderID"),
                          NativeAppAutomation.noteHTML(title: title, text: arguments.required("text"))]
        case "things_create_project":
            target = .things
            operation = "createproject"
            let notes = arguments["notes"]?.stringValue ?? ""
            try NativeAppAutomation.validateText(title: title, text: notes)
            fields = [title, notes, arguments["areaID"]?.stringValue ?? ""]
        default:
            target = .things
            operation = "createtask"
            let notes = arguments["notes"]?.stringValue ?? ""
            let scope = arguments["scopeKind"]?.stringValue ?? "inbox"
            let id = arguments["scopeID"]?.stringValue ?? ""
            try NativeAppAutomation.validateText(title: title, text: notes)
            guard ["inbox", "project", "area"].contains(scope), (scope == "inbox") == id.isEmpty else {
                throw VorkursError.message("Choose Inbox or supply the ID of an existing project or area.")
            }
            fields = [title, notes, scope, id]
        }
        if let prior = try await store.claimOperation(key: key, principal: client.id, kind: name, payload: arguments) {
            return try ToolCatalog.result(prior)
        }
        var createdID: String?
        do {
            let response = try await automation.create(target, operation: operation, arguments: fields) {
                try await self.recheckDispatch(name, client: client)
            }
            if response.count == 2, response[0] == "rejected" {
                try await store.rejectOperation(id: key, reason: response[1])
            } else {
                guard response.count == 2, ["created", "partial"].contains(response[0]), !response[1].isEmpty else {
                    throw AutomationFailure.transport
                }
                let id = response[1]
                createdID = id
                try await store.recordKnownItem(id, for: key)
                guard response[0] == "created" else { throw AutomationFailure.transport }
                if target == .notes {
                    try await automation.verifyCreatedNote(accountID: fields[0], folderID: fields[1], id: id,
                                                          title: title, text: arguments.required("text"))
                } else {
                    let item = try await automation.thingsItem(id: id, kind: operation == "createtask" ? "task" : "project")
                    guard item.title == title, item.notes == fields[1] else { throw AutomationFailure.transport }
                    if operation == "createtask" {
                        switch fields[2] {
                        case "inbox": guard item.inInbox else { throw AutomationFailure.transport }
                        case "project": guard item.projectID == fields[3] else { throw AutomationFailure.transport }
                        case "area": guard item.areaID == fields[3] else { throw AutomationFailure.transport }
                        default: throw AutomationFailure.transport
                        }
                    } else if !fields[2].isEmpty, item.areaID != fields[2] { throw AutomationFailure.transport }
                }
                let result = try JSONEncoder().encode(["id": id])
                try await store.completeOperation(id: key, result: String(decoding: result, as: UTF8.self))
            }
        } catch let failure as AutomationFailure where createdID == nil && failure.beforeDispatch {
            try await store.rejectOperation(id: key, reason: failure.localizedDescription)
        } catch {
            let message = createdID.map { "Check the source item \($0) before retrying." } ?? "Check the source app before retrying."
            try await store.completeOperation(id: key, result: message, uncertain: true)
        }
        return try ToolCatalog.result(await store.outcome(id: key, principal: client.id))
    }
    private func validateSender(_ message: MailComposition) async throws {
        let accounts = try await mail.accounts()
        guard let sender = message.senderAddress, accounts.contains(where: { $0.id == message.accountID && $0.addresses.contains(where: { $0.caseInsensitiveCompare(sender) == .orderedSame }) }) else { throw VorkursError.message("Choose a sender address listed for this Mail account") }
    }
    private func composition(_ a: [String: Value]) throws -> MailComposition {
        let message = MailComposition(accountID: try a.required("accountID"), senderAddress: try a.required("senderAddress"), to: a["to"]?.arrayValue?.compactMap(\.stringValue) ?? [], cc: a["cc"]?.arrayValue?.compactMap(\.stringValue) ?? [], bcc: a["bcc"]?.arrayValue?.compactMap(\.stringValue) ?? [], subject: try a.required("subject"), body: try a.required("body"))
        try message.validate(); return message
    }
}
private extension Dictionary where Key == String, Value == MCP.Value {
    func required(_ name: String) throws -> String {
        guard let value = self[name]?.stringValue else { throw VorkursError.message("Missing text field: \(name)") }; return value
    }
}
