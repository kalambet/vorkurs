import Foundation
import CryptoKit
import Synchronization
import Testing
@testable import VorkursCore

private final class FixtureCredentials: Sendable {
    private struct State { var data: Data?; var fail = false }
    private let state: Mutex<State>
    init(data: Data? = nil) { state = Mutex(State(data: data)) }
    var data: Data? { state.withLock { $0.data } }
    var persistence: CredentialPersistence {
        CredentialPersistence(load: { self.state.withLock { $0.data } }, save: { data in
            try self.state.withLock {
                if $0.fail { throw VorkursError.message("Fixture storage unavailable") }
                $0.data = data
            }
        })
    }
    func failWrites(_ fail: Bool) { state.withLock { $0.fail = fail } }
}

@Test func credentialMigrationPreservesLegacyRightsAndFailsClosedOnWriteFailure() async throws {
    struct Legacy: Codable {
        let id: String
        let name: String
        let canWrite: Bool
        let tokenHash: String
    }
    let tokens = ["fixture-reader", "fixture-writer"]
    let records = tokens.enumerated().map { index, token in
        Legacy(id: "client-\(index)", name: "Fixture \(index)", canWrite: index == 1,
               tokenHash: SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined())
    }
    let original = try JSONEncoder().encode(records)
    let fixture = FixtureCredentials(data: original)
    let store = CredentialStore(persistence: fixture.persistence)
    fixture.failWrites(true)
    await #expect(throws: VorkursError.self) { try await store.load() }
    #expect(await store.authenticate(tokens[0]) == nil)
    #expect(fixture.data == original)

    fixture.failWrites(false)
    try await store.load()
    let migrated = try #require(fixture.data)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode([Legacy].self, from: migrated) }
    let reopened = CredentialStore(persistence: fixture.persistence)
    try await reopened.load()
    #expect(fixture.data == migrated)
    for (index, token) in tokens.enumerated() {
        let credential = try #require(await reopened.authenticate(token))
        #expect(credential.id == records[index].id)
        #expect(credential.grants[.mail] == (index == 1 ? .readWrite : .read))
        #expect(credential.grants[.calendar] == (index == 1 ? .readWrite : .read))
        #expect(credential.grants.allowsMailSend == (index == 1))
        for integration in [IntegrationID.notes, .things, .reminders] {
            #expect(credential.grants[integration] == .off)
        }
    }
}

@Test func scopedCredentialsRoundTripAndDefaultToOff() async throws {
    let fixture = FixtureCredentials()
    let store = CredentialStore(persistence: fixture.persistence)
    let token = try await store.create(name: " Dot ")
    let created = try #require(await store.authenticate(token))
    #expect(created.name == "Dot")
    #expect(created.grants == ClientGrants())
    let grants = ClientGrants(integrations: [.notes: .read, .things: .readWrite])
    #expect(try await store.update(id: created.id, name: "Dot", grants: grants))
    let reopened = CredentialStore(persistence: fixture.persistence)
    try await reopened.load()
    #expect(await reopened.authenticate(token)?.grants == grants)
    await #expect(throws: VorkursError.self) {
        try await reopened.update(id: created.id, name: "Dot", grants: .init(mailSend: true))
    }
    #expect(await reopened.authenticate(token)?.grants == grants)
}

@Test func credentialEditsPreserveTokenAndPersistBothPermissionTransitions() async throws {
    let fixture = FixtureCredentials()
    let store = CredentialStore(persistence: fixture.persistence)
    let token = try await store.create(name: "Original", canWrite: false)
    let otherToken = try await store.create(name: "Other", canWrite: true)
    let original = try #require(await store.authenticate(token))
    #expect(try await store.update(id: original.id, name: " Renamed ", canWrite: false) == false)
    for permission in [true, false] {
        #expect(try await store.update(id: original.id, name: "Renamed", canWrite: permission))
        let reopened = CredentialStore(persistence: fixture.persistence)
        try await reopened.load()
        let current = try #require(await reopened.authenticate(token))
        #expect(current.id == original.id)
        #expect(current.tokenHash == original.tokenHash)
        #expect(current.name == "Renamed")
        #expect(current.canWrite == permission)
        #expect(await reopened.authenticate(otherToken)?.name == "Other")
        #expect(await reopened.authenticate(otherToken)?.canWrite == true)
    }
}

@Test func failedCredentialEditRollsBackAndDoesNotResurrectRevokedClients() async throws {
    let fixture = FixtureCredentials()
    let store = CredentialStore(persistence: fixture.persistence)
    let token = try await store.create(name: "Original", canWrite: false)
    let original = try #require(await store.authenticate(token))
    fixture.failWrites(true)
    await #expect(throws: VorkursError.self) { try await store.update(id: original.id, name: "Changed", canWrite: true) }
    #expect(await store.authenticate(token)?.canWrite == false)
    #expect(await store.authenticate(token)?.name == "Original")
    let reopened = CredentialStore(persistence: fixture.persistence)
    try await reopened.load()
    #expect(await reopened.authenticate(token)?.canWrite == false)
    for name in ["   ", String(repeating: "x", count: 101)] {
        await #expect(throws: VorkursError.self) { try await store.update(id: original.id, name: name, canWrite: true) }
    }
    fixture.failWrites(false)
    try await store.revoke(id: original.id)
    await #expect(throws: VorkursError.self) { try await store.update(id: original.id, name: "Resurrected", canWrite: true) }
    #expect(await store.list().isEmpty)
    #expect(await store.authenticate(token) == nil)
}
