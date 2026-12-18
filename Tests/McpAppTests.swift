import Foundation

@main struct McpAppTests {
    static func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw NSError(domain: message, code: 1) }
    }

    static func fixture(_ name: String) throws -> RuntimeJSON {
        try RuntimeJSON(data: Data(contentsOf: URL(fileURLWithPath: "Tests/fixtures/runtime/claude/\(name).json")))
    }

    static func lines(_ name: String) throws -> [RuntimeJSON] {
        let data = try Data(contentsOf: URL(fileURLWithPath: "Tests/fixtures/runtime/claude/\(name).jsonl"))
        return try data.split(separator: 0x0A).map { try RuntimeJSON(data: Data($0)) }
    }

    static func main() async throws {
        try toolIndex()
        try mapperDetection()
        try externalApprovals()
        try policy()
        try bridgeDecoding()
        try bridgeReplies()
        try document()
        try approvalGating()
        try benchmarks()
        try await runtimeEndToEnd()
        try messageEncoding()
    }

    static func toolIndex() throws {
        let index = McpAppToolIndex(status: try fixture("mcp-app-status"))
        let reference = index.reference(forToolNamed: "mcp__demo__show", callID: "call-1")
        try require(reference == McpAppReference(server: "demo", tool: "show", resourceURI: "ui://demo/w.html", callID: "call-1"), "A tool with a ui resource gets a reference")
        try require(index.reference(forToolNamed: "mcp__demo__plain", callID: "c") == nil, "A tool without metadata gets none")
        try require(index.reference(forToolNamed: "mcp__demo__legacy", callID: "c")?.resourceURI == "ui://demo/legacy.html", "The deprecated flat key is read")
        try require(index.reference(forToolNamed: "mcp__demo__hostile", callID: "c") == nil, "A resource URI outside ui:// is dropped")
        try require(index.reference(forToolNamed: "mcp__my_server_v2__do_it", callID: "c")?.server == "my server.v2", "Names are normalized like the CLI does, the server keeps its own name")
        try require(index.tool(server: "demo", name: "refresh")?.isCallableByApp == true, "Tools visible to the app are callable")
        try require(index.tool(server: "demo", name: "modelonly")?.isCallableByApp == false, "Model-only tools are not callable by a view")
        try require(index.tool(server: "demo", name: "plain")?.isCallableByApp == true, "No declared visibility means both")
        try require(McpAppToolIndex(status: nil).tools.isEmpty, "A missing status gives an empty index")
        try require(McpAppToolIndex.validURI("ui://a b") == nil && McpAppToolIndex.validURI("ui://a\nb") == nil && McpAppToolIndex.validURI("file:///etc/passwd") == nil
                    && McpAppToolIndex.validURI("ui://" + String(repeating: "a", count: 3_000)) == nil, "Unsafe URIs are refused")
        print("PASS MCP Apps tool index")
    }

    static func mapperDetection() throws {
        var mapper = ClaudeRuntimeMapper()
        var events: [AgentRuntimeEvent] = []
        for line in try lines("mcp-app") {
            events += mapper.consume(line).compactMap { if case .event(let event) = $0 { event } else { nil } }
        }
        let call = mapper.appCalls["toolu_017Gi8FLPmpjHXHomL9VVneg"]
        try require(call?.input == ["n": 7], "The tool input is kept: \(String(describing: call))")
        try require(call?.structured == ["value": 42], "The structured result is kept")
        try require(call?.content?.array?.first?["text"]?.string == "{\"value\":42}" && call?.isError == false, "The content is kept as text blocks")
        let completed = events.compactMap { if case .tool(let tool) = $0, tool.state == .completed { tool } else { nil } }
        try require(completed.first?.name == "mcp__demo__show", "The completed MCP tool keeps its qualified name")
        var recorded = ClaudeRuntimeMapper()
        for index in 0..<20 {
            _ = recorded.consume(["type": "assistant", "message": ["id": .string("m\(index)"), "content": [["type": "tool_use", "id": .string("t\(index)"), "name": "mcp__s__t", "input": ["i": .number(Double(index))]]]]])
        }
        try require(recorded.appCalls.count == ClaudeRuntimeMapper.maximumAppCalls && recorded.appCalls["t0"] == nil && recorded.appCalls["t19"] != nil, "Recorded calls are bounded and drop the oldest")
        var plain = ClaudeRuntimeMapper()
        _ = plain.consume(["type": "assistant", "message": ["id": "m", "content": [["type": "tool_use", "id": "b", "name": "Bash", "input": ["command": "ls"]]]]])
        try require(plain.appCalls.isEmpty, "Built-in tools are not recorded")
        print("PASS MCP Apps detection from runtime events")
    }

    static func externalApprovals() throws {
        let request: RuntimeJSON = ["type": "control_request", "request_id": "a1",
                                    "request": ["subtype": "can_use_tool", "tool_name": "mcp__demo__show", "input": ["n": 3], "tool_use_id": "toolu_mcp_call_abc"]]
        var idle = ClaudeRuntimeMapper()
        _ = idle.beginExternalCall(tool: "mcp__demo__show", arguments: ["n": 3])
        let outputs = idle.consume(request)
        try require(outputs.count == 1 && !idle.isTurnRunning, "The agent's own question about a call Heka already approved is answered, without a turn: \(outputs)")
        guard case .reply(let reply)? = outputs.first, reply["response"]?["response"]?["behavior"]?.string == "allow" else { throw NSError(domain: "The approved call was not allowed", code: 1) }
        var unapproved = ClaudeRuntimeMapper()
        let asked = unapproved.consume(request).compactMap { if case .event(.approvalRequested(let approval)) = $0 { approval } else { nil } }
        try require(asked.first?.detail?.contains("interactive view") == true && asked.first?.decisions.contains(.deny) == true, "A view's call nobody approved is still asked: \(asked)")
        try require(idle.consume(request).contains { if case .event(.approvalRequested) = $0 { true } else { false } }, "An approval is single use: the same question again is asked")
        func isAsked(_ mapper: inout ClaudeRuntimeMapper, _ request: RuntimeJSON, now: Date = Date()) -> Bool {
            mapper.consume(request, now: now).contains { if case .event(.approvalRequested) = $0 { true } else { false } }
        }
        func question(_ tool: String, _ input: RuntimeJSON) -> RuntimeJSON {
            ["type": "control_request", "request_id": "a2",
             "request": ["subtype": "can_use_tool", "tool_name": .string(tool), "input": input, "tool_use_id": "toolu_mcp_call_abc"]]
        }
        var strict = ClaudeRuntimeMapper()
        let token = strict.beginExternalCall(tool: "mcp__demo__show", arguments: ["n": 3])
        try require(isAsked(&strict, question("mcp__demo__delete", ["n": 3])), "Another tool is asked even while a call is approved")
        try require(isAsked(&strict, question("mcp__demo__show", ["n": 4])), "Other arguments are asked")
        try require(isAsked(&strict, question("mcp__demo__show", ["n": 3]), now: Date().addingTimeInterval(ClaudeRuntimeMapper.approvalLifetime + 1)), "An expired approval is asked")
        strict.endExternalCall(token)
        strict.endExternalCall(token)
        try require(strict.externalCalls == 0, "The counter never goes below zero")
        var model = ClaudeRuntimeMapper()
        let modelEvents = model.consume(request).compactMap { if case .event(let event) = $0 { event } else { nil } }
        try require(modelEvents.contains { if case .turnStarted = $0 { true } else { false } }, "A model tool call still starts a turn")
        print("PASS MCP Apps external approvals")
    }

    static func policy() throws {
        let standard = McpAppPolicy(resourceMeta: nil)
        try require(standard.contentSecurityPolicy == "default-src 'none'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; media-src 'self' data:; font-src 'self'; connect-src 'none'; frame-src 'none'; base-uri 'none'; object-src 'none'; form-action 'none'",
                    "The default policy follows the spec: \(standard.contentSecurityPolicy)")
        let meta: RuntimeJSON = ["ui": ["csp": ["connectDomains": ["https://api.example.com", "wss://live.example.com:8443"],
                                               "resourceDomains": ["https://cdn.example.com", "https://*.fonts.example.com"],
                                               "frameDomains": ["https://embed.example.com"],
                                               "baseUriDomains": ["https://example.com"]],
                                 "permissions": ["camera": [:], "geolocation": [:]]]]
        let custom = McpAppPolicy(resourceMeta: meta)
        let csp = custom.contentSecurityPolicy
        try require(csp.contains("connect-src 'self' https://api.example.com wss://live.example.com:8443"), "Connect domains are added: \(csp)")
        try require(csp.contains("script-src 'self' 'unsafe-inline' https://cdn.example.com https://*.fonts.example.com") && csp.contains("font-src 'self' https://cdn.example.com"), "Resource domains reach scripts, styles and fonts")
        try require(csp.contains("frame-src https://embed.example.com") && csp.contains("base-uri https://example.com"), "Frame and base domains are added")
        try require(custom.deniedPermissions == ["camera", "geolocation"] && custom.blockedSourceCount == 0, "Requested permissions are reported, never granted")
        let hostile: RuntimeJSON = ["ui": ["csp": ["connectDomains": ["https://ok.example.com; script-src *", "*", "http://plain.example.com", "https://a.com'", "data:", "https://x.com https://y.com",
                                                                     "https://[::1]", "https://", "javascript:alert(1)", "https://ok.example.com"]]]]
        let blocked = McpAppPolicy(resourceMeta: hostile)
        try require(blocked.contentSecurityPolicy.contains("connect-src 'self' https://ok.example.com;") && blocked.blockedSourceCount == 9, "Malformed sources are dropped and counted: \(blocked.contentSecurityPolicy) \(blocked.blockedSourceCount)")
        try require(!blocked.contentSecurityPolicy.contains("script-src *") && blocked.contentSecurityPolicy.components(separatedBy: ";").count == 11, "A source cannot inject another directive")
        let many = McpAppPolicy(resourceMeta: ["ui": ["csp": ["connectDomains": .array((0..<100).map { .string("https://h\($0).example.com") })]]])
        try require(many.blockedSourceCount == 68, "A list is capped at \(McpAppPolicy.maximumSourcesPerList) sources")
        let sneaky: RuntimeJSON = ["ui": ["csp": ["resourceDomains": ["'unsafe-eval'", "'unsafe-inline'", "https://a.com\nscript-src *", "https://*.com", "https://*.co.uk", "https://*.github.io", "https://*.vercel.app", "https://*", "https://*.*.example.com", "https://ok.example.com:99999", "https://10.0.0.1", "https://*.168.1.1", "https://user@evil.com", "https://evil.com/path", "https://évil.com", "'self' https://x.com", "blob:", "wss://*.example.com", "https://*.example.com"],
                                               "connectDomains": ["https://a.com\r\nconnect-src *", "ws://plain.example.com", "https://a.com;"]]]]
        let narrowed = McpAppPolicy(resourceMeta: sneaky).contentSecurityPolicy
        try require(!narrowed.contains("unsafe-eval") && !narrowed.contains("\n") && !narrowed.contains("\r"), "No server value adds eval or a line break: \(narrowed)")
        try require(narrowed.contains("script-src 'self' 'unsafe-inline' wss://*.example.com https://*.example.com;") && narrowed.contains("connect-src 'none'"), "Only specific hosts survive: \(narrowed)")
        try require(narrowed.components(separatedBy: ";").count == 11 && !narrowed.contains("*."+"com;") && !narrowed.contains("github.io") && !narrowed.contains("co.uk"), "Wildcards over a whole suffix are dropped")
        try require(!McpAppPolicy.isValidSource("https://*.s3.amazonaws.com") && !McpAppPolicy.isValidSource("https://*.s3.us-east-1.AmazonAWS.com")
                    && McpAppPolicy.isValidSource("https://cdn.s3.amazonaws.com") && McpAppPolicy.isValidSource("https://*.example.com"),
                    "A wildcard under a shared suffix, at any depth, is dropped")
        print("PASS MCP Apps CSP")
    }

    static func decode(_ message: RuntimeJSON) -> McpAppBridge.Message {
        McpAppBridge.decode(String(decoding: (try? message.data()) ?? Data(), as: UTF8.self))
    }

    static func bridgeDecoding() throws {
        try require(decode(["jsonrpc": "2.0", "id": 1, "method": "ui/initialize", "params": [:]]) == .initialize(id: 1), "initialize")
        try require(decode(["jsonrpc": "2.0", "method": "ui/notifications/initialized"]) == .initialized, "initialized")
        try require(decode(["jsonrpc": "2.0", "method": "ui/notifications/size-changed", "params": ["width": 400, "height": 320]]) == .sizeChanged(height: 320), "size-changed")
        try require(decode(["jsonrpc": "2.0", "method": "ui/notifications/size-changed", "params": ["height": 99999]]) == .sizeChanged(height: 800), "A huge height is clamped")
        try require(decode(["jsonrpc": "2.0", "method": "ui/notifications/size-changed", "params": ["height": 1]]) == .sizeChanged(height: 40), "A tiny height is clamped")
        try require(decode(["jsonrpc": "2.0", "method": "ui/notifications/size-changed", "params": ["height": "tall"]]) == .ignored, "A non-numeric height is ignored")
        try require(McpAppBridge.clampedHeight(.nan) == nil && McpAppBridge.clampedHeight(.infinity) == nil && McpAppBridge.clampedHeight(-5) == 40, "Heights are always finite and bounded")
        try require(decode(["jsonrpc": "2.0", "id": "a", "method": "ping"]) == .ping(id: "a"), "ping with a string id")
        let link = decode(["jsonrpc": "2.0", "id": 2, "method": "ui/open-link", "params": ["url": "https://example.com/x"]])
        try require(link == .openLink(id: 2, url: URL(string: "https://example.com/x")!), "open-link with https")
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "heka://x", "http://", "not a url", ""] {
            guard case .refuse(_, -32602, _) = decode(["jsonrpc": "2.0", "id": 3, "method": "ui/open-link", "params": ["url": .string(bad)]]) else {
                throw NSError(domain: "Link \(bad) was accepted", code: 1)
            }
        }
        let call = decode(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "refresh", "arguments": ["a": 1]]])
        try require(call == .callTool(id: 4, name: "refresh", arguments: ["a": 1]), "tools/call")
        guard case .callTool(_, _, let empty) = decode(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "refresh"]]), empty == .object([:]) else {
            throw NSError(domain: "Missing arguments are not an empty object", code: 1)
        }
        for params: RuntimeJSON in [["name": "a b"], ["name": "../x"], ["name": ""], ["name": 3], ["name": "ok", "arguments": "text"], [:]] {
            guard case .refuse(_, -32602, _) = decode(["jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": params]) else {
                throw NSError(domain: "Bad tool call \(params) was accepted", code: 1)
            }
        }
        for method in ["resources/read", "ui/message", "ui/update-model-context", "ui/request-display-mode", "sampling/createMessage"] {
            guard case .refuse(let id, -32601, _) = decode(["jsonrpc": "2.0", "id": 7, "method": .string(method)]), id == 7 else {
                throw NSError(domain: "\(method) was not refused", code: 1)
            }
        }
        try require(decode(["jsonrpc": "2.0", "method": "notifications/message", "params": [:]]) == .ignored, "Unknown notifications are ignored")
        try require(decode(["jsonrpc": "2.0", "id": 8, "result": [:]]) == .ignored, "Responses from the view are ignored")
        try require(decode(["jsonrpc": "2.0", "id": ["x": 1], "method": "ping"]) == .ignored, "An object id is not a request id")
        for text in ["", "[]", "{\"method\":\"ping\",\"id\":1}", "{\"jsonrpc\":\"1.0\"}", "nope", "\"text\""] {
            guard case .rejected = McpAppBridge.decode(text) else { throw NSError(domain: "Malformed message was not rejected: \(text)", code: 1) }
        }
        let big = String(repeating: "x", count: McpAppBridge.maximumMessageBytes)
        guard case .rejected(let reason) = McpAppBridge.decode("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"a\",\"arguments\":{\"v\":\"\(big)\"}}}") else {
            throw NSError(domain: "An oversized message was accepted", code: 1)
        }
        try require(reason.contains("256"), "The rejection names the limit: \(reason)")
        print("PASS MCP Apps bridge decoding")
    }

    static func bridgeReplies() throws {
        let context = McpAppBridge.Context(tool: "show", callID: "c1", isDark: true, version: "1.2", locale: "fr-CH", timeZone: "Europe/Zurich")
        let result = McpAppBridge.initializeResult(for: context)
        try require(result["protocolVersion"]?.string == "2026-01-26" && result["hostInfo"]?["name"]?.string == "Heka", "Protocol version and host info")
        try require(result["hostContext"]?["theme"]?.string == "dark" && result["hostContext"]?["displayMode"]?.string == "inline"
                    && result["hostContext"]?["availableDisplayModes"] == ["inline"], "Only the inline display mode is offered")
        try require(result["hostContext"]?["toolInfo"]?["tool"]?["name"]?.string == "show" && result["hostContext"]?["locale"]?.string == "fr-CH", "Tool info and locale")
        try require(result["hostCapabilities"]?["openLinks"] != nil && result["hostCapabilities"]?["serverTools"] != nil && result["hostCapabilities"]?["sandbox"] == nil, "Capabilities match what Heka honours")
        let reply = try RuntimeJSON(data: Data(McpAppBridge.response(id: 9, result: ["ok": true]).utf8))
        try require(reply["jsonrpc"]?.string == "2.0" && reply["id"] == 9 && reply["result"]?["ok"] == true, "Responses are JSON-RPC")
        let error = try RuntimeJSON(data: Data(McpAppBridge.error(id: "x", code: -32000, message: "no").utf8))
        try require(error["error"]?["code"] == -32000 && error["error"]?["message"]?.string == "no" && error["id"]?.string == "x", "Errors are JSON-RPC")
        let note = try RuntimeJSON(data: Data(McpAppBridge.notification("ui/notifications/tool-input", ["arguments": ["a": 1]]).utf8))
        try require(note["id"] == nil && note["method"]?.string == "ui/notifications/tool-input" && note["params"]?["arguments"]?["a"] == 1, "Notifications carry no id")
        let toolResult = McpAppBridge.toolResult(content: [["type": "text", "text": "x"]], structured: ["v": 1], isError: true)
        try require(toolResult["isError"] == true && toolResult["structuredContent"]?["v"] == 1 && toolResult["content"]?.array?.count == 1, "Call results follow CallToolResult")
        try require(McpAppBridge.toolResult(content: nil, structured: .null, isError: false)["structuredContent"] == nil, "Null structured content is left out")
        print("PASS MCP Apps bridge replies")
    }

    static func document() throws {
        let resource = try fixture("mcp-app-resource")
        let made = try McpAppDocument.make(resource: resource, input: ["n": 7], result: ["content": []])
        try require(made.html.hasPrefix("<!doctype html>") && made.input == ["n": 7] && made.result != nil, "The document carries html, input and result")
        try require(made.policy.contentSecurityPolicy.contains("connect-src 'self' https://example.com"), "The resource's csp feeds the policy")
        func fails(_ resource: RuntimeJSON?, _ expected: McpAppError) throws {
            do {
                _ = try McpAppDocument.make(resource: resource, input: nil, result: nil)
                throw NSError(domain: "Accepted \(String(describing: resource))", code: 1)
            } catch let error as McpAppError {
                try require(error == expected, "Expected \(expected), got \(error)")
            }
        }
        try fails(nil, .noContent)
        try fails(["contents": []], .noContent)
        try fails(["contents": [["uri": "ui://a", "mimeType": "text/html"]]], .wrongType("text/html"))
        try fails(["contents": [["uri": "ui://a", "mimeType": "text/html;profile=mcp-app"]]], .noContent)
        try fails(["contents": [["uri": "ui://a", "mimeType": "text/html;profile=mcp-app", "text": ""]]], .noContent)
        try fails(["contents": [["uri": "ui://a", "mimeType": "text/html;profile=mcp-app", "blob": "!!!"]]], .unreadable)
        try fails(["contents": [["uri": "ui://a", "mimeType": "text/html;profile=mcp-app", "text": .string(String(repeating: "a", count: McpAppDocument.maximumHTMLBytes + 1))]]], .tooLarge)
        let blob = try McpAppDocument.make(resource: ["contents": [["mimeType": "Text/HTML; profile=mcp-app", "blob": .string(Data("<p>hi</p>".utf8).base64EncodedString())]]], input: nil, result: nil)
        try require(blob.html == "<p>hi</p>" && blob.input == .object([:]), "A base64 blob and a loosely written type are accepted")
        let huge = RuntimeJSON.object(["content": .string(String(repeating: "a", count: McpAppDocument.maximumResultBytes + 1))])
        let large = try McpAppDocument.make(resource: resource, input: nil, result: huge)
        try require(large.result == nil && large.notices.contains { $0.contains("too large") }, "A huge result is not handed over and the user is told")
        let permissions = try McpAppDocument.make(resource: ["contents": [["mimeType": "text/html;profile=mcp-app", "text": "x", "_meta": ["ui": ["permissions": ["microphone": [:]]]]]]], input: nil, result: nil)
        try require(permissions.notices.contains { $0.contains("microphone") }, "Denied permissions are reported")
        print("PASS MCP Apps documents")
    }

    static func approvalGating() throws {
        let call = ClaudeRuntimeMessage.mcpCall(tool: "mcp__demo__show", arguments: ["n": 1])
        try require(call["check_permissions"] == true, "A view's tool call is always permission-checked by the CLI")
        try require(call["result_not_for_model"] == true && call["soft_error_result"] == true && call["subtype"]?.string == "mcp_call", "The call keeps its result out of the model")
        try require(call["timeout_ms"] == nil && call["input_files"] == nil, "The call does not use the staging engine")
        let read = ClaudeRuntimeMessage.mcpReadResource(server: "my server", uri: "ui://a/b")
        try require(read["serverName"]?.string == "my server" && read["uri"]?.string == "ui://a/b" && read["subtype"]?.string == "mcp_read_resource", "Resources are read with the server's own name")
        print("PASS MCP Apps approval gating")
    }

    static func benchmarks() throws {
        var mapper = ClaudeRuntimeMapper()
        let clock = ContinuousClock()
        var detected = 0
        let status = try fixture("mcp-app-status")
        let index = McpAppToolIndex(status: status)
        let transcript = (0..<10_000).flatMap { number -> [RuntimeJSON] in
            let id = "toolu_\(number)"
            let name = number % 50 == 0 ? "mcp__demo__show" : "mcp__demo__plain"
            return [["type": "assistant", "message": ["id": .string("m\(number)"), "content": [["type": "tool_use", "id": .string(id), "name": .string(name), "input": ["n": .number(Double(number))]]]]],
                    ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": .string(id), "content": "ok"]]],
                     "tool_use_result": ["content": [["type": "text", "text": "ok"]], "structuredContent": ["n": .number(Double(number))]]]]
        }
        var baselineMapper = ClaudeRuntimeMapper()
        let plainTranscript = transcript.map { line -> RuntimeJSON in
            guard var text = try? String(decoding: line.data(), as: UTF8.self) else { return line }
            text = text.replacingOccurrences(of: "mcp__demo__plain", with: "Bash").replacingOccurrences(of: "mcp__demo__show", with: "Bash")
            return (try? RuntimeJSON(data: Data(text.utf8))) ?? line
        }
        let baseline = clock.measure { for line in plainTranscript { _ = baselineMapper.consume(line) } }
        print("BENCH same 20,000 lines with built-in tools (no detection): \(baseline)")
        let elapsed = clock.measure {
            for line in transcript {
                for case .event(.tool(let tool)) in mapper.consume(line) where tool.state == .completed {
                    if index.reference(forToolNamed: tool.name, callID: tool.id) != nil { detected += 1 }
                }
            }
        }
        try require(detected == 200, "Detection finds every interactive call: \(detected)")
        try require(elapsed < .seconds(2), "Detecting 10,000 MCP tool calls stays fast: \(elapsed)")
        print("BENCH detection over 20,000 transcript lines (10,000 MCP calls): \(elapsed)")
        let tools = RuntimeJSON.array((0..<2_000).map { ["name": .string("tool\($0)"), "_meta": ["ui": ["resourceUri": .string("ui://s/\($0)")]]] })
        let big: RuntimeJSON = ["mcpServers": [["name": "big", "tools": tools]]]
        var built = McpAppToolIndex()
        let indexTime = clock.measure { built = McpAppToolIndex(status: big) }
        try require(built.tools.count == 2_000 && indexTime < .seconds(1), "Indexing 2,000 tools stays fast: \(indexTime)")
        print("BENCH index of 2,000 tools: \(indexTime)")
        let request: RuntimeJSON = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "refresh", "arguments": ["a": "b"]]]
        let message = String(decoding: try request.data(), as: UTF8.self)
        let decodeTime = clock.measure { for _ in 0..<20_000 { _ = McpAppBridge.decode(message) } }
        try require(decodeTime < .seconds(2), "Decoding 20,000 bridge messages stays fast: \(decodeTime)")
        print("BENCH 20,000 bridge messages decoded: \(decodeTime)")
        let policyMeta: RuntimeJSON = ["ui": ["csp": ["connectDomains": .array((0..<32).map { .string("https://h\($0).example.com") })]]]
        let policyTime = clock.measure { for _ in 0..<500 { _ = McpAppPolicy(resourceMeta: policyMeta) } }
        try require(policyTime < .seconds(2), "Building 500 policies stays fast: \(policyTime)")
        print("BENCH 500 CSP assemblies (32 domains): \(policyTime)")
    }

    static func messageEncoding() throws {
        let reference = McpAppReference(server: "demo", tool: "show", resourceURI: "ui://demo/w.html", callID: "c")
        let message = SessionMessage(id: "tool:c", kind: .tool, text: "x", title: "mcp__demo__show", toolState: .completed, app: reference)
        let decoded = try JSONDecoder().decode(SessionMessage.self, from: JSONEncoder().encode(message))
        try require(decoded == message && decoded.presentation == .app(reference), "The reference survives the wire and picks the card presentation")
        let legacy = try JSONDecoder().decode(SessionMessage.self, from: Data("{\"id\":\"a\",\"kind\":\"tool\",\"text\":\"t\"}".utf8))
        try require(legacy.app == nil && legacy.presentation == .tool, "Messages without a reference still decode")
        let items = SessionTranscriptItem.items(from: [message, SessionMessage(id: "tool:d", kind: .tool, text: "y", title: "mcp__demo__show", app: reference)])
        try require(items.count == 2, "Interactive cards are never folded into a tool group")
        print("PASS MCP Apps message encoding")
    }
}

