import Foundation
import os

private let ed25519 = "AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"


@main struct SSHTests {
    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw WorkspaceError(message: "FAIL: " + message) }
    }

    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("heka-ssh-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try quoting()
        try validation()
        try transport()
        try failures()
        try probe()
        try tmuxNaming()
        try launchScripts(in: root.appendingPathComponent("launch", isDirectory: true))
        try hostKeys(in: root.appendingPathComponent("keys", isDirectory: true))
        try await connections(in: root.appendingPathComponent("connections", isDirectory: true))
        try modelCoding()
        try benchmark()
    }

    static func shell(_ script: String, environment: [String: String] = [:]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = environment.merging(["PATH": "/usr/bin:/bin"]) { first, _ in first }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func quoting() throws {
        let hostile = ["plain", "", "it's", "a b", "$(touch /tmp/x)", "`id`", "a;b", "a\nb", "-rf", "*", "\\", "\"", "'; rm -rf / #", "é ü", "tab\there"]
        let output = try shell("for a in \(SSHShell.line(hostile)); do printf '%s\\0' \"$a\"; done")
        let parts = output.split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init)
        try require(parts == hostile, "Hostile words survive one level of quoting: \(parts)")
        let nested = try shell("sh -c \(SSHShell.quote("for a in \(SSHShell.line(hostile)); do printf '%s\\0' \"$a\"; done"))")
        let nestedParts = nested.split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init)
        try require(nestedParts == hostile, "Hostile words survive nested quoting")
        print("PASS ssh quoting")
    }

    static func validation() throws {
        try require(SSHDestination.problem(destination: "user@host.example", port: nil) == nil, "A user@host is valid")
        try require(SSHDestination.problem(destination: "work-box", port: 2222) == nil, "A Host alias with a port is valid")
        try require(SSHDestination.problem(destination: "me@[::1]", port: nil) == nil, "An IPv6 literal is valid")
        try require(SSHDestination.problem(destination: "  ", port: nil) == .empty, "An empty host is refused")
        try require(SSHDestination.problem(destination: "-oProxyCommand=evil", port: nil) == .startsWithDash, "An option can’t be smuggled as a host")
        try require(SSHDestination.problem(destination: "a b", port: nil) == .invalidCharacter(" "), "Spaces are refused")
        try require(SSHDestination.problem(destination: "a;b", port: nil) == .invalidCharacter(";"), "Shell characters are refused")
        try require(SSHDestination.problem(destination: "host", port: 0) == .invalidPort && SSHDestination.problem(destination: "host", port: 70_000) == .invalidPort,
                    "Ports outside 1-65535 are refused")
        try require(SSHDestination.host(of: "me@box") == "box" && SSHDestination.host(of: "box") == "box", "The host is read after the user")
        try require(SSHRemotePath.normalized("/a/b/../c/./d") == "/a/c/d" && SSHRemotePath.normalized("/..") == "/", "Remote paths are normalized lexically")
        try require(SSHRemotePath.normalized("relative") == nil && SSHRemotePath.normalized("/a\nb") == nil && SSHRemotePath.normalized("/a\0b") == nil,
                    "Relative paths and control characters are refused")
        try require(SSHRemotePath.isInside("/home/dev/x/../p", "/home/dev") && !SSHRemotePath.isInside("/home/devil", "/home/dev")
                    && !SSHRemotePath.isInside("/home/dev/../root", "/home/dev"), "Containment is checked per component after normalizing")
        print("PASS ssh validation")
    }

    static func transport() throws {
        let transport = SSHTransport(spec: SSHSpec(destination: "me@box", port: 2200), controlDirectory: "/tmp/heka-ssh-501")
        let plain = transport.arguments(running: "true")
        try require(plain.contains("BatchMode=yes") && plain.contains("StrictHostKeyChecking=yes") && plain.contains("ControlMaster=auto"),
                    "Commands are non-interactive, strict about host keys and multiplexed")
        try require(!plain.contains("StrictHostKeyChecking=no") && !plain.contains("StrictHostKeyChecking=accept-new"), "Host keys are never accepted automatically")
        try require(plain.contains("ControlPath=/tmp/heka-ssh-501/%C") && plain.contains("ControlPersist=10m") && plain.contains("ServerAliveInterval=15"),
                    "The control socket sits in the private folder and keep-alives are on")
        try require(Array(plain.suffix(3)) == ["--", "me@box", "true"] && plain.contains("-p") && plain.contains("2200"), "The destination follows “--” and the port is passed")
        try require(!plain.contains("-tt"), "Plain commands have no terminal")
        let terminal = transport.arguments(running: "x", tty: true)
        try require(terminal.contains("-tt") && terminal.contains("none"), "Terminals force a tty and disable escape characters")
        let exit = transport.arguments(control: "exit")
        try require(exit.contains("-O") && exit.contains("exit") && exit.last == "me@box", "The master is stopped with -O exit")
        try require(transport.configurationArguments() == ["-G", "-p", "2200", "--", "me@box"], "Configuration is read with -G")
        let long = SSHControlDirectory.path(user: 501) + "/" + String(repeating: "a", count: 40)
        try require(long.utf8.count < 100, "The control path leaves room for ssh’s suffix within the socket limit")
        print("PASS ssh transport")
    }

    static func failures() throws {
        let host = "box"
        func kind(_ status: Int32?, _ message: String) -> SSHFailure { SSHFailure.classify(status: status, message: message, host: host) }
        try require(kind(255, "Host key verification failed.") == .hostKeyUnknown(host: host), "An unknown host key is detected")
        let changed = "@@@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @@@\nOffending ECDSA key in /Users/me/.ssh/known_hosts:3\nHost key verification failed."
        try require(kind(255, changed) == .hostKeyChanged(host: host), "A changed host key is detected before the generic message")
        try require(kind(255, "me@box: Permission denied (publickey).") == .authenticationFailed(host: host), "A refused key is detected")
        try require(kind(255, "ssh: Could not resolve hostname box: nodename nor servname provided") == .unreachable(host: host, detail: "ssh: Could not resolve hostname box: nodename nor servname provided"),
                    "An unknown name is unreachable")
        try require(kind(255, "ssh: connect to host box port 22: Connection refused").errorDescription?.contains("box") == true, "A refused port names the host")
        try require(kind(nil, "") == .timedOut(host: host), "No exit status means a timeout")
        try require(kind(1, "Permission denied") == .failed(host: host, detail: "Permission denied"), "A remote command’s own error is not an SSH failure")
        try require(SSHFailure.shellNotPOSIX(host: host).errorDescription?.contains("POSIX") == true, "The shell message explains the requirement")
        try require(SSHFailure.authenticationFailed(host: host).errorDescription?.contains("ssh-add") == true, "The authentication message tells how to test")
        print("PASS ssh error mapping")
    }

    static func probe() throws {
        let facts = try SSHProbe.parse(goodProbe, host: "box")
        try require(facts == SSHHostFacts(home: "/home/dev", system: "Linux", hasGit: true, tmuxPath: "/usr/bin/tmux") && facts.warnings.isEmpty, "A full probe is parsed")
        let bare = try SSHProbe.parse("HEKA-LOGIN 3\nHEKA-HOME=/root\nHEKA-SYSTEM=Darwin\nHEKA-GIT=0\nHEKA-TMUX=\n", host: "box")
        try require(!bare.hasGit && !bare.hasTmux && bare.warnings.count == 2, "Missing git and tmux are reported as warnings")
        do {
            _ = try SSHProbe.parse("HEKA-HOME=/root\n", host: "box")
            throw WorkspaceError(message: "FAIL: A non-POSIX shell must be refused")
        } catch let failure as SSHFailure { try require(failure == .shellNotPOSIX(host: "box"), "A shell that can’t compute is refused") }
        do {
            _ = try SSHProbe.parse("HEKA-LOGIN 3\nHEKA-HOME=relative\n", host: "box")
            throw WorkspaceError(message: "FAIL: A relative home must be refused")
        } catch is SSHFailure {}
        let hostile = try SSHProbe.parse("HEKA-LOGIN 3\nHEKA-HOME=/h\nHEKA-GIT=1\nHEKA-TMUX=relative/tmux\nnoise\n", host: "box")
        try require(hostile.tmuxPath == nil, "A tmux path that isn’t absolute is ignored")
        try require(SSHProbe.command.hasPrefix("echo \"HEKA-LOGIN $((1+2))\"; sh -c "), "The probe starts with an arithmetic check of the login shell")
        let local = try parseLocally()
        try require(local.system == "Darwin" && local.home == SSHRemotePath.normalized(NSHomeDirectory()) && local.hasGit, "The probe script really runs in a POSIX shell: \(local)")
        print("PASS ssh probe")
    }

    static func parseLocally() throws -> SSHHostFacts {
        try SSHProbe.parse(try shell(SSHProbe.command, environment: ["HOME": NSHomeDirectory()]), host: "local")
    }

    static func tmuxNaming() throws {
        let id = UUID()
        let name = SSHTmux.sessionName(for: id)
        try require(name == "heka-" + id.uuidString.lowercased() && SSHTmux.isHekaSession(name), "A terminal maps to one tmux session")
        try require(!SSHTmux.isHekaSession("main") && !SSHTmux.isHekaSession("heka-") && !SSHTmux.isHekaSession("heka-" + id.uuidString) && !SSHTmux.isHekaSession("heka-x;rm"),
                    "Only Heka’s own sessions are recognized")
        try require(SSHTmux.sessions(in: "main\n\(name)\nheka-bad\n") == [name], "Leftover sessions are filtered")
        try require(SSHTmux.hasNoSession("can't find session: heka-1") && SSHTmux.hasNoSession("no server running on /tmp/tmux-1/heka"), "A missing session is recognized")
        print("PASS ssh tmux naming")
    }

    static func launchScripts(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = folder.appendingPathComponent("log").path
        let tmux = folder.appendingPathComponent("tmux")
        try "#!/bin/sh\nfor a in \"$@\"; do printf '%s\\0' \"$a\"; done > \"$LOG\"\n".write(to: tmux, atomically: true, encoding: .utf8)
        let fakeShell = folder.appendingPathComponent("fakeshell")
        try "#!/bin/sh\nprintf '%s\\0' \"$@\" \"$PWD\" \"$HEKA_TERMINAL_ID\" \"$HEKA_PROJECT_ID\" \"$TERM_PROGRAM\" > \"$LOG\"\n".write(to: fakeShell, atomically: true, encoding: .utf8)
        for url in [tmux, fakeShell] { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
        let directory = folder.appendingPathComponent("it's a dir; $(x)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let terminalID = UUID(), projectID = UUID()
        let launch = SSHTerminalLaunch(directory: directory.path, command: ["echo", "a b", "it's"], keepsShell: false, terminalID: terminalID, projectID: projectID)
        let environment = ["LOG": log, "SHELL": fakeShell.path]

        func logged() throws -> [String] {
            let data = try String(contentsOfFile: log, encoding: .utf8)
            return data.split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init)
        }

        _ = try shell(launch.remoteCommand(tmux: false), environment: environment)
        var words = try logged()
        try require(words == ["-lc", "exec \"$@\"", "heka", "echo", "a b", "it's", directory.path, terminalID.uuidString, projectID.uuidString, "Heka"],
                    "Without tmux the command runs in the login shell with the folder and markers: \(words)")

        _ = try shell(launch.remoteCommand(tmux: true), environment: environment.merging(["PATH": folder.path + ":/usr/bin:/bin"]) { $1 })
        words = try logged()
        let session = SSHTmux.sessionName(for: terminalID)
        try require(Array(words.prefix(11)) == ["-u", "-L", "heka", "-f", "/dev/null", "new-session", "-A", "-s", session, "-c", directory.path],
                    "tmux gets a private socket, no user configuration and one named session: \(words)")
        try require(Array(words.suffix(6)) == [";", "set-option", "-t", "=" + session, "status", "off"], "The status line is switched off after attaching: \(words)")
        _ = try shell(words[11], environment: environment)
        let inner = try logged()
        try require(inner.first == "-lc" && inner.contains("a b") && inner.contains("it's") && inner.contains(directory.path), "The session’s command runs the same login script: \(inner)")

        let kept = SSHTerminalLaunch(directory: "/nonexistent", command: [], keepsShell: true, terminalID: terminalID)
        _ = try shell(kept.remoteCommand(tmux: false), environment: environment.merging(["HOME": folder.path]) { $1 })
        words = try logged()
        try require(words.first == "-l" && words.contains(folder.path), "An empty command opens a login shell, falling back to the home folder: \(words)")
        try require(SSHTmux.kill(session: session).contains("kill-session -t =\(session) "), "Closing kills exactly one session")

        let target = SSHTarget(environment: HekaEnvironment(id: UUID(), name: "Box", kind: .ssh(SSHSpec(destination: "box"))), spec: SSHSpec(destination: "box"),
                               transport: SSHTransport(spec: SSHSpec(destination: "box"), controlDirectory: "/tmp/x"),
                               facts: SSHHostFacts(home: "/home/dev", system: "Linux", hasGit: true, tmuxPath: nil))
        try require(target.remoteDirectory(forHost: "/m/env/home", placeholderHomes: ["/private/m/env/home", "/m/env/home"]) == "/home/dev"
                    && target.remoteDirectory(forHost: "/m/env/home/src/app", placeholderHomes: ["/private/m/env/home", "/m/env/home"]) == "/home/dev/src/app"
                    && target.remoteDirectory(forHost: "/m/env/home/../../etc", placeholderHomes: ["/private/m/env/home", "/m/env/home"]) == "/home/dev"
                    && target.remoteDirectory(forHost: "/elsewhere", placeholderHomes: ["/private/m/env/home", "/m/env/home"]) == "/home/dev", "Folders map under the remote home and never escape it")
        print("PASS ssh launch scripts")
    }

    static func hostKeys(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scan = "# box:22 SSH-2.0-OpenSSH_9.6\nbox ssh-ed25519 \(ed25519)\nbox ssh-ed25519 \(ed25519)\nbox evil;rm ssh-rsa AAAA\nbox ssh-rsa not*base64\n"
        let keys = SSHHostKeys.parseScan(scan, entry: "box")
        try require(keys.count == 1 && keys[0].line == "box ssh-ed25519 \(ed25519)" && keys[0].fingerprint.hasPrefix("SHA256:") && !keys[0].fingerprint.contains("="),
                    "Only well-formed, distinct keys are kept: \(keys)")
        try require(SSHHostKeys.parseScan(scan, entry: SSHHostKeys.entry(host: "box", port: 2222))[0].line.hasPrefix("[box]:2222 "), "A custom port uses the bracketed form")
        let configuration = "user me\nhostname real.example\nport 2200\nuserknownhostsfile ~/.ssh/known_hosts ~/.ssh/known_hosts2\n"
        let resolved = SSHHostKeys.resolve(configuration: configuration, home: "/Users/me")
        try require(resolved == SSHHostKeys.Resolved(host: "real.example", port: 2200, knownHostsPath: "/Users/me/.ssh/known_hosts",
                                                     knownHostsFiles: ["/Users/me/.ssh/known_hosts", "/Users/me/.ssh/known_hosts2"]), "ssh -G output is resolved: \(String(describing: resolved))")
        let aliased = SSHHostKeys.resolve(configuration: "hostname 10.0.0.5\nport 2200\nhostkeyalias box-prod\nglobalknownhostsfile /etc/ssh/ssh_known_hosts\n", home: "/h")
        try require(aliased?.entry == "box-prod" && aliased?.isProxied == false && aliased?.knownHostsFiles == ["/h/.ssh/known_hosts", "/etc/ssh/ssh_known_hosts"]
                    && SSHHostKeys.resolve(configuration: "hostname a\nport 2200\n", home: "/h")?.entry == "[a]:2200",
                    "HostKeyAlias names the known_hosts entry, and every known hosts file is checked: \(String(describing: aliased))")
        try require(SSHHostKeys.resolve(configuration: "hostname a\nproxyjump bastion\n", home: "/h")?.isProxied == true
                    && SSHHostKeys.resolve(configuration: "hostname a\nproxycommand nc %h %p\n", home: "/h")?.isProxied == true
                    && SSHHostKeys.resolve(configuration: "hostname a\nproxycommand none\n", home: "/h")?.isProxied == false
                    && SSHHostKeys.resolve(configuration: "hostname a\nhostkeyalias -oX\n", home: "/h") == nil, "A proxied host is detected and an option-like alias refused")
        try require(SSHHostKeys.resolve(configuration: "hostname -oProxyCommand=x\nport 22\n", home: "/h") == nil, "A resolved host that looks like an option is refused")
        let tokens = SSHHostKeys.resolve(configuration: "hostname a\nuserknownhostsfile /tmp/%h\n", home: "/h")
        try require(tokens?.unusableKnownHosts == "/tmp/%h", "A token path is reported as unusable instead of silently using the default file: \(String(describing: tokens))")
        try require(SSHHostKeys.resolve(configuration: "hostname a\nuserknownhostsfile none\n", home: "/h")?.unusableKnownHosts == "none", "UserKnownHostsFile none is reported too")
        let spaced = SSHHostKeys.resolve(configuration: "hostname a\nuserknownhostsfile \"/Users/me/My Files/known hosts\" ~/.ssh/known_hosts2\n", home: "/h")
        try require(spaced?.knownHostsPath == "/Users/me/My Files/known hosts" && spaced?.unusableKnownHosts == nil, "A quoted path with spaces is one file: \(String(describing: spaced))")
        try require(SSHHostKeys.words(#"a\ b 'c d' "e \"f\"" g"#) == ["a b", "c d", #"e "f""#, "g"] && SSHHostKeys.words("   ") == [], "Quotes and escapes are read")
        let file = folder.appendingPathComponent(".ssh/known_hosts").path
        try SSHHostKeys.append(keys, to: file)
        try SSHHostKeys.append(keys, to: file)
        let text = try String(contentsOfFile: file, encoding: .utf8)
        try require(text == "box ssh-ed25519 \(ed25519)\n", "The key is written once: \(text)")
        let mode = (try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int) ?? 0
        try require(mode & 0o077 == 0, "The new known_hosts file is private")
        try "other ssh-rsa AAAA".write(toFile: file, atomically: true, encoding: .utf8)
        try SSHHostKeys.append(keys, to: file)
        try require(try String(contentsOfFile: file, encoding: .utf8) == "other ssh-rsa AAAA\nbox ssh-ed25519 \(ed25519)\n", "A missing final newline is repaired and existing lines are kept")
        print("PASS ssh host keys")
    }

    @MainActor static func connections(in folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let environment = HekaEnvironment(id: UUID(), name: "Box", kind: .ssh(SSHSpec(destination: "me@box")))
        let knownHosts = folder.appendingPathComponent("known_hosts").path
        let mode = OSAllocatedUnfairLock(initialState: "ok")
        let runner = FakeSSHRunner { call in
            if call.executable == "ssh-keyscan" { return result(0, "box ssh-ed25519 \(ed25519)\n") }
            if call.executable == "ssh-keygen" { return result(((try? String(contentsOfFile: call.arguments[3], encoding: .utf8)) ?? "").contains("box ") ? 0 : 1) }
            if call.arguments.first == "-G" { return result(0, "hostname box\nport 22\nuserknownhostsfile \(knownHosts)\n") }
            if call.arguments.contains("-O") { return result(0) }
            switch mode.withLock({ $0 }) {
            case "ok": return result(0, goodProbe)
            case "auth": return result(255, message: "me@box: Permission denied (publickey).")
            case "unknown": return result(255, message: "Host key verification failed.")
            case "changed": return result(255, message: "WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!\nHost key verification failed.")
            case "down": return result(0, "")
            case "hang": return result(nil)
            case "flaky": mode.withLock { $0 = "ok" }; return result(nil)
            default: return result(0, goodProbe)
            }
        }
        let targets = SSHTargets()
        let connections = SSHConnections(runner: runner, targets: targets, controlDirectory: { folder.path })
        let states = OSAllocatedUnfairLock(initialState: [EnvironmentState]())
        connections.stateChanged = { _, state in states.withLock { $0.append(state) } }
        connections.register([environment])
        try require(targets.isSSH(environment.id) && connections.status(of: environment.id) == .disconnected(nil), "A registered host starts disconnected")

        mode.withLock { $0 = "auth" }
        do {
            try await connections.connect(environment)
            throw WorkspaceError(message: "FAIL: authentication failure must throw")
        } catch let failure as SSHFailure { try require(failure == .authenticationFailed(host: "box"), "Authentication failure is reported") }
        try require(connections.status(of: environment.id) == .failed(.authenticationFailed(host: "box")) && targets.target(for: environment.id) == nil, "No target after a failure")

        mode.withLock { $0 = "changed" }
        let callsBefore = runner.calls.count
        do { try await connections.connect(environment) } catch let failure as SSHFailure { try require(failure == .hostKeyChanged(host: "box"), "A changed key is refused") }
        try require(!runner.calls.dropFirst(callsBefore).contains { $0.executable == "ssh-keyscan" }, "A changed key never offers to trust a new one")

        mode.withLock { $0 = "unknown" }
        do { try await connections.connect(environment) } catch let failure as SSHFailure { try require(failure.isHostKeyUnknown, "An unknown key is reported") }
        guard case .untrusted(let challenge) = connections.status(of: environment.id) else { throw WorkspaceError(message: "FAIL: expected an untrusted status") }
        try require(challenge.keys.count == 1 && challenge.knownHostsPath == knownHosts, "The fingerprint to check is offered")
        try require(!FileManager.default.fileExists(atPath: knownHosts), "Nothing is trusted before the user accepts")
        try connections.trustHostKey(of: environment.id)
        try require(try String(contentsOfFile: knownHosts, encoding: .utf8).contains(ed25519), "Accepting writes the shown key")
        let scansBefore = runner.calls.filter { $0.executable == "ssh-keyscan" }.count
        do { try await connections.connect(environment) } catch let failure as SSHFailure {
            try require(failure == .hostKeyChanged(host: "box"), "A failed verification for a host already in known_hosts is a changed key, not a new one")
        }
        try require(runner.calls.filter { $0.executable == "ssh-keyscan" }.count == scansBefore, "A known host never offers to trust another key")
        mode.withLock { $0 = "ok" }
        let facts = try await connections.connect(environment)
        try require(facts.hasTmux && connections.status(of: environment.id) == .connected(facts) && targets.target(for: environment.id)?.facts == facts, "Connecting registers the target")
        try require(states.withLock { $0.contains(.running) && $0.contains(.starting) && $0.contains { if case .unavailable = $0 { true } else { false } } }, "Environment states follow the connection")

        let probes = runner.calls.filter { $0.remoteCommand == SSHProbe.command }.count
        _ = try await connections.connect(environment)
        try require(runner.calls.filter { $0.remoteCommand == SSHProbe.command }.count == probes, "Connecting while connected costs nothing")

        connections.connectionLost(environment.id)
        guard case .disconnected(let reason?) = connections.status(of: environment.id) else { throw WorkspaceError(message: "FAIL: expected a disconnected status") }
        try require(reason.contains("box") && targets.target(for: environment.id) == nil, "A lost connection says which host dropped")
        _ = try await connections.connect(environment)
        try require(connections.status(of: environment.id).facts != nil, "Reconnect works after a drop")

        await connections.disconnect(environment.id)
        try require(connections.status(of: environment.id) == .disconnected(nil) && runner.calls.last?.arguments.contains("exit") == true, "Disconnecting stops the master")

        let slow = FakeSSHRunner { call in call.arguments.contains("-O") ? result(0) : result(0, goodProbe) }
        slow.setDelay(.milliseconds(80))
        let parallel = SSHConnections(runner: slow, targets: SSHTargets(), controlDirectory: { folder.path })
        parallel.register([environment])
        async let first = parallel.connect(environment)
        async let second = parallel.connect(environment)
        _ = try await (first, second)
        try require(slow.calls.filter { $0.remoteCommand == SSHProbe.command }.count == 1, "Concurrent connects share one attempt")

        let raced = FakeSSHRunner { call in call.arguments.contains("-O") ? result(0) : result(0, goodProbe) }
        raced.setDelay(.milliseconds(60))
        let racing = SSHConnections(runner: raced, targets: SSHTargets(), controlDirectory: { folder.path })
        racing.register([environment])
        let attempt = Task { try? await racing.connect(environment) }
        try await Task.sleep(for: .milliseconds(20))
        _ = racing.dropConnection(environment.id, reason: "The address changed.")
        _ = await attempt.value
        try require(racing.status(of: environment.id) == .disconnected("The address changed.") && !racing.isConnecting(environment.id), "A connect that lands after a Disconnect or an address edit never marks the host Connected")

        mode.withLock { $0 = "down" }
        do { try await connections.connect(environment) } catch let failure as SSHFailure { try require(failure == .shellNotPOSIX(host: "box"), "A silent login shell is reported as not POSIX") }
        mode.withLock { $0 = "hang" }
        do { try await connections.connect(environment) } catch let failure as SSHFailure { try require(failure == .timedOut(host: "box"), "A hang is a timeout") }

        mode.withLock { $0 = "ok" }
        _ = try await connections.connect(environment)
        mode.withLock { $0 = "hang" }
        let before = runner.calls.count
        await connections.verifyAfterWake()
        try require(connections.status(of: environment.id) == .disconnected(String(localized: "The connection was lost while the Mac was asleep or offline.")) && runner.calls.count - before == 2,
                    "After sleep a dead connection is detected with a short command, retried once")

        mode.withLock { $0 = "ok" }
        _ = try await connections.connect(environment)
        mode.withLock { $0 = "flaky" }
        await connections.verifyAfterWake()
        try require(connections.status(of: environment.id).facts != nil, "A single failed probe does not mark a healthy host lost")
        mode.withLock { $0 = "hang" }
        let confirmed = await connections.confirmLoss(environment.id)
        try require(confirmed && connections.status(of: environment.id).facts == nil, "A tmux host is lost as soon as ssh exits with 255")

        mode.withLock { $0 = "ok" }
        _ = try await connections.connect(environment)
        let terminalID = UUID()
        await connections.closeSession(terminalID: terminalID, in: environment.id)
        try require(runner.calls.last?.remoteCommand == SSHTmux.kill(session: SSHTmux.sessionName(for: terminalID)), "Closing a terminal kills its tmux session")
        try require(connections.notices[environment.id] == nil, "A clean kill leaves no notice")

        let plain = HekaEnvironment(id: UUID(), name: "Plain", kind: .ssh(SSHSpec(destination: "plain")))
        let noTmux = FakeSSHRunner { call in call.arguments.contains("-O") ? result(0) : result(0, "HEKA-LOGIN 3\nHEKA-HOME=/home/p\nHEKA-GIT=1\nHEKA-TMUX=\n") }
        let plainConnections = SSHConnections(runner: noTmux, targets: SSHTargets(), controlDirectory: { folder.path })
        plainConnections.register([plain])
        _ = try await plainConnections.connect(plain)
        let count = noTmux.calls.count
        await plainConnections.closeSession(terminalID: terminalID, in: plain.id)
        try require(noTmux.calls.count == count, "Without tmux there is nothing to kill")
        let plainLost = await plainConnections.confirmLoss(plain.id)
        try require(!plainLost && plainConnections.status(of: plain.id).facts != nil, "An exit 255 on a host without tmux, while it still answers, is not a lost host")
        await plainConnections.disconnect(plain.id)
        await plainConnections.closeSession(terminalID: terminalID, in: plain.id)
        try require(plainConnections.notices[plain.id] == nil, "Closing a terminal of a host without tmux never says a tmux session keeps running")

        let bad = HekaEnvironment(id: UUID(), name: "Bad", kind: .ssh(SSHSpec(destination: "-oProxyCommand=x")))
        let badConnections = SSHConnections(runner: runner, targets: SSHTargets(), controlDirectory: { folder.path })
        badConnections.register([bad])
        let callsBeforeBad = runner.calls.count
        do { try await badConnections.connect(bad) } catch let failure as SSHFailure {
            try require(failure.errorDescription?.contains("-") == true && runner.calls.count == callsBeforeBad, "An invalid destination never reaches ssh")
        }
        print("PASS ssh connections")
    }

    static func modelCoding() throws {
        let environment = HekaEnvironment(id: UUID(), name: "Box", symbol: .server, kind: .ssh(SSHSpec(destination: "me@box", port: 2200)))
        let configuration = EnvironmentConfiguration(environments: [environment, HekaEnvironment(containerNamed: "C")])
        let decoded = try JSONDecoder().decode(EnvironmentConfiguration.self, from: JSONEncoder().encode(configuration))
        try require(decoded == configuration && decoded.environments[0].ssh?.port == 2200 && decoded.environments[0].isSSH && !decoded.environments[0].isContainer, "An SSH environment round-trips")
        let old = #"{"version":1,"environments":[{"id":"\#(UUID().uuidString)","name":"Old","kind":{"type":"container","container":{"containerName":"heka-env-1"}}}]}"#
        try require(try JSONDecoder().decode(EnvironmentConfiguration.self, from: Data(old.utf8)).environments[0].isContainer, "A file written before SSH hosts still decodes")
        let minimal = #"{"id":"\#(UUID().uuidString)","name":"M","kind":{"type":"ssh","ssh":{"destination":"box","port":"nope"}}}"#
        let spec = try JSONDecoder().decode(HekaEnvironment.self, from: Data(minimal.utf8)).ssh
        try require(spec == SSHSpec(destination: "box"), "A damaged optional field falls back instead of failing")
        let summary = EnvironmentSummary(environment: environment, state: .running)
        let summaryRoundTrip = try JSONDecoder().decode(EnvironmentSummary.self, from: JSONEncoder().encode(summary))
        try require(summaryRoundTrip.isSSH && !summaryRoundTrip.isContainer, "Summaries carry the SSH flag")
        let legacy = #"{"id":"\#(UUID().uuidString)","name":"L","isContainer":true,"state":{"running":{}},"activeAgents":0}"#
        try require(!(try JSONDecoder().decode(EnvironmentSummary.self, from: Data(legacy.utf8)).isSSH), "Summaries from older versions have no SSH flag")
        let unknown = #"{"version":1,"environments":[{"id":"\#(UUID().uuidString)","name":"Future","kind":{"type":"quantum"}}]}"#
        try require((try? JSONDecoder().decode(EnvironmentConfiguration.self, from: Data(unknown.utf8))) == nil, "An unknown kind fails the whole file, which the store then keeps read-only and unmodified")
        print("PASS ssh model coding")
    }

    static func benchmark() throws {
        let words = (0..<40).map { "argument-\($0) with 'quotes' and $vars" }
        let launch = SSHTerminalLaunch(directory: "/home/dev/it's", command: words, keepsShell: true, terminalID: UUID(), projectID: UUID(), worktreeID: UUID())
        let clock = ContinuousClock()
        let build = clock.measure { for _ in 0..<2000 { _ = launch.remoteCommand(tmux: true) } }
        let output = (0..<500).map { "HEKA-NOISE-\($0)" }.joined(separator: "\n") + "\n" + goodProbe
        let parse = clock.measure { for _ in 0..<2000 { _ = try? SSHProbe.parse(output, host: "box") } }
        print("BENCH ssh launch script (40 arguments, tmux): \(build / 2000) per command; probe parse (500 noise lines): \(parse / 2000)")
        fflush(stdout)
        try require(build / 2000 < .milliseconds(5) && parse / 2000 < .milliseconds(5), "Building a launch command and parsing the probe stay far below a millisecond each")
        print("PASS ssh benchmark")
    }
}
