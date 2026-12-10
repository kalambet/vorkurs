import Foundation
import Testing
@testable import VorkursCore

func removeIntegrationSchema(from db: SQLite) throws {
    try db.exec("DROP TABLE client_activity; DROP TABLE client_last_request; ALTER TABLE operations DROP COLUMN known_item_id;")
}

@Test func schemaSixBacksUpAndPreservesLegacyOperations() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let original = try ArchiveStore(directory: root)
    let key = "pre-migration-operation"
    _ = try await original.claimOperation(key: key, principal: "writer", kind: "draft", payload: "fixture")
    try await original.completeOperation(id: key, result: "created")
    let db = try SQLite(path: root.appendingPathComponent("archive.sqlite").path)
    try removeIntegrationSchema(from: db)
    try db.exec("PRAGMA user_version=5")

    let migrated = try ArchiveStore(directory: root)
    #expect(try await migrated.outcome(id: key, principal: "writer").result == "created")
    #expect(try db.run("PRAGMA user_version").first?.number("user_version") == 6)
    let backups = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Backups"), includingPropertiesForKeys: nil)
    #expect(backups.count == 1)
    let backup = try SQLite(path: #require(backups.first).path)
    #expect(try backup.run("PRAGMA user_version").first?.number("user_version") == 5)
    #expect(try backup.run("SELECT status FROM operations WHERE key=?", [.text(key)]).first?.text("status") == "completed")
}

@Test func checkedDispatchPermitsInvalidateOnPolicyChanges() async throws {
    let credentials = CredentialStore(inMemory: true)
    let token = try await credentials.create(name: "Dot", grants: .init(integrations: [.notes: .readWrite]))
    let user = try #require(await credentials.authenticate(token))
    let (_, permit) = try #require(await credentials.admission(id: user.id))
    try permit.check()
    try await credentials.update(id: user.id, name: "Dot", grants: .init(integrations: [.notes: .read]))
    #expect(throws: VorkursError.self) { try permit.check() }

    let switches = IntegrationSwitches(enabled: [.notes, .things])
    let (_, notePermit) = await switches.admission(for: "notes_search")
    let (_, thingsPermit) = await switches.admission(for: "things_search")
    await switches.setEnabled(false, for: .notes)
    let stale = try #require(notePermit)
    #expect(throws: VorkursError.self) { try stale.check() }
    try #require(thingsPermit).check()
}

@Test func catalogPermissionsCoverEveryToolAndRemainScoped() throws {
    let enabled = Set(IntegrationID.allCases)
    for tool in ToolCatalog.all {
        let requirement = try #require(ToolRequirement.forTool(tool.name))
        switch requirement {
        case .projectedStatus:
            #expect(requirement.denial(for: ClientGrants(), enabled: []) == nil)
        case .ownedOperation:
            #expect(requirement.denial(for: ClientGrants(), enabled: enabled) != nil)
        case .integration(let target, let capability):
            #expect(requirement.denial(for: ClientGrants(), enabled: enabled) != nil)
            let reader = ClientGrants(integrations: [target: .read])
            let writer = ClientGrants(integrations: [target: .readWrite])
            #expect(requirement.denial(for: reader, enabled: []) != nil)
            if case .read = capability {
                #expect(requirement.denial(for: reader, enabled: enabled) == nil)
            } else {
                #expect(requirement.denial(for: reader, enabled: enabled) != nil)
            }
            if case .sendMail = capability {
                #expect(requirement.denial(for: writer, enabled: enabled) != nil)
                #expect(requirement.denial(for: .init(integrations: [.mail: .readWrite], mailSend: true), enabled: enabled) == nil)
            } else {
                #expect(requirement.denial(for: writer, enabled: enabled) == nil)
            }
        }
    }
}

