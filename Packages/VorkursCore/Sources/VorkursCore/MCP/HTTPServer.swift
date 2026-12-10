import Foundation
import MCP
import Hummingbird
import HTTPTypes

public enum ServiceLifecycle: String, Sendable {
    case stopped, starting, running, stopping, failed
    public var isTransitioning: Bool { self == .starting || self == .stopping }
    public var actionTitle: String {
        switch self {
        case .stopped, .failed: "Start service"
        case .starting: "Starting…"
        case .running: "Stop service"
        case .stopping: "Stopping…"
        }
    }
}

public actor VorkursHTTPServer {
    public typealias ToolHandler = @Sendable (String, [String: Value], ClientCredential) async throws -> CallTool.Result
    private struct Session {
        let server: MCP.Server
        let transport: StatefulHTTPServerTransport
        let principal: String
        var touched: Date
        var inflight: Set<String> = []
        var requests: Int = 0
        var totalRequests: Int = 0
    }
    private struct FixedID: SessionIDGenerator {
        let id: String
        func generateSessionID() -> String { id }
    }
    private let credentials: CredentialStore
    private let tools: [Tool]
    private let switches: IntegrationSwitches
    private let onDenied: (@Sendable (String, IntegrationID) async -> Void)?
    private let handler: ToolHandler
    private var sessions: [String: Session] = [:]
    private struct Operation { let session: String; let task: Task<CallTool.Result, Error> }
    private var operations: [UUID: Operation] = [:]
    private var creating = 0
    private var stopping = false
    private var accepting = true
    private var lifecycle: UInt64 = 0
    private let sessionLifetime: TimeInterval
    private var task: Task<Void, Never>?
    private var cleanup: Task<Void, Never>?
    private var admissionHook: (@Sendable () async throws -> Void)?
    // Internal synchronization seam for deterministic admission/cancellation fixtures.
    func setAdmissionHook(_ hook: (@Sendable () async throws -> Void)?) { admissionHook = hook }
    public private(set) var lifecycleState: ServiceLifecycle = .stopped
    public private(set) var state = "Stopped"
    public init(credentials: CredentialStore, tools: [Tool], switches: IntegrationSwitches = .init(), sessionLifetime: TimeInterval = 1800, onDenied: (@Sendable (String, IntegrationID) async -> Void)? = nil, handler: @escaping ToolHandler) {
        self.credentials = credentials; self.tools = tools; self.switches = switches; self.handler = handler; self.sessionLifetime = sessionLifetime
        self.onDenied = onDenied
    }
    public func start(port: Int = 8765) {
        guard task == nil, !stopping else { return }
        accepting = true
        state = "Starting"; lifecycleState = .starting
        task = Task {
            do {
                let router = Router()
                for method: Hummingbird.HTTPRequest.Method in [.post, .get, .delete] {
                    router.on("/mcp", method: method) { request, _ -> Response in
                        var headers: [String: String] = [:]
                        for field in request.headers {
                            let key = field.name.canonicalName.lowercased()
                            if headers[key] != nil { throw HTTPError(.badRequest) }
                            headers[key] = field.value
                        }
                        let buffer = try await request.body.collect(upTo: 1_048_576)
                        let input = MCP.HTTPRequest(method: request.method.rawValue, headers: headers, body: Data(buffer.readableBytesView), path: "/mcp")
                        return await self.respond(input)
                    }
                }
                let app = Application(router: router, configuration: .init(address: .hostname("127.0.0.1", port: port)))
                state = "Running"; lifecycleState = .running
                try await app.runService(gracefulShutdownSignals: [])
            } catch is CancellationError { state = "Stopped"; lifecycleState = .stopped }
            catch { state = "Server error: \(error.localizedDescription)"; lifecycleState = .failed }
            task = nil
        }
        cleanup = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
                await expire()
            }
        }
    }
    public func stop() async {
        lifecycleState = .stopping; state = "Stopping"
        stopping = true; accepting = false; lifecycle &+= 1
        let running = task
        running?.cancel(); cleanup?.cancel(); cleanup = nil
        let pending = operations.values.map(\.task)
        for operation in pending { operation.cancel() }
        let old = sessions; sessions.removeAll()
        for session in old.values { await session.transport.disconnect() }
        for operation in pending { _ = await operation.result }
        await running?.value
        stopping = false; state = "Stopped"; lifecycleState = .stopped
    }
    public func invalidate(principal: String) async {
        await invalidate(principals: [principal])
    }
    public func invalidate(principals: Set<String>) async {
        let ids = Set(sessions.filter { principals.contains($0.value.principal) }.keys)
        let removed = ids.compactMap { sessions.removeValue(forKey: $0) }
        let pending = operations.values.filter { ids.contains($0.session) }.map(\.task)
        for operation in pending { operation.cancel() }
        for session in removed { await session.transport.disconnect() }
        for operation in pending { _ = await operation.result }
    }
    private func expire() async {
        for id in Array(sessions.keys) {
            guard let s = sessions[id] else { continue }
            let active = await credentials.active(id: s.principal)
            if Date().timeIntervalSince(s.touched) > sessionLifetime || !active { await close(id) }
        }
    }
    private func close(_ id: String) async {
        guard let s = sessions.removeValue(forKey: id) else { return }
        let pending = operations.values.filter { $0.session == id }.map(\.task)
        for operation in pending { operation.cancel() }
        await s.transport.disconnect()
        for operation in pending { _ = await operation.result }
    }
    private func finished(session id: String, requestID: String?) {
        guard var session = sessions[id] else { return }
        if let requestID { session.inflight.remove(requestID) }
        session.requests = max(0, session.requests - 1)
        sessions[id] = session
    }
    public func handle(_ input: MCP.HTTPRequest) async -> MCP.HTTPResponse {
        let routed = await route(input)
        guard let id = routed.session else { return routed.response }
        if case .stream(let source, let headers) = routed.response {
            let stream = AsyncThrowingStream<Data, Error> { continuation in
                let pump = Task {
                    do {
                        for try await chunk in source { continuation.yield(chunk) }
                        self.finished(session: id, requestID: routed.requestID)
                        continuation.finish()
                    } catch {
                        await self.close(id)
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in pump.cancel() }
            }
            return .stream(stream, headers: headers)
        }
        finished(session: id, requestID: routed.requestID)
        return routed.response
    }
    private func route(_ input: MCP.HTTPRequest) async -> (response: MCP.HTTPResponse, session: String?, requestID: String?) {
        func failure(_ code: Int, _ text: String) -> (MCP.HTTPResponse, String?, String?) { (.error(statusCode: code, .invalidRequest(text)), nil, nil) }
        let admittedLifecycle = lifecycle
        guard accepting, !stopping else { return failure(503, "Server is stopping") }
        guard let auth = input.header("Authorization"), auth.hasPrefix("Bearer "),
              let client = await credentials.authenticate(String(auth.dropFirst(7))) else { return failure(401, "Bearer credential required") }
        guard accepting, lifecycle == admittedLifecycle else { return failure(503, "Server stopped") }
        guard (input.body?.count ?? 0) <= 1_048_576 else { return failure(413, "Request too large") }
        let packet = input.body.flatMap { try? JSONDecoder().decode(RPCEnvelope.self, from: $0) }
        let requestID = packet?.id.map { String(describing: $0) }
        let id: String
        if let existing = input.header("Mcp-Session-Id") {
            guard let s = sessions[existing], s.principal == client.id else { return failure(404, "Session not found") }
            guard Date().timeIntervalSince(s.touched) < sessionLifetime, s.totalRequests < 500 else {
                await close(existing); return failure(404, "Session expired")
            }
            id = existing
        } else {
            guard input.method == "POST", packet?.method == "initialize", requestID != nil else { return failure(400, "Initialize a session first") }
            guard sessions.count + creating < 16 else { return failure(429, "Session limit reached") }
            creating += 1
            defer { creating -= 1 }
            id = UUID().uuidString
            let pipeline = StandardValidationPipeline(validators: [
                OriginValidator(allowedHosts: ["127.0.0.1:8765", "localhost:8765", "neurolambda.taila2fad.ts.net:8443"], allowedOrigins: ["http://127.0.0.1:8765", "http://localhost:8765", "https://neurolambda.taila2fad.ts.net:8443"]),
                AcceptHeaderValidator(mode: .sseRequired), ContentTypeValidator(), ProtocolVersionValidator(), SessionValidator()
            ])
            let transport = StatefulHTTPServerTransport(sessionIDGenerator: FixedID(id: id), validationPipeline: pipeline)
            let server = MCP.Server(name: "Vorkurs", version: "0.1.0", capabilities: .init(tools: .init(listChanged: false)))
            let catalog = tools
            let principalID = client.id
            let credentials = self.credentials
            let switches = self.switches
            await server.withMethodHandler(ListTools.self) { _ in
                guard let current = await credentials.client(id: principalID) else {
                    throw MCPError.invalidRequest("Credential revoked")
                }
                let enabled = await switches.enabled
                return .init(tools: catalog.filter { IntegrationRegistry.allows($0.name, grants: current.grants, enabled: enabled) })
            }
            await server.withMethodHandler(CallTool.self) { [weak self] params in
                guard let self else { throw MCPError.invalidRequest("Server stopped") }
                do { return try await self.dispatch(params.name, arguments: params.arguments ?? [:], principal: principalID, session: id, lifecycle: admittedLifecycle) }
                catch { return .init(content: [.text(error.localizedDescription)], isError: true) }
            }
            // Reserve capacity before awaiting start, avoiding concurrent initialization overcommit.
            sessions[id] = Session(server: server, transport: transport, principal: client.id, touched: Date())
            do { try await server.start(transport: transport) }
            catch { await close(id); return failure(500, "Session initialization failed") }
            guard accepting, lifecycle == admittedLifecycle else { await close(id); return failure(503, "Server stopped") }
        }
        guard var session = sessions[id] else { return failure(404, "Session ended") }
        guard session.requests < 8, session.inflight.count < 8 else { return failure(429, "Too many concurrent requests") }
        if let requestID, session.inflight.contains(requestID) { return failure(400, "Duplicate in-flight request ID") }
        if let requestID { session.inflight.insert(requestID) }
        session.requests += 1; session.totalRequests += 1; session.touched = Date(); sessions[id] = session
        let result = await session.transport.handleRequest(input)
        if input.method == "DELETE" || result.statusCode >= 400 && packet?.method == "initialize" { await close(id) }
        return (result, id, requestID)
    }
    private func validateAdmission(session: String, principal: String, lifecycle admitted: UInt64) throws {
        guard accepting, lifecycle == admitted, sessions[session]?.principal == principal else {
            throw MCPError.invalidRequest("Session ended")
        }
    }
    private func dispatch(_ name: String, arguments: [String: Value], principal: String, session: String, lifecycle admitted: UInt64) async throws -> CallTool.Result {
        try validateAdmission(session: session, principal: principal, lifecycle: admitted)
        guard tools.contains(where: { $0.name == name }) else { throw MCPError.invalidRequest("Unknown tool") }
        let key = UUID(), handler = self.handler, credentials = self.credentials, switches = self.switches
        let admissionHook = self.admissionHook, onDenied = self.onDenied
        let task = Task {
            try Task.checkCancellation()
            try await admissionHook?()
            let (enabled, integrationPermit) = await switches.admission(for: name)
            guard let (current, clientPermit) = await credentials.admission(id: principal) else {
                throw MCPError.invalidRequest("Credential revoked")
            }
            try Task.checkCancellation()
            try self.validateAdmission(session: session, principal: principal, lifecycle: admitted)
            do { try IntegrationRegistry.authorize(name, grants: current.grants, enabled: enabled) }
            catch {
                if case .integration(let integration, _) = ToolRequirement.forTool(name) {
                    await onDenied?(principal, integration)
                }
                throw error
            }
            let permits = [clientPermit] + (integrationPermit.map { [$0] } ?? [])
            return try await DispatchAccess.$permits.withValue(permits) {
                try DispatchAccess.check()
                return try await handler(name, arguments, current)
            }
        }
        operations[key] = Operation(session: session, task: task)
        defer { operations.removeValue(forKey: key) }
        return try await task.value
    }
    private func respond(_ input: MCP.HTTPRequest) async -> Response {
        let routed = await route(input)
        var headers = HTTPFields()
        for (key, value) in routed.response.headers { if let name = HTTPField.Name(key) { headers[name] = value } }
        let body: ResponseBody
        if case .stream(let stream, _) = routed.response {
            body = ResponseBody { writer in
                do {
                    for try await chunk in stream { try await writer.write(ByteBuffer(bytes: chunk)) }
                    try await writer.finish(nil)
                } catch {
                    if let id = routed.session { await self.close(id) }
                    throw error
                }
                if let id = routed.session { await self.finished(session: id, requestID: routed.requestID) }
            }
        } else {
            body = ResponseBody(byteBuffer: ByteBuffer(bytes: routed.response.bodyData ?? Data()))
            if let id = routed.session { finished(session: id, requestID: routed.requestID) }
        }
        return Response(status: .init(code: routed.response.statusCode), headers: headers, body: body)
    }
}
private struct RPCEnvelope: Decodable {
    var method: String?
    var id: Value?
}
