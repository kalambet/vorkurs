import Foundation
import Testing
import MCP
@testable import VorkursCore

private actor ToolMail: MailWriting {
    var writes = 0
    func accounts() async throws -> [MailAccountInfo] { [.init(id: "account", name: "Fixture", addresses: ["from@example.test"])] }
    func inventory() async throws -> [MailboxInfo] { [] }
    func metadata(mailbox: MailboxInfo, first: Int, count: Int) async throws -> (Int, [MailMetadata]) { (0, []) }
    func body(mailbox: MailboxInfo, id: Int64) async throws -> BodyResult { throw MailWireError.invalid }
    func compose(_ message: MailComposition, send: Bool) async throws -> Int { writes += 1; return writes }
}
private actor ToolCalendar: CalendarProviding {
    var writes = 0
    func permission() async -> String { "fullAccess" }
    func calendars() async throws -> [CalendarInfo] { [.init(id: "calendar", title: "Fixture", writable: true)] }
    func events(start: String, end: String, calendarID: String?) async throws -> [EventInfo] { [] }
    func create(_ input: EventInput) async throws -> EventInfo { writes += 1; return event(input) }
    func update(id: String, expectedVersion: String, input: EventInput, scope: String, occurrenceStart: String?) async throws -> EventInfo { writes += 1; return event(input) }
    private func event(_ input: EventInput) -> EventInfo { .init(id: "event", calendarID: "calendar", title: input.title, start: input.start, end: input.end, occurrenceStart: input.start, timeZone: input.timeZone, allDay: false, location: "", notes: "", recurring: false, version: "fixture-version") }
}