@Test func operationReplayPrecedesSourceAndResultsRequireCurrentAccess() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try ArchiveStore(directory: root)
    let id = "saved-note-operation"
    let payload = ["title": "Fixture", "operationID": id]
    #expect(try await store.claimOperation(key: id, principal: "owner", kind: "notes_create_note", payload: payload) == nil)
    try await store.completeOperation(id: id, result: "{\"id\":\"fixture\"}")
    #expect(try await store.matchingOperation(key: id, principal: "owner", kind: "notes_create_note", payload: payload)?.state == "completed")
    await #expect(throws: VorkursError.self) {
        try await store.matchingOperation(key: id, principal: "owner", kind: "notes_create_note", payload: ["title": "Different"])
    }
    let reader = ClientGrants(integrations: [.notes: .read])
    #expect(try await store.scopedOutcome(id: id, principal: "owner", grants: reader, enabled: [.notes]).state == "completed")
    await #expect(throws: VorkursError.self) {
        try await store.scopedOutcome(id: id, principal: "owner", grants: ClientGrants(), enabled: [.notes])
    }
    await #expect(throws: VorkursError.self) {
        try await store.scopedOutcome(id: id, principal: "other", grants: reader, enabled: [.notes])
    }
    await #expect(throws: VorkursError.self) {
        try await store.scopedOutcome(id: id, principal: "owner", grants: reader, enabled: [])
    }
}

@Test func nativeNoteEscapesHTMLAndKeepsLineBreaks() throws {
    let html = try NativeAppAutomation.noteHTML(title: "Résumé & plan", text: "<hello>\n\n世界")
    #expect(html == "<div>Résumé &amp; plan</div><div>&lt;hello&gt;</div><div><br></div><div>世界</div>")
    #expect(throws: VorkursError.self) { try NativeAppAutomation.noteHTML(title: "a\nb", text: "") }
}

@Test func reminderDatesPreserveDateOnlyFloatingAndRejectUnrepresentableDSTOffsets() throws {
    let date = try ReminderDate(kind: .date, day: "2026-03-29").components()
    #expect(date.hour == nil && date.timeZone == nil)
    let floating = try ReminderDate(kind: .floating, day: "2026-03-29", hour: 9, minute: 30).components()
    #expect(floating.hour == 9 && floating.timeZone == nil)
    let represented = [3600, 7200].compactMap { offset in
        (try? ReminderDate(kind: .zoned, day: "2026-10-25", hour: 2, minute: 30,
                           timeZone: "Europe/Berlin", offsetSeconds: offset).components()).map { ($0, offset) }
    }
    #expect(represented.count == 1)
    for (date, offset) in represented {
        #expect(date.timeZone?.identifier == "Europe/Berlin")
        let instant = try #require(date.date)
        #expect(date.timeZone?.secondsFromGMT(for: instant) == offset)
    }
    #expect(throws: VorkursError.self) {
        try ReminderDate(kind: .zoned, day: "2026-03-29", hour: 2, minute: 30,
                         timeZone: "Europe/Berlin", offsetSeconds: 3600).components()
    }
    #expect(throws: VorkursError.self) { try ReminderDate(kind: .date, day: "2026-02-29").components() }
}

@Test func reminderFetchCompletesOnceAcrossCancellationRaces() async throws {
    let cancelled = ReminderFetch()
    #expect(cancelled.finish(.cancelled))
    let state: ReminderFetch.Finish = await withCheckedContinuation { continuation in
        #expect(!cancelled.install(continuation))
        #expect(!cancelled.finish(.timeout))
    }
    #expect(throws: CancellationError.self) { try state.value() }

    let delivered = ReminderFetch()
    let page = ReminderPage(items: [], matchedCount: 0, truncated: false)
    let result: ReminderFetch.Finish = await withCheckedContinuation { continuation in
        #expect(delivered.install(continuation))
        #expect(delivered.finish(.delivered(page)))
        #expect(!delivered.finish(.cancelled))
    }
    #expect(try result.value().matchedCount == 0)
}

@Test func reminderWritesRejectZonedDatesAndDetectChangedReadback() throws {
    let zoned = ReminderDate(kind: .zoned, day: "2027-01-15", hour: 11, minute: 30,
                            timeZone: "America/Los_Angeles", offsetSeconds: -28_800)
    #expect(throws: VorkursError.self) { try ReminderPatch(due: zoned).validate(isCreate: false) }

    let submitted = ReminderDate(kind: .floating, day: "2027-01-15", hour: 11, minute: 30)
    let otherTime = ReminderDate(kind: .floating, day: "2027-01-15", hour: 20, minute: 30)
    let item = ReminderItem(id: "reminder", listID: "list", title: "Fixture", notes: nil,
                            url: nil, priority: 0, start: nil, due: otherTime, completed: false,
                            completedAt: nil, modifiedAt: nil, recurring: false)
    #expect(!ReminderPatch(due: submitted).matches(item))
    #expect(ReminderPatch(due: otherTime).matches(item))
}
