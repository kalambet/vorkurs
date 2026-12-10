import Foundation
import Testing
@testable import VorkursArrivalInbox

private func sample(_ id: UUID = UUID(), observed: Date = Date()) -> ArrivalEnvelope {
    ArrivalEnvelope(messageID: "<fixture@example.test>", subject: "Arrival", sender: "sender@example.test", recipients: ["recipient@example.test"], sentAt: nil, receivedAt: nil, observedAt: observed, receiptID: id)
}
@Test func arrivalInboxDurableReplayAndExactAcknowledgment() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let writer = try ArrivalInbox(directory: folder)
    let first = sample(), second = sample()
    try writer.append(first); try writer.append(first); try writer.append(second)
    let reopened = try ArrivalInbox(directory: folder)
    let rows = try reopened.pending()
    #expect(rows.map(\.envelope) == [first, second])
    #expect(rows[0].sequence < rows[1].sequence)
    try reopened.acknowledge(rows[0]); try reopened.acknowledge(rows[0])
    #expect(try writer.pending().map(\.envelope) == [second])
}
@Test func arrivalInboxCapacityAndAgeAreVisible() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let inbox = try ArrivalInbox(directory: folder, capacity: 1)
    try inbox.append(sample(observed: Date().addingTimeInterval(-8 * 86400)))
    #expect(throws: ArrivalInboxError.self) { try inbox.append(sample()) }
    #expect(try inbox.status().rejected == 1)
    try inbox.maintain()
    #expect(try inbox.status().pending == 0)
    #expect(try inbox.status().rejected == 2)
    try inbox.append(sample())
    #expect(try inbox.status().pending == 1)
}
@Test func oversizedMetadataIsRejectedWithoutTruncatingIdentity() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let inbox = try ArrivalInbox(directory: folder)
    let large = ArrivalEnvelope(messageID: String(repeating: "x", count: 1025), subject: "test", sender: "a@b.test", recipients: [], sentAt: nil, receivedAt: nil)
    #expect(throws: ArrivalInboxError.self) { try inbox.append(large) }
    #expect(try inbox.status().pending == 0)
    #expect(try inbox.status().rejected == 1)
}

@Test func rejectedCallbacksDoNotGrowTheWALIndefinitely() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let inbox = try ArrivalInbox(directory: folder, capacity: 1)
    let first = sample()
    try inbox.append(first)
    // Replayed receipt remains idempotent even at quota.
    try inbox.append(first)
    #expect(try inbox.status().rejected == 0)
    #expect(throws: ArrivalInboxError.self) { try inbox.append(sample()) }
    let wal = folder.appendingPathComponent("arrivals.sqlite-wal")
    let before = try wal.resourceValues(forKeys: [.fileSizeKey]).fileSize
    for _ in 0..<100 { #expect(throws: ArrivalInboxError.self) { try inbox.append(sample()) } }
    #expect(try wal.resourceValues(forKeys: [.fileSizeKey]).fileSize == before)
    #expect(try inbox.status().reconciliationRequired)
}
