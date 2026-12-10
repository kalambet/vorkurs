import Foundation
import Testing
import MCP
@testable import VorkursCore

func permissionRequest(_ token: String, _ body: String, session: String? = nil) -> MCP.HTTPRequest {
    var headers = ["Authorization": "Bearer \(token)", "Host": "127.0.0.1:8765", "Accept": "application/json, text/event-stream", "Content-Type": "application/json", "MCP-Protocol-Version": "2025-11-25"]
    if let session { headers["Mcp-Session-Id"] = session }
    return .init(method: "POST", headers: headers, body: Data(body.utf8))
}
func permissionText(_ response: MCP.HTTPResponse) async throws -> String {
    if case .stream(let chunks, _) = response {
        var result = Data()
        for try await chunk in chunks { result.append(chunk) }
        return String(decoding: result, as: UTF8.self)
    }
    return String(decoding: response.bodyData ?? Data(), as: UTF8.self)
}
func permissionSession(_ server: VorkursHTTPServer, token: String) async throws -> String {
    let body = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"fixture","version":"1"}}}"#
    let response = await server.handle(permissionRequest(token, body))
    let session = try #require(response.headers["Mcp-Session-Id"] ?? response.headers["MCP-Session-Id"])
    _ = try await permissionText(response)
    _ = await server.handle(permissionRequest(token, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, session: session))
    return session
}
private func permissionValue(_ response: MCP.HTTPResponse) async throws -> Bool {
    let body = try await permissionText(response)
    let data = try ConnectionProbe.toolPayload(Data(body.utf8))
    return try #require(JSONDecoder().decode([String: Bool].self, from: data)["canWrite"])
}
private let permissionCall = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"vorkurs_status","arguments":{}}}"#

@Test func existingSessionsUseCurrentPermissionsAndReconnectWithSameToken() async throws {
    let credentials = CredentialStore(inMemory: true)
    let token = try await credentials.create(name: "Client", canWrite: false)
    let other = try await credentials.create(name: "Other", canWrite: false)
    let original = try #require(await credentials.authenticate(token))
    let server = VorkursHTTPServer(credentials: credentials, tools: [ToolCatalog.status]) { _, _, client in
        try ToolCatalog.result(["canWrite": client.canWrite])
    }
    let session = try await permissionSession(server, token: token)
    let otherSession = try await permissionSession(server, token: other)
    for value in [true, false] {
        try await credentials.update(id: original.id, name: "Renamed", canWrite: value)
        let valueObserved = try await permissionValue(server.handle(permissionRequest(token, permissionCall, session: session)))
        #expect(valueObserved == value)
    }
    await server.invalidate(principal: original.id)
    #expect(await server.handle(permissionRequest(token, permissionCall, session: session)).statusCode == 404)
    let replacement = try await permissionSession(server, token: token)
    #expect(replacement != session)
    #expect(try await permissionValue(server.handle(permissionRequest(token, permissionCall, session: replacement))) == false)
    #expect(try await permissionValue(server.handle(permissionRequest(other, permissionCall, session: otherSession))) == false)
    await server.stop()
}

private actor AdmissionGate {
    private var entered = false
    private var cancelled = false
    private var entryWaiter: CheckedContinuation<Void, Never>?
    private var cancelWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    func suspend() async {
        entered = true; entryWaiter?.resume(); entryWaiter = nil
        await withCheckedContinuation { releaseWaiter = $0 }
    }
    func waitForEntry() async {
        if !entered { await withCheckedContinuation { entryWaiter = $0 } }
    }
    func noteCancellation() { cancelled = true; cancelWaiter?.resume(); cancelWaiter = nil }
    func waitForCancellation() async {
        if !cancelled { await withCheckedContinuation { cancelWaiter = $0 } }
    }
    func release() { releaseWaiter?.resume(); releaseWaiter = nil }
}
private actor InvocationCounter {
    var count = 0
    func record() { count += 1 }
}
@Test(.timeLimit(.minutes(1))) func invalidationCancelsRegisteredOperationBeforeHandlerAdmission() async throws {
    let credentials = CredentialStore(inMemory: true)
    let token = try await credentials.create(name: "Writer", canWrite: true)
    let principal = try #require(await credentials.authenticate(token))
    let counter = InvocationCounter(), gate = AdmissionGate()
    let server = VorkursHTTPServer(credentials: credentials, tools: [ToolCatalog.status]) { _, _, _ in
        await counter.record()
        return try ToolCatalog.result(["ok": true])
    }
    let session = try await permissionSession(server, token: token)
    await server.setAdmissionHook {
        await withTaskCancellationHandler {
            await gate.suspend()
        } onCancel: { Task { await gate.noteCancellation() } }
    }
    let request = Task { try await permissionText(server.handle(permissionRequest(token, permissionCall, session: session))) }
    await gate.waitForEntry()
    try await credentials.update(id: principal.id, name: principal.name, canWrite: false)
    let invalidation = Task { await server.invalidate(principal: principal.id) }
    await gate.waitForCancellation()
    await gate.release()
    await invalidation.value
    _ = try? await request.value
    #expect(await counter.count == 0)
    await server.stop()
}

private actor ParallelAdmissionGate {
    private var held: [CheckedContinuation<Void, Never>] = []
    private var cancelled = 0

    func suspend() async { await withCheckedContinuation { held.append($0) } }
    func noteCancellation() { cancelled += 1 }

    func waitForBoth(phase: Phase) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while (phase == .entered ? held.count : cancelled) < 2 {
            guard clock.now < deadline else { return false }
            try await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    func release() {
        for waiter in held { waiter.resume() }
        held.removeAll()
    }

    enum Phase { case entered, cancelled }
}

@Test(.timeLimit(.minutes(1))) func downgradeCancelsEverySessionBeforeWaitingForHeldOperations() async throws {
    let credentials = CredentialStore(inMemory: true)
    let token = try await credentials.create(name: "Writer", canWrite: true)
    let principal = try #require(await credentials.authenticate(token))
    let counter = InvocationCounter(), gate = ParallelAdmissionGate()
    let server = VorkursHTTPServer(credentials: credentials, tools: [ToolCatalog.status]) { _, _, _ in
        await counter.record()
        return try ToolCatalog.result(["ok": true])
    }
    let first = try await permissionSession(server, token: token)
    let second = try await permissionSession(server, token: token)
    await server.setAdmissionHook {
        await withTaskCancellationHandler {
            await gate.suspend()
        } onCancel: { Task { await gate.noteCancellation() } }
    }
    let request1 = Task { try await permissionText(server.handle(permissionRequest(token, permissionCall, session: first))) }
    let request2 = Task { try await permissionText(server.handle(permissionRequest(token, permissionCall, session: second))) }
    #expect(try await gate.waitForBoth(phase: .entered))
    try await credentials.update(id: principal.id, name: principal.name, canWrite: false)
    let invalidation = Task { await server.invalidate(principal: principal.id) }
    #expect(try await gate.waitForBoth(phase: .cancelled))
    await gate.release()
    await invalidation.value
    _ = try? await request1.value
    _ = try? await request2.value
    #expect(await counter.count == 0)
    #expect(await server.handle(permissionRequest(token, permissionCall, session: first)).statusCode == 404)
    #expect(await server.handle(permissionRequest(token, permissionCall, session: second)).statusCode == 404)
    await server.stop()
}
