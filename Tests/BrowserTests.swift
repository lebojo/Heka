import Foundation

enum BrowserTests {
    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw WorkspaceError(message: "FAIL: " + message) }
    }

    static func normalize(_ input: String) -> String? { try? WebAddress.normalize(input).absoluteString }

    static func failure(_ input: String) -> WebAddress.Failure? {
        do { _ = try WebAddress.normalize(input); return nil } catch { return error as? WebAddress.Failure }
    }

    static func addresses() throws {
        try require(normalize("localhost:3000") == "http://localhost:3000", "A bare localhost port gets http")
        try require(normalize("  127.0.0.1:8080/app?x=1#top ") == "http://127.0.0.1:8080/app?x=1#top", "A loopback IP keeps its path and gets http")
        try require(normalize("app.localhost") == "http://app.localhost" && normalize("[::1]:5173") == "http://[::1]:5173", "Loopback names and IPv6 get http")
        try require(normalize("example.com") == "https://example.com" && normalize("example.com:8443/x") == "https://example.com:8443/x", "A public host gets https")
        try require(normalize("https://Example.com/A") == "https://Example.com/A" && normalize("http://localhost:3000/") == "http://localhost:3000/", "A full URL is kept")
        try require(normalize("myserver:3000") == "https://myserver:3000", "A single-label host needs a port to be an address")
        try require(failure("") == .empty && failure("   ") == .empty, "An empty address is refused")
        try require(failure("hello") == .notAnAddress("hello") && failure("how do I center a div") != nil, "A search is an error, not a web search")
        try require(failure("file:///etc/passwd") == .localFile && failure("FILE:///x") == .localFile, "Local files are refused")
        try require(failure("javascript:alert(1)") == .unsupportedScheme("javascript") && failure("data:text/html,hi") == .unsupportedScheme("data")
                    && failure("ftp://host/x") == .unsupportedScheme("ftp") && failure("mailto:a@b.c") == .unsupportedScheme("mailto"), "Other schemes are refused")
        try require(failure("http:/localhost") != nil && failure("http://") != nil, "A malformed URL is refused")
        try require(failure(String(repeating: "a", count: 3000) + ".com") == .tooLong, "An oversized address is refused")
        try require(WebAddress.isLoopback("localhost") && WebAddress.isLoopback("127.0.0.2") && WebAddress.isLoopback("[::1]") && WebAddress.isLoopback("a.localhost")
                    && !WebAddress.isLoopback("localhost.evil.com") && !WebAddress.isLoopback("127.evil.com") && !WebAddress.isLoopback("127.0.0.1.evil.com") && !WebAddress.isLoopback("example.com"), "Loopback detection is exact")
        try require(WebAddress.persistable("https://user:pw@example.com:8443/a/b?token=1&x=2#frag") == "https://example.com:8443/a/b", "Only scheme, host, port and path are persisted: \(WebAddress.persistable("https://user:pw@example.com:8443/a/b?token=1&x=2#frag"))")
        try require(WebAddress.persistable("http://localhost:3000/") == "http://localhost:3000/" && WebAddress.persistable("") == "", "A plain address is unchanged")
        try require(WebAddress.isTrustedLoopback("localhost") && WebAddress.isTrustedLoopback("127.0.0.1") && !WebAddress.isTrustedLoopback("example.com"), "Literal loopback hosts are trusted")
        try require(!WebAddress.isTrustedLoopback("app.localhost") && !WebAddress.isTrustedLoopback("app.localhost", resolved: ["93.184.216.34"])
                    && !WebAddress.isTrustedLoopback("app.localhost", resolved: ["127.0.0.1", "10.0.0.5"]) && WebAddress.isTrustedLoopback("app.localhost", resolved: ["127.0.0.1", "::1"]), "A .localhost name is trusted only when every address is loopback")
        try require(WebAddress.title(of: "http://localhost:3000/a") == "localhost" && WebAddress.title(of: "") == String(localized: "Browser"), "A pane is titled by its host")
        print("PASS browser addresses")
    }

    static func selections() throws {
        let page = URL(string: "http://localhost:3000/x")
        let body = #"{"kind":"select","tag":"DIV","selector":"main > div.card","html":"<div class=\"card\">Hi</div>","styles":{"color":"red","display":"block","evil":"x","width":""}}"#
        guard case .select(let chosen) = try DesignSelection.decode(body, pageURL: page) else { throw WorkspaceError(message: "FAIL: A selection decodes") }
        try require(chosen.tag == "div" && chosen.selector == "main > div.card" && !chosen.isHTMLTruncated && chosen.pageURL == "http://localhost:3000/x", "A selection keeps its fields")
        try require(chosen.styles == [.init(name: "display", value: "block"), .init(name: "color", value: "red")], "Only curated, non-empty styles are kept, in a fixed order")
        let block = chosen.agentBlock
        try require(block.contains("Selector: main > div.card") && block.contains("```html") && block.contains("color: red;"), "The agent block names the page, selector, HTML and styles")
        try require(try DesignSelection.decode(#"{"kind":"exit"}"#, pageURL: nil) == .exit, "Escape exits Design Mode")

        let huge = String(repeating: "x", count: 20_000)
        let long = #"{"kind":"select","tag":"p","selector":"\#(huge)","html":"\#(huge)","styles":{"color":"\#(huge)"}}"#
        guard case .select(let capped) = try DesignSelection.decode(long, pageURL: nil) else { throw WorkspaceError(message: "FAIL: A long selection decodes") }
        try require(capped.html.count == DesignSelection.maximumHTMLCharacters && capped.isHTMLTruncated && capped.selector.count == DesignSelection.maximumSelectorCharacters
                    && capped.styles[0].value.count == DesignSelection.maximumValueCharacters, "Everything from the page is size-capped")
        try require(throwsFailure(String(repeating: " ", count: DesignSelection.maximumPayloadBytes + 1)) == .tooLarge, "An oversized payload is refused before decoding")
        try require(throwsFailure("not json") == .malformed && throwsFailure(#"{"kind":"select"}"#) == .malformed && throwsFailure(#"{"kind":"select","tag":"!!","selector":"a","html":"b"}"#) == .malformed
                    && throwsFailure(#"{"kind":"other"}"#) == .malformed, "Malformed payloads are refused")
        try require((try? DesignSelection.decode(["kind": "select"], pageURL: nil)) == nil, "A non-string body is refused")
        let fenced = #"{"kind":"select","tag":"pre","selector":"pre","html":"```js\nx\n```"}"#
        guard case .select(let withFence) = try DesignSelection.decode(fenced, pageURL: nil) else { throw WorkspaceError(message: "FAIL: A fenced selection decodes") }
        try require(withFence.agentBlock.contains("````html"), "HTML containing a code fence cannot close the agent block")
        let controls = #"{"kind":"select","tag":"p","selector":"a\u0000b","html":"x\u001b[31my\r"}"#
        guard case .select(let clean) = try DesignSelection.decode(controls, pageURL: nil) else { throw WorkspaceError(message: "FAIL: A selection with control characters decodes") }
        try require(clean.selector == "ab" && clean.html == "x[31my", "Control characters from the page are dropped")
        print("PASS design selections")
    }

    private static func throwsFailure(_ body: String) -> DesignSelection.Failure? {
        do { _ = try DesignSelection.decode(body, pageURL: nil); return nil } catch { return error as? DesignSelection.Failure }
    }

    static func failures() throws {
        func make(_ code: Int, domain: String = NSURLErrorDomain) -> BrowserFailure? {
            BrowserFailure(NSError(domain: domain, code: code), url: URL(string: "http://localhost:3000/"))
        }
        try require(make(NSURLErrorCannotConnectToHost) == .refused(host: "localhost:3000") && make(NSURLErrorCannotConnectToHost)?.isRefused == true, "Connection refused names host and port")
        try require(make(NSURLErrorCannotFindHost) == .dns(host: "localhost") && make(NSURLErrorNotConnectedToInternet) == .offline && make(NSURLErrorTimedOut) == .timedOut(host: "localhost:3000"), "DNS, offline and timeouts are told apart")
        guard case .tls = make(NSURLErrorServerCertificateUntrusted) else { throw WorkspaceError(message: "FAIL: A bad certificate is a TLS failure") }
        try require(make(NSURLErrorUserCancelledAuthentication) == .authenticationRequired(host: "localhost:3000"), "A declined sign-in is an authentication state")
        try require(make(NSURLErrorCancelled) == nil && make(102, domain: "WebKitErrorDomain") == nil, "A cancelled or interrupted load is not an error page")
        guard case .other = make(NSURLErrorBadServerResponse) else { throw WorkspaceError(message: "FAIL: Other errors keep their message") }
        print("PASS browser failures")
    }

    static func coding() throws {
        let id = UUID()
        let pane = TerminalLayout.pane(LayoutPane(id: id, content: .browser(BrowserPane(url: "http://localhost:3000"))))
        let layout = TerminalLayout.split(.horizontal, [.terminal(UUID()), pane])
        let data = try JSONEncoder().encode(layout)
        try require(try JSONDecoder().decode(TerminalLayout.self, from: data) == layout, "A browser pane round-trips")
        try require(String(decoding: data, as: UTF8.self).contains(#""kind":"browser""#) && String(decoding: data, as: UTF8.self).contains(#""version":1"#), "A browser pane is saved with its kind and version")
        let future = #"{"pane":{"id":"\#(id)","kind":"browser","version":2,"payload":{"url":"http://a","zoom":2}}}"#
        guard case .unsupported(let kept) = try JSONDecoder().decode(TerminalLayout.self, from: Data(future.utf8)).pane(id)?.content, kept.kind == "browser", kept.version == 2 else {
            throw WorkspaceError(message: "FAIL: A newer browser pane is kept as a placeholder")
        }
        let broken = #"{"pane":{"id":"\#(id)","kind":"browser","version":1,"payload":{"link":"x"}}}"#
        guard case .unsupported = try JSONDecoder().decode(TerminalLayout.self, from: Data(broken.utf8)).pane(id)?.content else {
            throw WorkspaceError(message: "FAIL: A malformed browser payload does not lose the layout")
        }
        let moved = pane.replacingPane(id, with: .browser(BrowserPane(url: "http://localhost:4000")))
        try require(moved.pane(id)?.content == .browser(BrowserPane(url: "http://localhost:4000")) && moved.pane(id)?.id == id, "A pane keeps its id when its address changes")
        try require(layout.withoutPanes != nil && layout.withoutPanes?.panes.isEmpty == true, "The phone does not see browser panes")
        try require(PaneContent.browser(BrowserPane(url: "http://localhost:3000/a")).title == "localhost" && PaneContent.browser(BrowserPane(url: "")).path == nil, "A browser pane is titled by its host")
        print("PASS browser pane coding")
    }

    static func commands() throws {
        let worktree = UUID(), project = UUID(), pane = UUID()
        let environment = ["HEKA_PROJECT_ID": project.uuidString, "HEKA_WORKTREE_ID": worktree.uuidString]
        func parse(_ arguments: [String]) throws -> BridgeRequest {
            try AgentCLI.parse(arguments, environment: environment, currentDirectory: "/work/tree")
        }
        func message(_ arguments: [String]) -> String? {
            do { _ = try parse(arguments); return nil } catch { return error.localizedDescription }
        }
        let open = try parse(["browser", "open", "--url", "localhost:3000"])
        try require(open.action == "browser.open" && open.url == "http://localhost:3000" && open.worktreeID == worktree && open.projectID == project, "browser open normalizes the address and keeps the caller's worktree")
        let other = UUID()
        let targeted = try parse(["browser", "open", "--url", "example.com", "--worktree", other.uuidString])
        try require(targeted.worktreeID == other && targeted.projectID == nil, "--worktree replaces the caller's context")
        try require(try parse(["browser", "list"]).action == "browser.list", "browser list needs no argument")
        let navigate = try parse(["browser", "navigate", "--pane", pane.uuidString, "--url", "https://example.com/a"])
        try require(navigate.action == "browser.navigate" && navigate.paneID == pane && navigate.url == "https://example.com/a", "browser navigate takes a pane and an address")
        for action in ["reload", "read", "close"] { try require(try parse(["browser", action, "--pane", pane.uuidString]).action == "browser." + action, "browser \(action) takes a pane") }
        let shot = try parse(["browser", "screenshot", "--pane", pane.uuidString, "--output", "out/page.png"])
        try require(shot.path == "/work/tree/out/page.png", "A relative screenshot path is resolved against the current folder")
        let eval = try parse(["browser", "eval", "--pane", pane.uuidString, "--", "return", "document.title"])
        try require(eval.action == "browser.eval" && eval.text == "return document.title", "browser eval takes the script after --")
        try require(message(["browser", "open"]) != nil && message(["browser", "navigate", "--url", "a.com"]) != nil && message(["browser", "read"]) != nil, "Missing arguments are explained")
        try require(message(["browser", "open", "--url", "file:///etc/passwd"]) == WebAddress.Failure.localFile.errorDescription, "A local file is refused at the command line")
        try require(message(["browser", "open", "--url", "hello"]) != nil && message(["browser", "read", "--pane", "x"]) == "Invalid pane UUID." && message(["browser", "open", "--url", "a.com", "--pane", "x"]) != nil
                    && message(["browser", "eval", "--pane", pane.uuidString]) != nil && message(["browser", "screenshot", "--pane", pane.uuidString]) != nil && message(["browser", "zoom"]) != nil,
                    "Invalid arguments are refused")
        let container = BridgeScope(environmentID: UUID(), pathMap: .identity)
        try require(container.browserRefusal == String(localized: "The browser belongs to this Mac: agents in a container environment cannot use it."), "A container caller is refused the browser")
        try require(BridgeScope.host.browserRefusal == nil && BridgeScope.workspace(UUID()).browserRefusal == nil, "This Mac and local workspaces keep the browser")
        print("PASS browser commands")
    }

    static func benchmark() throws {
        let clock = ContinuousClock()
        let normalizing = clock.measure { for index in 0..<10_000 { _ = try? WebAddress.normalize("localhost:\(3000 + index % 100)/path?q=\(index)") } }
        let styles = DesignSelection.curatedStyles.map { "\"\($0)\":\"value\"" }.joined(separator: ",")
        let body = #"{"kind":"select","tag":"DIV","selector":"main > div","html":"\#(String(repeating: "<p>x</p>", count: 800))","styles":{\#(styles)}}"#
        let decoding = clock.measure { for _ in 0..<1_000 { _ = try? DesignSelection.decode(body, pageURL: nil) } }
        print("BENCH browser: 10,000 address normalizations \(normalizing); 1,000 selection decodes (\(body.utf8.count) bytes) \(decoding)")
        try require(normalizing < .seconds(5) && decoding < .seconds(5), "Browser parsing stays fast")
        print("PASS browser benchmark")
    }
}
