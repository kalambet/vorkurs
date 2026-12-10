import Foundation

public enum ConnectionProbe {
    public static func run(credentials: CredentialStore, checkArchive: Bool = false, checkCalendar: Bool = false) async throws -> [String: Bool] {
        let token = try await credentials.create(name: "Temporary connection verification", canWrite: false)
        guard let principal = await credentials.authenticate(token) else { throw VorkursError.message("Verification credential failed") }
        do {
            var results: [String: Bool] = [:]
            for endpoint in ["http://127.0.0.1:8765/mcp", "https://neurolambda.taila2fad.ts.net:8443/mcp"] {
                guard let url = URL(string: endpoint) else { throw VorkursError.message("Invalid verification URL") }
                let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"Vorkurs verification","version":"1"}}}"#
                let (data, response) = try await send(url, token:token, session:nil, body:initialize)
                guard response.statusCode == 200, String(decoding:data,as:UTF8.self).contains("Vorkurs"), let session = response.value(forHTTPHeaderField:"Mcp-Session-Id") else { throw VorkursError.message("MCP initialization failed at \(endpoint) (\(response.statusCode))") }
                let (_, notification) = try await send(url,token:token,session:session,body:#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
                guard notification.statusCode == 202 else { throw VorkursError.message("MCP initialized notification failed") }
                let (tools, list) = try await send(url,token:token,session:session,body:#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#)
                guard list.statusCode == 200, String(decoding:tools,as:UTF8.self).contains("calendar_list_events"),
                      !String(decoding: tools, as: UTF8.self).contains("calendar_create_event") else {
                    throw VorkursError.message("Scoped tool discovery failed")
                }
                let (_, status) = try await send(url,token:token,session:session,body:#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"vorkurs_status","arguments":{}}}"#)
                guard status.statusCode == 200 else { throw VorkursError.message("Status call failed") }
                if checkArchive {
                    let (searchData, searchResponse) = try await send(url, token: token, session: session, body: #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"mail_search","arguments":{"query":"","limit":100,"includeTrash":true}}}"#)
                    guard searchResponse.statusCode == 200 else { throw VorkursError.message("Archive search HTTP failure") }
                    let page = try JSONDecoder().decode(SearchPage.self, from: toolPayload(searchData))
                    guard let cached = page.hits.first(where: { $0.bodyState == "available" }) else { throw VorkursError.message("No cached body in probe search page yet") }
                    let request: [String: Any] = ["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "mail_get_message", "arguments": ["id": cached.id, "limit": 64]]]
                    let body = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
                    let (messageData, messageResponse) = try await send(url, token: token, session: session, body: body)
                    let message = try JSONDecoder().decode(CachedMessage.self, from: toolPayload(messageData))
                    guard messageResponse.statusCode == 200, message.id == cached.id, message.bodyState == "available", !message.body.isEmpty else { throw VorkursError.message("Cached body retrieval failed") }
                    results[endpoint + "#archive-search-and-body"] = true
                }
                if checkCalendar {
                    let (calendarData, calendarResponse) = try await send(url, token: token, session: session, body: #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"calendar_list_calendars","arguments":{}}}"#)
                    guard calendarResponse.statusCode == 200 else { throw VorkursError.message("Calendar list HTTP failure") }
                    _ = try JSONDecoder().decode([CalendarInfo].self, from: toolPayload(calendarData))
                    let formatter = ISO8601DateFormatter(), now = Date()
                    let request: [String: Any] = ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": "calendar_list_events", "arguments": ["start": formatter.string(from: now), "end": formatter.string(from: now.addingTimeInterval(7 * 86400))]]]
                    let body = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
                    let (eventsData, eventsResponse) = try await send(url, token: token, session: session, body: body)
                    guard eventsResponse.statusCode == 200 else { throw VorkursError.message("Calendar event HTTP failure") }
                    _ = try JSONDecoder().decode([EventInfo].self, from: toolPayload(eventsData))
                    results[endpoint + "#calendar-reads"] = true
                }
                let (_, unauthorized) = try await send(url,token:"invalid",session:session,body:initialize)
                guard unauthorized.statusCode == 401 else { throw VorkursError.message("Authentication rejection failed") }
                _ = try await send(url,token:token,session:session,body:"",method:"DELETE")
                results[endpoint] = true
            }
            try await credentials.revoke(id:principal.id)
            return results
        } catch { try? await credentials.revoke(id:principal.id); throw error }
    }
    static func toolPayload(_ data: Data) throws -> Data {
        let text = String(decoding: data, as: UTF8.self)
        let payload = text.split(separator: "\n").filter { $0.hasPrefix("data:") }.map { String($0.dropFirst(5)).trimmingCharacters(in: .whitespaces) }.first(where: { !$0.isEmpty }) ?? text
        guard let envelope = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              let result = envelope["result"] as? [String: Any], result["isError"] as? Bool != true,
              let content = result["content"] as? [[String: Any]], let value = content.first?["text"] as? String else { throw VorkursError.message("Invalid MCP tool probe response") }
        return Data(value.utf8)
    }
    private static func send(_ url: URL, token: String, session: String?, body: String, method: String = "POST") async throws -> (Data,HTTPURLResponse) {
        var request = URLRequest(url:url); request.httpMethod = method; request.timeoutInterval = 10
        request.setValue("Bearer \(token)",forHTTPHeaderField:"Authorization")
        request.setValue("application/json, text/event-stream",forHTTPHeaderField:"Accept")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("2025-11-25",forHTTPHeaderField:"MCP-Protocol-Version")
        if let session { request.setValue(session,forHTTPHeaderField:"Mcp-Session-Id") }
        if method == "POST" { request.httpBody = Data(body.utf8) }
        let (data,response) = try await URLSession.shared.data(for:request)
        guard let response = response as? HTTPURLResponse else { throw VorkursError.message("Invalid HTTP response") }
        return (data,response)
    }
}
