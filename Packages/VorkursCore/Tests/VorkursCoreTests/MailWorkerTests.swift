import Foundation
import Testing
import Synchronization
@testable import VorkursCore

private func fixture(_ script: String) throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("worker")
    try Data(("#!/bin/sh\n" + script).utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    return url
}
@Test func workerRoundTripAndFailures() async throws {
    for (script, succeeds) in [
        ("cat >/dev/null\nprintf '%s' '{\"value\":{\"int32Value\":7,\"booleanValue\":false}}'", true),
        ("cat >/dev/null\nprintf '%s' '{\"value\":'", false),
        ("cat >/dev/null\nexit 3", false),
        ("cat >/dev/null\nprintf '%s' '{\"errorCode\":-1712}'", false)
    ] {
        let url = try fixture(script)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        do {
            let value = try await MailWorkerClient(executable: url, timeout: 2, policy: immediateWorkerPolicy).call(MailRequest(name: "ping", parameters: []))
            #expect(succeeds); #expect(value.int32Value == 7)
        } catch { #expect(!succeeds) }
    }
}
@Test func workerDeadlineAndRecovery() async throws {
    let url = try fixture("cat >/dev/null\nexec /bin/sleep 30")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let client = MailWorkerClient(executable: url, timeout: 1, policy: immediateWorkerPolicy)
    let start = Date()
    await #expect(throws: (any Error).self) { try await client.call(MailRequest(name: "ping", parameters: [])) }
    #expect(Date().timeIntervalSince(start) < 3)
    try Data("#!/bin/sh\ncat >/dev/null\nprintf '%s' '{\"value\":{\"int32Value\":9,\"booleanValue\":false}}'".utf8).write(to: url)
    let result = try await client.call(MailRequest(name: "ping", parameters: []))
    #expect(result.int32Value == 9)
}
@Test func workerBoundsAndCancellation() async throws {
    let blocked = try fixture("exec /bin/sleep 30")
    defer { try? FileManager.default.removeItem(at: blocked.deletingLastPathComponent()) }
    let client = MailWorkerClient(executable: blocked, timeout: 1, policy: immediateWorkerPolicy)
    let request = MailRequest(name: "compose", parameters: [.text(String(repeating: "a", count: 500_000))])
    await #expect(throws: (any Error).self) { try await client.call(request) }
    let task = Task { try await client.call(request) }
    try await Task.sleep(for: .milliseconds(50)); task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    let oversized = try fixture("cat >/dev/null\nexec /usr/bin/head -c 33554433 /dev/zero")
    defer { try? FileManager.default.removeItem(at: oversized.deletingLastPathComponent()) }
    do {
        _ = try await MailWorkerClient(executable: oversized, timeout: 20, policy: immediateWorkerPolicy).call(MailRequest(name: "ping", parameters: []))
        Issue.record("Oversized output was accepted")
    } catch { #expect(error.localizedDescription.contains("size limit")) }
}
private var immediateWorkerPolicy: MailAutomationPolicy {
    var policy = MailAutomationPolicy(); policy.recoveryRest = 0
    return policy
}

private func events(_ url: URL) -> [String] {
    ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
}
private func waitForEvents(_ url: URL, count: Int) async throws {
    for _ in 0..<400 {
        if events(url).count >= count { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Worker fixture did not produce expected events")
}

@Test(arguments: [1, 2]) func boundedWorkerConcurrencyRefillsWithoutDelay(_ limit: Int) async throws {
    let url = try fixture("")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let log = url.deletingLastPathComponent().appendingPathComponent("events")
    try Data("#!/bin/sh\ncat >/dev/null\necho start >> '\(log.path)'\nsleep 0.15\necho end >> '\(log.path)'\nprintf '%s' '{\"value\":{\"int32Value\":7,\"booleanValue\":false}}'".utf8).write(to: url)
    var policy = immediateWorkerPolicy; policy.maximumConcurrentOperations = limit
    let client = MailWorkerClient(executable: url, timeout: 2, policy: policy)
    let start = Date()
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<4 { group.addTask { _ = try await client.call(MailRequest(name: "ping", parameters: [])) } }
        try await group.waitForAll()
    }
    var active = 0, maximum = 0
    for event in events(log) { active += event == "start" ? 1 : -1; maximum = max(maximum, active); #expect(active <= limit) }
    #expect(active == 0); #expect(maximum == limit)
    #expect(events(log).count == 8)
    #expect(Date().timeIntervalSince(start) < 3)
}

@Test func queuedWriteRunsExclusivelyAndIsNotStarved() async throws {
    let url = try fixture("")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let log = url.deletingLastPathComponent().appendingPathComponent("events")
    try Data("#!/bin/sh\ninput=$(cat)\ncase \"$input\" in *compose*) kind=write;; *) kind=read;; esac\necho start-$kind >> '\(log.path)'\nsleep 0.2\necho end-$kind >> '\(log.path)'\nprintf '%s' '{\"value\":{\"int32Value\":7,\"booleanValue\":false}}'".utf8).write(to: url)
    let client = MailWorkerClient(executable: url, policy: immediateWorkerPolicy)
    let first = Task { try await client.call(MailRequest(name: "ping", parameters: [])) }
    try await waitForEvents(log, count: 1)
    let write = Task { try await client.call(MailRequest(name: "compose", parameters: [])) }
    try await Task.sleep(for: .milliseconds(30))
    let later = Task { try await client.call(MailRequest(name: "ping", parameters: [])) }
    _ = try await first.value; _ = try await write.value; _ = try await later.value
    #expect(events(log) == ["start-read", "end-read", "start-write", "end-write", "start-read", "end-read"])
}

@Test func timeoutRecoverySurvivesConcurrentSuccess() async throws {
    let url = try fixture("")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try Data("#!/bin/sh\ninput=$(cat)\ncase \"$input\" in *fail*) printf '%s' '{\"errorCode\":-1712}';; *) sleep 0.1; printf '%s' '{\"value\":{\"int32Value\":7,\"booleanValue\":false}}';; esac".utf8).write(to: url)
    var policy = immediateWorkerPolicy; policy.recoveryRest = 0.4
    let client = MailWorkerClient(executable: url, policy: policy)
    let healthy = Task { try await client.call(MailRequest(name: "ping", parameters: [])) }
    await #expect(throws: MailWorkerFailure.self) { try await client.call(MailRequest(name: "fail", parameters: [])) }
    let failedAt = Date()
    _ = try await healthy.value
    _ = try await client.call(MailRequest(name: "ping", parameters: []))
    #expect(Date().timeIntervalSince(failedAt) >= 0.38)
}

@Test func pendingCancellationAndExpiryNeverLaunch() async throws {
    let url = try fixture("cat >/dev/null\nexec /bin/sleep 30")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var policy = immediateWorkerPolicy; policy.maximumConcurrentOperations = 1
    policy.maximumPending = 1; policy.admissionTimeout = 0.3
    let client = MailWorkerClient(executable: url, timeout: 2, policy: policy)
    let first = Task { try await client.call(MailRequest(name: "ping", parameters: [])) }
    try await Task.sleep(for: .milliseconds(80))
    let queued = Task { try await client.call(MailRequest(name: "ping", parameters: [])) }
    try await Task.sleep(for: .milliseconds(30))
    do { _ = try await client.call(MailRequest(name: "ping", parameters: [])); Issue.record("Expected busy") }
    catch let failure as MailWorkerFailure { #expect(failure.isNotStarted) }
    queued.cancel()
    await #expect(throws: CancellationError.self) { try await queued.value }
    let expired = Task { try await client.call(MailRequest(name: "ping", parameters: [])) }
    do { _ = try await expired.value; Issue.record("Expected expiry") }
    catch let failure as MailWorkerFailure { #expect(failure.isNotStarted) }
    first.cancel()
    await #expect(throws: CancellationError.self) { try await first.value }
}

@Test func workerDetailedFailurePreservesClassificationAndTiming() async throws {
    let url = try fixture("cat >/dev/null\nprintf '%s' '{\"errorCode\":-1712,\"errorDetail\":{\"stage\":\"execute\",\"message\":\"fixture detail\",\"rangeLocation\":7,\"rangeLength\":3}}'")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    do {
        _ = try await MailWorkerClient(executable: url, policy: immediateWorkerPolicy).call(MailRequest(name: "metadataBatch", parameters: []))
        Issue.record("Expected failure")
    } catch let failure as MailWorkerFailure {
        #expect(failure.isTimeout)
        #expect(!failure.isNotStarted)
        #expect(failure.numericCode == -1712)
        #expect(failure.context?.operation == "metadataBatch")
        #expect(failure.context?.detail?.message == "fixture detail")
        #expect(failure.context?.detail?.rangeLocation == 7)
        #expect((failure.context?.elapsedMilliseconds ?? -1) >= 0)
        #expect((failure.context?.occurredAt ?? 0) > Date().addingTimeInterval(-30).timeIntervalSince1970)
        #expect(!failure.localizedDescription.contains("writes"))
    }
    #expect(diagnosticText(String(repeating: "a", count: 3000)).count <= 2048)
    let old = try JSONDecoder().decode(MailReply.self, from: Data("{\"errorCode\":-2700}".utf8))
    #expect(old.errorDetail == nil)
}

@Test func workerLaunchFailureRemainsNotStarted() async throws {
    do {
        _ = try await MailWorkerClient(executable: URL(fileURLWithPath: "/nonexistent/vorkurs-fixture")).call(MailRequest(name: "metadataBatch", parameters: []))
        Issue.record("Expected launch failure")
    } catch let failure as MailWorkerFailure {
        #expect(failure.isNotStarted)
        #expect(failure.context?.elapsedMilliseconds == nil)
        #expect(failure.context?.detail?.domain != nil)
    }
}
