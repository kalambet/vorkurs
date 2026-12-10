import Foundation
import Security
import CryptoKit

public struct ClientCredential: Codable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var grants: ClientGrants
    public var tokenHash: String

    public init(id: String, name: String, grants: ClientGrants, tokenHash: String) {
        self.id = id
        self.name = name
        self.grants = grants
        self.tokenHash = tokenHash
    }

    // Transitional entry points for the original app UI and probes.
    public init(id: String, name: String, canWrite: Bool, tokenHash: String) {
        self.init(id: id, name: name, grants: .legacy(canWrite: canWrite), tokenHash: tokenHash)
    }

    public var canWrite: Bool { grants == .legacy(canWrite: true) }
}

private struct CredentialEnvelope: Codable {
    let formatVersion: Int
    let clients: [ClientCredential]
}

private struct LegacyClient: Decodable {
    let id: String
    let name: String
    let canWrite: Bool
    let tokenHash: String
}
struct CredentialPersistence: Sendable {
    var load: @Sendable () throws -> Data?
    var save: @Sendable (Data) throws -> Void
}
public actor CredentialStore {
    private var clients: [ClientCredential] = []
    private var permits: [String: DispatchPermit] = [:]
    private let service: String
    private let inMemory: Bool
    private let persistence: CredentialPersistence?
    // Keep the original Keychain service stable across the app bundle-ID change.
    public init(service: String = "com.kalambet.vorkurs.clients", inMemory: Bool = false) { self.service = service; self.inMemory = inMemory; self.persistence = nil }
    init(persistence: CredentialPersistence) {
        self.service = ""; self.inMemory = false; self.persistence = persistence
    }
    public func load() throws {
        if inMemory { return }
        for permit in permits.values { permit.invalidate() }
        permits.removeAll()
        clients = []
        guard let data = try loadData() else { return }
        let decoder = JSONDecoder()
        if data.first(where: { ![9, 10, 13, 32].contains($0) }) == 91 {
            let legacy = try decoder.decode([LegacyClient].self, from: data)
            let migrated = legacy.map {
                ClientCredential(id: $0.id, name: $0.name, canWrite: $0.canWrite, tokenHash: $0.tokenHash)
            }
            try Self.validate(migrated)
            try save(migrated)
            clients = migrated
        } else {
            let envelope = try decoder.decode(CredentialEnvelope.self, from: data)
            guard envelope.formatVersion == 2 else {
                throw VorkursError.message("Unsupported client credential format.")
            }
            try Self.validate(envelope.clients)
            clients = envelope.clients
        }
    }

    private func loadData() throws -> Data? {
        if let persistence { return try persistence.load() }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: "clients", kSecReturnData as String: true]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw VorkursError.message("Keychain unavailable (\(status)).") }
        return data
    }
    public func list() -> [ClientCredential] { clients }
    public func client(id: String) -> ClientCredential? { clients.first { $0.id == id } }

    func admission(id: String) -> (ClientCredential, DispatchPermit)? {
        guard let credential = client(id: id) else { return nil }
        if let permit = permits[id] { return (credential, permit) }
        let permit = DispatchPermit()
        permits[id] = permit
        return (credential, permit)
    }
    @discardableResult
    public func update(id: String, name: String, canWrite: Bool) throws -> Bool {
        try update(id: id, name: name, grants: .legacy(canWrite: canWrite))
    }

    @discardableResult
    public func update(id: String, name: String, grants: ClientGrants) throws -> Bool {
        guard let index = clients.firstIndex(where: { $0.id == id }) else {
            throw VorkursError.message("This client no longer exists.")
        }
        try grants.validate()
        var proposed = clients
        proposed[index].name = try Self.normalizedName(name)
        proposed[index].grants = grants
        try save(proposed)
        let changed = clients[index].grants != grants
        if changed { permits.removeValue(forKey: id)?.invalidate() }
        clients = proposed
        return changed
    }
    public func create(name: String, canWrite: Bool) throws -> String {
        try create(name: name, grants: .legacy(canWrite: canWrite))
    }

    public func create(name: String, grants: ClientGrants = .init()) throws -> String {
        let normalized = try Self.normalizedName(name)
        try grants.validate()
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw VorkursError.message("Cannot generate credential.") }
        let token = Data(bytes).base64EncodedString()
        let client = ClientCredential(id: UUID().uuidString, name: normalized, grants: grants, tokenHash: Self.hash(token))
        let proposed = clients + [client]
        try save(proposed)
        clients = proposed
        return token
    }
    public func revoke(id: String) throws {
        let proposed = clients.filter { $0.id != id }
        try save(proposed)
        permits.removeValue(forKey: id)?.invalidate()
        clients = proposed
    }
    public func authenticate(_ token: String) -> ClientCredential? {
        guard token.utf8.count <= 256 else { return nil }
        let digest = Array(Self.hash(token).utf8)
        return clients.first { client in
            let expected = Array(client.tokenHash.utf8)
            guard expected.count == digest.count else { return false }
            return zip(expected, digest).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
        }
    }
    public func active(id: String) -> Bool { clients.contains { $0.id == id } }
    private static func hash(_ token: String) -> String { SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined() }
    private static func normalizedName(_ name: String) throws -> String {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized.count <= 100 else {
            throw VorkursError.message("Use a name between 1 and 100 characters.")
        }
        return normalized
    }

    private static func validate(_ credentials: [ClientCredential]) throws {
        guard Set(credentials.map(\.id)).count == credentials.count,
              Set(credentials.map(\.tokenHash)).count == credentials.count else {
            throw VorkursError.message("Duplicate client identifiers or token hashes.")
        }
        for credential in credentials { try credential.grants.validate() }
    }

    private func save(_ proposed: [ClientCredential]) throws {
        if inMemory { return }
        let data = try JSONEncoder().encode(CredentialEnvelope(formatVersion: 2, clients: proposed))
        if let persistence { try persistence.save(data); return }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "clients"]
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query; add[kSecValueData as String] = data; add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let created = SecItemAdd(add as CFDictionary, nil)
            guard created == errSecSuccess else { throw VorkursError.message("Cannot save credential (\(created)).") }
        } else if status != errSecSuccess { throw VorkursError.message("Cannot update credential (\(status)).") }
    }
}