actor EventLog {
    private(set) var events: [AgentRuntimeEvent] = []

    func append(_ event: AgentRuntimeEvent) {
        events.append(event)
    }

    func waitFor<T: Sendable>(_ find: @Sendable ([AgentRuntimeEvent]) -> T?) async throws -> T {
        for _ in 0..<500 {
            if let found = find(events) { return found }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw NSError(domain: "Timed out waiting for an event: \(events)", code: 1)
    }
}

extension McpAppTests {
    static func runtimeEndToEnd() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "heka-claude-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["fake-claude-app.py", "mcp-app-status.json", "mcp-app-resource.json", "mcp-app.jsonl"] {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "Tests/fixtures/runtime/claude/\(name)"), to: folder.appending(path: name))
        }
        let executable = folder.appending(path: "fake-claude-app.py")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let runtime = ClaudeRuntime(executableName: executable.path, initializeTimeout: .seconds(20))
        let log = EventLog()
        let collector = Task { for await event in runtime.events { await log.append(event) } }
        _ = try await runtime.start(AgentRuntimeStart(directory: folder.path))
        try await runtime.send("show it")
        let tool: AgentRuntimeTool = try await log.waitFor { events in
            events.compactMap { if case .tool(let tool) = $0, tool.state == .completed, tool.app != nil { tool } else { nil } }.first
        }
        try require(tool.app == McpAppReference(server: "demo", tool: "show", resourceURI: "ui://demo/w.html", callID: "toolu_017Gi8FLPmpjHXHomL9VVneg"),
                    "The completed tool call carries its app reference: \(String(describing: tool.app))")
        let completions = await log.events.compactMap { if case .tool(let tool) = $0, tool.state == .completed { tool } else { nil } }
        try require(completions.count == 1, "The completed call is reported once, with its reference")
        guard let reference = tool.app else { throw NSError(domain: "No reference", code: 1) }

        let document = try await runtime.loadApp(reference)
        try require(document.html.contains("ui/initialize") && document.input == ["n": 7] && document.result?["structuredContent"] == ["value": 42],
                    "The document carries the resource, the call input and its result: \(document)")
        try require(document.policy.contentSecurityPolicy.contains("connect-src 'self' https://example.com"), "The resource policy is applied")
        var missing = reference
        missing = McpAppReference(server: missing.server, tool: missing.tool, resourceURI: "ui://demo/missing.html", callID: missing.callID)
        do {
            _ = try await runtime.loadApp(missing)
            throw NSError(domain: "A missing resource opened", code: 1)
        } catch McpAppError.failed(let message) {
            try require(message.contains("not found"), "The server's error reaches the user: \(message)")
        }
        let forgotten = McpAppReference(server: "demo", tool: "show", resourceURI: "ui://demo/w.html", callID: "toolu_unknown")
        let withoutData = try await runtime.loadApp(forgotten)
        try require(withoutData.result == nil && withoutData.notices.contains { $0.contains("no longer available") }, "A call that left the cache opens without data and says so")

        let startedBefore = await log.events.filter { if case .turnStarted = $0 { true } else { false } }.count
        let allowed = Task { try await runtime.callAppTool(reference, tool: "refresh", arguments: ["a": 1]) }
        let approval: AgentApproval = try await log.waitFor { events in
            events.compactMap { if case .approvalRequested(let approval) = $0 { approval } else { nil } }.first
        }
        try require(approval.detail?.contains("interactive view") == true, "The tool call from a view is approved by the user like any other")
        let startedDuring = await log.events.filter { if case .turnStarted = $0 { true } else { false } }.count
        try require(startedDuring == startedBefore, "An approval asked by a view does not start a turn")
        try await runtime.respond(to: approval.id, with: .decision(.allowOnce))
        let result = try await allowed.value
        try require(result["content"]?.array?.first?["text"]?.string == "called with {\"a\": 1}" && result["structuredContent"] == ["ok": true], "The approved call returns its result: \(result)")

        let denied = Task { try await runtime.callAppTool(reference, tool: "plain", arguments: [:]) }
        let second: AgentApproval = try await log.waitFor { events in
            events.compactMap { if case .approvalRequested(let approval) = $0 { approval } else { nil } }.first { $0.id != approval.id }
        }
        try require(second.decisions == [.allowOnce, .deny], "A view's call can never be remembered for the session")
        try await runtime.respond(to: second.id, with: .decision(.deny))
        do {
            _ = try await denied.value
            throw NSError(domain: "A denied call ran", code: 1)
        } catch McpAppError.failed(let message) {
            try require(message.contains("did not allow"), "A refusal is reported to the view: \(message)")
        }

        let silent = Task { try await runtime.callAppTool(reference, tool: "refresh", arguments: ["silent": true]) }
        let third: AgentApproval = try await log.waitFor { events in
            events.compactMap { if case .approvalRequested(let approval) = $0 { approval } else { nil } }.first { $0.id != approval.id && $0.id != second.id }
        }
        try require(third.id.hasPrefix("view-"), "Heka asks itself, even when the agent would not (bypass mode, allow rules): \(third.id)")
        try await runtime.respond(to: third.id, with: .decision(.allowOnce))
        let silentResult = try await silent.value
        try require(silentResult["content"]?.array?.first?["text"]?.string == "ran silently", "An approved call runs when the agent asks nothing: \(silentResult)")

        let refused = Task { try await runtime.callAppTool(reference, tool: "refresh", arguments: ["silent": true, "again": true]) }
        let fourth: AgentApproval = try await log.waitFor { events in
            events.compactMap { if case .approvalRequested(let approval) = $0 { approval } else { nil } }.first { ![approval.id, second.id, third.id].contains($0.id) }
        }
        refused.cancel()
        do {
            _ = try await refused.value
            throw NSError(domain: "A cancelled call ran", code: 1)
        } catch McpAppError.failed {
        }
        let withdrawn: String = try await log.waitFor { events in
            events.compactMap { if case .approvalResolved(let id) = $0, id == fourth.id { id } else { nil } }.first
        }
        try require(withdrawn == fourth.id, "Releasing the view withdraws its pending approval card")

        for name in ["modelonly", "nonexistent"] {
            do {
                _ = try await runtime.callAppTool(reference, tool: name, arguments: [:])
                throw NSError(domain: "\(name) was callable", code: 1)
            } catch let error as McpAppError {
                try require(error == .toolRefused(name), "A view may only call tools visible to it: \(error)")
            }
        }
        let requests = try String(contentsOf: folder.appending(path: "requests.log"), encoding: .utf8)
        try require(requests.components(separatedBy: "\"mcp_call\"").count == 3, "Only the two approved calls reached the CLI")
        try require(requests.components(separatedBy: "\"mcp_status\"").count == 3, "The tool list is fetched once, then again only for a tool it does not know")
        await runtime.stop()
        _ = await collector.value
        print("PASS MCP Apps through the Claude runtime")
    }
}