@Test func calendarOnlyClientCannotDiscoverOrCallMailAndStatusOmitsMail() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let credentials = CredentialStore(inMemory: true)
    let token = try await credentials.create(name: "Calendar", grants: .init(integrations: [.calendar: .read]))
    let archive = try ArchiveStore(directory: root), mail = ToolMail(), calendar = ToolCalendar()
    let service = ToolService(store: archive, mail: mail, calendar: calendar,
                              index: IngestCoordinator(store: archive, mail: mail))
    let server = VorkursHTTPServer(credentials: credentials, tools: ToolCatalog.all) { name, args, current in
        try await service.call(name, arguments: args, client: current)
    }
    let session = try await permissionSession(server, token: token)
    let list = try await permissionText(server.handle(permissionRequest(token,
        #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#, session: session)))
    #expect(list.contains("calendar_list_events"))
    #expect(!list.contains("calendar_create_event"))
    #expect(!list.contains("mail_search"))
    let blocked = try await permissionText(server.handle(permissionRequest(token,
        #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"mail_search","arguments":{}}}"#, session: session)))
    #expect(blocked.contains("no access"))
    let status = try await permissionText(server.handle(permissionRequest(token,
        #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"vorkurs_status","arguments":{}}}"#, session: session)))
    #expect(status.contains("calendarPermission"))
    #expect(!status.contains("archive"))
    #expect(!status.contains("diagnostics"))
    await server.stop()
}

@Test func expiredPreparedSendCannotReportApproval() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root)
    let message = MailComposition(accountID: "fixture", to: ["test@example.test"], subject: "Fixture", body: "Fixture")
    let prepared = try await store.prepareSend(message, principal: "fixture", key: "expiry-fixture-001")
    await #expect(throws: VorkursError.self) {
        try await store.approveSend(id: prepared.id, now: prepared.expiresAt)
    }
    #expect(try await store.outcome(id: prepared.id, principal: "fixture").state == "prepared")
    try await store.approveSend(id: prepared.id, now: prepared.expiresAt.addingTimeInterval(-1))
    #expect(try await store.outcome(id: prepared.id, principal: "fixture").state == "approved")
}
@Test func toolWritesRequireScopeAndRemainIdempotent() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), mail = ToolMail(), calendar = ToolCalendar()
    let service = ToolService(store: store, mail: mail, calendar: calendar, index: IngestCoordinator(store: store, mail: mail))
    let reader = ClientCredential(id: "reader", name: "Reader", canWrite: false, tokenHash: "")
    let writer = ClientCredential(id: "writer", name: "Writer", canWrite: true, tokenHash: "")
    let event: Value = ["calendarID": "calendar", "title": "Fixture", "start": "2026-12-10T10:00:00+01:00", "end": "2026-12-10T11:00:00+01:00", "timeZone": "Europe/Berlin"]
    let draft: [String: Value] = ["operationID": "draft-operation-001", "accountID": "account", "senderAddress": "from@example.test", "to": ["to@example.test"], "subject": "Fixture", "body": "Fixture body"]
    let create: [String: Value] = ["operationID": "event-operation-001", "event": event]
    let update: [String: Value] = ["operationID": "update-operation-01", "id": "event", "expectedVersion": "fixture-version", "scope": "occurrence", "event": event]
    for (name, args) in [("mail_create_draft", draft), ("mail_prepare_send", draft), ("mail_send", ["operationID": Value.string("send-operation-001")]), ("calendar_create_event", create), ("calendar_update_event", update)] {
        await #expect(throws: VorkursError.self) { try await service.call(name, arguments: args, client: reader) }
    }
    #expect(await mail.writes == 0); #expect(await calendar.writes == 0)
    for _ in 0..<2 { _ = try await service.call("mail_create_draft", arguments: draft, client: writer); _ = try await service.call("calendar_create_event", arguments: create, client: writer); _ = try await service.call("calendar_update_event", arguments: update, client: writer) }
    #expect(await mail.writes == 1); #expect(await calendar.writes == 2)
    await #expect(throws: VorkursError.self) { try await service.call("mail_send", arguments: ["operationID": "draft-operation-001"], client: writer) }
    var send = draft; send["operationID"] = "send-operation-001"
    _ = try await service.call("mail_prepare_send", arguments: send, client: writer)
    await #expect(throws: VorkursError.self) { try await service.call("mail_send", arguments: ["operationID": "send-operation-001"], client: writer) }
    try await store.approveSend(id: "send-operation-001")
    for _ in 0..<2 { _ = try await service.call("mail_send", arguments: ["operationID": "send-operation-001"], client: writer) }
    #expect(await mail.writes == 2)
    for (name, args) in [("vorkurs_status", [String: Value]()), ("mail_list_accounts", [:]), ("mail_list_mailboxes", [:]), ("mail_search", [:]), ("calendar_list_calendars", [:]), ("calendar_list_events", ["start": "2026-12-10T00:00:00Z", "end": "2026-12-11T00:00:00Z"])] {
        _ = try await service.call(name, arguments: args, client: reader)
    }
}

private actor UnavailableMail: MailWriting {
    var calls = 0
    func accounts() async throws -> [MailAccountInfo] { calls += 1; throw MailWorkerFailure.queueExpired }
    func inventory() async throws -> [MailboxInfo] { calls += 1; throw MailWorkerFailure.deadline }
    func metadata(mailbox: MailboxInfo, first: Int, count: Int) async throws -> (Int, [MailMetadata]) { calls += 1; throw MailWorkerFailure.deadline }
    func body(mailbox: MailboxInfo, id: Int64) async throws -> BodyResult { calls += 1; throw MailWorkerFailure.deadline }
    func compose(_ message: MailComposition, send: Bool) async throws -> Int { calls += 1; throw MailWorkerFailure.queueExpired }
}

@Test func cachedToolsRemainIndependentOfMailAndUnstartedDraftIsNotRetried() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ArchiveStore(directory: directory), mail = UnavailableMail(), calendar = ToolCalendar()
    let index = IngestCoordinator(store: store, mail: mail)
    let service = ToolService(store: store, mail: mail, calendar: calendar, index: index)
    let writer = ClientCredential(id: "writer", name: "Writer", canWrite: true, tokenHash: "")
    let box = MailboxInfo(accountID: "fixture", path: ["Inbox"], count: 1)
    try await store.saveMailboxes([box])
    let metadata = MailMetadata(localID: 1, rfcID: "fixture", subject: "Cached", sender: "fixture@example.test", recipients: "", sentAt: 0, receivedAt: 0, isRead: true, isFlagged: false)
    try await store.ingest([metadata], mailbox: box, generation: "fixture", nextOffset: 2)
    let job = try #require(try await store.nextBodyJob())
    try await store.saveBody(BodyResult(body: MailBody(text: "Cached text", attachments: []), recipients: [], rfcID: job.rfcID, subject: job.subject, sender: job.sender), job: job)
    for (name, args) in [("vorkurs_status", [String: Value]()), ("mail_list_mailboxes", [:]), ("mail_search", ["query": "Cached"]), ("mail_get_message", ["id": Value.string(job.id)]), ("calendar_list_calendars", [:])] {
        _ = try await service.call(name, arguments: args, client: writer)
    }
    #expect(await mail.calls == 0)
    let draft: [String: Value] = ["operationID": "unstarted-draft-001", "accountID": "fixture", "senderAddress": "fixture@example.test", "to": ["to@example.test"], "subject": "Fixture", "body": "Fixture"]
    _ = try await service.call("mail_create_draft", arguments: draft, client: writer)
    _ = try await service.call("mail_create_draft", arguments: draft, client: writer)
    #expect(await mail.calls == 1)
    #expect(try await store.outcome(id: "unstarted-draft-001", principal: writer.id).state == "uncertain")
}


@Test func downgradedExistingSessionCannotReachMailOrCalendarMutations() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let credentials = CredentialStore(inMemory: true)
    let token = try await credentials.create(name: "Client", canWrite: false)
    let client = try #require(await credentials.authenticate(token))
    let store = try ArchiveStore(directory: root), mail = ToolMail(), calendar = ToolCalendar()
    let service = ToolService(store: store, mail: mail, calendar: calendar, index: IngestCoordinator(store: store, mail: mail))
    let server = VorkursHTTPServer(credentials: credentials, tools: ToolCatalog.all) { name, args, current in
        try await service.call(name, arguments: args, client: current)
    }
    let session = try await permissionSession(server, token: token)
    for (phase, allowed) in [false, true, false].enumerated() {
        try await credentials.update(id: client.id, name: client.name, canWrite: allowed)
        let event: Value = ["calendarID": "calendar", "title": "Fixture", "start": "2026-12-10T10:00:00+01:00", "end": "2026-12-10T11:00:00+01:00", "timeZone": "Europe/Berlin"]
        let draft: Value = ["operationID": "fixture-draft-phase-\(phase)", "accountID": "account", "senderAddress": "from@example.test", "to": ["to@example.test"], "subject": "Fixture", "body": "Fixture"]
        let create: Value = ["operationID": "fixture-event-phase-\(phase)", "event": event]
        for (name, args) in [("mail_create_draft", draft), ("calendar_create_event", create)] {
            let request: Value = ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": .string(name), "arguments": args]]
            let body = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
            let response = try await permissionText(server.handle(permissionRequest(token, body, session: session)))
            if !allowed { #expect(response.contains("read-only access")) }
        }
        #expect(await mail.writes == (phase == 0 ? 0 : 1))
        #expect(await calendar.writes == (phase == 0 ? 0 : 1))
    }
    await server.stop()
}
