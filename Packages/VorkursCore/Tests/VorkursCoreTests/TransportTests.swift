import Foundation
import Testing
import MCP
@testable import VorkursCore

@Test func authenticatedSessionsAreIsolated() async throws {
    let credentials = CredentialStore(inMemory: true)
    let tokenA = try await credentials.create(name: "A", canWrite: false)
    let tokenB = try await credentials.create(name: "B", canWrite: true)
    let server = VorkursHTTPServer(credentials: credentials, tools: [ToolCatalog.status]) { _, _, client in
        try ToolCatalog.result(["principal": client.name])
    }
    func request(_ token: String, _ body: String, session: String? = nil) -> MCP.HTTPRequest {
        var headers = ["Authorization": "Bearer \(token)", "Host": "127.0.0.1:8765", "Accept": "application/json, text/event-stream", "Content-Type": "application/json", "MCP-Protocol-Version": "2025-11-25"]
        if let session { headers["Mcp-Session-Id"] = session }
        return .init(method: "POST", headers: headers, body: Data(body.utf8))
    }
    let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#
    let unauth = await server.handle(request("bad", initialize))
    #expect(unauth.statusCode == 401)
    let a = await server.handle(request(tokenA, initialize))
    let b = await server.handle(request(tokenB, initialize))
    let sessionA = try #require(a.headers["Mcp-Session-Id"] ?? a.headers["MCP-Session-Id"])
    let sessionB = try #require(b.headers["Mcp-Session-Id"] ?? b.headers["MCP-Session-Id"])
    #expect(sessionA != sessionB)
    _ = try await text(a); _ = try await text(b)
    for (token, session) in [(tokenA,sessionA),(tokenB,sessionB)] {
        _ = await server.handle(request(token, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, session: session))
    }
    let call = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"vorkurs_status","arguments":{}}}"#
    async let resultA = server.handle(request(tokenA, call, session: sessionA))
    async let resultB = server.handle(request(tokenB, call, session: sessionB))
    let textA = try await text(resultA); let textB = try await text(resultB)
    #expect(textA.contains("principal")); #expect(textB.contains("principal"))
    #expect(textA != textB)
    let crossed = await server.handle(request(tokenB, call, session: sessionA))
    #expect(crossed.statusCode == 404)
    let client = try #require(await credentials.authenticate(tokenA))
    try await credentials.revoke(id: client.id)
    await server.invalidate(principal: client.id)
    let revoked = await server.handle(request(tokenA, call, session: sessionA))
    #expect(revoked.statusCode == 401)
    await server.stop()
}
private func text(_ response: MCP.HTTPResponse) async throws -> String {
    if case .stream(let chunks, _) = response {
        var result = Data()
        for try await chunk in chunks { result.append(chunk) }
        return String(decoding: result, as: UTF8.self)
    }
    return String(decoding: response.bodyData ?? Data(), as: UTF8.self)
}
@Test func connectionProbeIgnoresEmptySSEPrimingEvent() throws {
    let body = "id: first\ndata: \n\nid: second\nevent: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":4,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"{\\\"ok\\\":true}\"}]}}\n\n"
    let decoded = try ConnectionProbe.toolPayload(Data(body.utf8))
    #expect(String(decoding: decoded, as: UTF8.self) == #"{"ok":true}"#)
}
@Test func transportReleasesCompletedRequestsAndRejectsAfterStop() async throws {
    let credentials = CredentialStore(inMemory: true)
    let token = try await credentials.create(name: "Lifecycle", canWrite: false)
    let server = VorkursHTTPServer(credentials: credentials, tools: [ToolCatalog.status]) { _, _, _ in try ToolCatalog.result(["ok": true]) }
    func request(_ body: String, session: String? = nil) -> MCP.HTTPRequest {
        var headers = ["Authorization": "Bearer \(token)", "Host": "127.0.0.1:8765", "Accept": "application/json, text/event-stream", "Content-Type": "application/json", "MCP-Protocol-Version": "2025-11-25"]
        if let session { headers["Mcp-Session-Id"] = session }
        return .init(method: "POST", headers: headers, body: Data(body.utf8))
    }
    let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#
    let response = await server.handle(request(initialize))
    let session = try #require(response.headers["Mcp-Session-Id"] ?? response.headers["MCP-Session-Id"])
    _ = try await text(response)
    _ = await server.handle(request(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, session: session))
    for _ in 0..<20 {
        let response = await server.handle(request(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"vorkurs_status","arguments":{}}}"#, session: session))
        #expect(response.statusCode == 200)
        #expect(try await text(response).contains("ok"))
    }
    let malformed = await server.handle(request("{", session: session))
    #expect(malformed.statusCode == 400)
    await server.stop()
    #expect(await server.state == "Stopped")
    #expect(await server.handle(request(initialize)).statusCode == 503)
}
@Test func transportExpiresSessions() async throws {
    let credentials = CredentialStore(inMemory: true)
    let token = try await credentials.create(name: "Expiry", canWrite: false)
    let server = VorkursHTTPServer(credentials: credentials, tools: [], sessionLifetime: 0) { _, _, _ in try ToolCatalog.result(["ok": true]) }
    var headers = ["Authorization": "Bearer \(token)", "Host": "127.0.0.1:8765", "Accept": "application/json, text/event-stream", "Content-Type": "application/json", "MCP-Protocol-Version": "2025-11-25"]
    let data = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#.utf8)
    let response = await server.handle(.init(method: "POST", headers: headers, body: data))
    headers["Mcp-Session-Id"] = try #require(response.headers["Mcp-Session-Id"] ?? response.headers["MCP-Session-Id"])
    _ = try await text(response)
    #expect(await server.handle(.init(method: "POST", headers: headers, body: data)).statusCode == 404)
    await server.stop()
}
private actor SuspendedOperation {
    var started = false
    var cancelled = false
    var sideEffect = false
    func run() async throws -> CallTool.Result {
        started = true
        do { try await Task.sleep(for: .seconds(60)) }
        catch { cancelled = true; throw error }
        sideEffect = true
        return try ToolCatalog.result(["done": true])
    }
}
@Test func shutdownCancelsAndDrainsApplicationOperations() async throws {
    let credentials = CredentialStore(inMemory: true)
    let token = try await credentials.create(name: "Shutdown", canWrite: false)
    let operation = SuspendedOperation()
    let server = VorkursHTTPServer(credentials: credentials, tools: [ToolCatalog.status]) { _, _, _ in try await operation.run() }
    var headers = ["Authorization": "Bearer \(token)", "Host": "127.0.0.1:8765", "Accept": "application/json, text/event-stream", "Content-Type": "application/json", "MCP-Protocol-Version": "2025-11-25"]
    let initialized = await server.handle(.init(method: "POST", headers: headers, body: Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#.utf8)))
    headers["Mcp-Session-Id"] = try #require(initialized.headers["Mcp-Session-Id"] ?? initialized.headers["MCP-Session-Id"])
    _ = try await text(initialized)
    _ = await server.handle(.init(method: "POST", headers: headers, body: Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)))
    let response = await server.handle(.init(method: "POST", headers: headers, body: Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"vorkurs_status","arguments":{}}}"#.utf8)))
    for _ in 0..<100 { if await operation.started { break }; try await Task.sleep(for: .milliseconds(5)) }
    #expect(await operation.started)
    await server.stop()
    #expect(await operation.cancelled)
    #expect(await operation.sideEffect == false)
    _ = try? await text(response)
}
