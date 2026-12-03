import Foundation

extension CoreTests {
    static func repositoryCloneTests(root: URL, repository: URL) async throws {
        try repositoryCloneRequestTests(root: root)
        try repositoryCloneProgressTests()
        try repositoryCloneFailureTests()
        try await repositoryCloneServiceTests(root: root, repository: repository)
        try await repositoryCloneFilterTests(root: root)
    }

    private static func repositoryCloneRequestTests(root: URL) throws {
        let names = [
            "https://github.com/lebojo/Heka.git": "Heka",
            "https://github.com/lebojo/Heka/": "Heka",
            "git@github.com:lebojo/Heka.git": "Heka",
            "git@example.com:project.git": "project",
            "ssh://git@example.com:2222/team/tool.git": "tool",
            "ssh://example.com:2222": "example.com",
            "/Users/me/Projects/api/.git": "api",
            "~/Projects/bundle.bundle": "bundle",
            "  https://example.com/a/b  ": "b",
            "": "",
            "https://example.com/.git": "example.com",
        ]
        for (source, expected) in names {
            let name = RepositoryCloneRequest.suggestedName(for: source)
            try require(name == expected, "Suggest the folder name “\(expected)” for \(source), got “\(name)”")
        }
        print("PASS clone folder name suggestion")

        let valid = ["https://github.com/owner/repo.git", "http://host/repo", "ssh://git@host/repo.git", "git://host/repo",
                     "file:///tmp/repo", "git@github.com:owner/repo.git", "host:repo", "/Users/me/My Repo", "~/repo"]
        let invalid = ["", "   ", "repo", "-uhack", "ftp://host/repo", "https://", "https://host/a b", "owner/repo",
                       "https://host/repo\nmore", "git@host", "https:/host/repo"]
        for source in valid { try require(RepositoryCloneRequest.isValidSource(source), "Accept the clone source \(source)") }
        for source in invalid { try require(!RepositoryCloneRequest.isValidSource(source), "Reject the clone source \(source.debugDescription)") }
        try require(RepositoryCloneRequest.isValidName("Heka") && RepositoryCloneRequest.isValidName(".config")
                    && !RepositoryCloneRequest.isValidName("") && !RepositoryCloneRequest.isValidName("..")
                    && !RepositoryCloneRequest.isValidName("a/b") && !RepositoryCloneRequest.isValidName("-x"),
                    "Validate the clone folder name")
        let request = RepositoryCloneRequest(source: "  ~/repo ", parent: root, name: " Copy ")
        try require(request.source == "~/repo" && request.name == "Copy" && request.gitSource == NSHomeDirectory() + "/repo"
                    && request.destination.lastPathComponent == "Copy",
                    "Trim the request and expand a home-relative source")
        do {
            try RepositoryCloneRequest(source: "nope", parent: root, name: "x").validate()
            throw WorkspaceError(message: "FAIL: invalid clone source accepted")
        } catch let failure as RepositoryCloneFailure { try require(failure == .invalidSource, "An invalid source is reported as such") }
        print("PASS clone source validation")

        let home = root.appendingPathComponent("clone-home")
        let remembered = root.appendingPathComponent("clone-remembered")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try require(RepositoryCloneRequest.defaultParent(remembered: "", home: home) == home, "Default to the home folder without ~/Developer")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Developer"), withIntermediateDirectories: true)
        try require(RepositoryCloneRequest.defaultParent(remembered: remembered.path, home: home) == home.appendingPathComponent("Developer"),
                    "Prefer ~/Developer when the remembered folder is gone")
        try FileManager.default.createDirectory(at: remembered, withIntermediateDirectories: true)
        try require(RepositoryCloneRequest.defaultParent(remembered: remembered.path, home: home).path == remembered.path,
                    "Reuse the remembered destination folder")
        print("PASS clone default destination")
    }

    private static func repositoryCloneProgressTests() throws {
        try require(RepositoryCloneProgress(line: "Receiving objects:  45% (450/1000), 1.20 MiB | 2.00 MiB/s")
                    == RepositoryCloneProgress(phase: .receiving, percent: 45), "Parse received objects")
        try require(RepositoryCloneProgress(line: "remote: Counting objects: 100% (5/5), done.")
                    == RepositoryCloneProgress(phase: .preparing, percent: 100), "Parse remote preparation")
        try require(RepositoryCloneProgress(line: "Updating files:  12% (3/25)")?.phase == .checkingOut, "Parse the checkout")
        try require(RepositoryCloneProgress(line: "Cloning into 'Heka'...") == nil
                    && RepositoryCloneProgress(line: "remote: Enumerating objects: 5, done.") == nil
                    && RepositoryCloneProgress(line: "Unknown phase:  10% (1/10)") == nil, "Ignore lines without a known phase")
        let receivedAll = RepositoryCloneProgress(phase: .receiving, percent: 100).fraction
        let resolving = RepositoryCloneProgress(phase: .resolving, percent: 0).fraction
        try require(receivedAll == resolving && RepositoryCloneProgress(phase: .checkingOut, percent: 100).fraction == 1
                    && RepositoryCloneProgress(phase: .preparing, percent: 0).fraction == 0, "Phases add up to a single progress bar")

        var reader = RepositoryCloneProgressReader()
        try require(reader.read(Data("Cloning into 'x'...\nReceiving obj".utf8)) == nil, "Wait for a complete progress line")
        try require(reader.read(Data("ects:  10% (1/10)\rReceiving objects:  20% (2/10)\rReceiving".utf8))
                    == RepositoryCloneProgress(phase: .receiving, percent: 20), "Report the latest complete line across chunks")
        try require(reader.read(Data(" objects: 100% (10/10), done.\r\nResolving deltas:  50% (1/2)\r".utf8))
                    == RepositoryCloneProgress(phase: .resolving, percent: 50), "Read lines ended by CR LF")
        print("PASS clone progress")
    }

    private static func repositoryCloneFailureTests() throws {
        let progressNoise = "Cloning into 'repo'...\nremote: Counting objects:  50% (1/2)\rReceiving objects:  10% (1/10)\r"
        let cases: [(String, (RepositoryCloneFailure) -> Bool)] = [
            ("Cloning into 'repo'...\nremote: Invalid username or token.\nfatal: Authentication failed for 'https://github.com/o/r.git/'",
             { if case .authentication = $0 { true } else { false } }),
            ("fatal: could not read Username for 'https://github.com': terminal prompts disabled",
             { if case .authentication = $0 { true } else { false } }),
            ("git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.",
             { if case .authentication = $0 { true } else { false } }),
            ("remote: Repository not found.\nfatal: repository 'https://github.com/o/missing.git/' not found",
             { if case .repositoryNotFound = $0 { true } else { false } }),
            ("fatal: repository '/tmp/none' does not exist", { if case .repositoryNotFound = $0 { true } else { false } }),
            ("fatal: unable to access 'https://nohost.invalid/r.git/': Could not resolve host: nohost.invalid",
             { if case .unreachable = $0 { true } else { false } }),
            (progressNoise + "error: RPC failed; curl 92\nfatal: early EOF", { $0 == .git("error: RPC failed; curl 92\nfatal: early EOF") }),
        ]
        for (output, matches) in cases {
            let failure = RepositoryCloneFailure(gitOutput: output, destination: "~/Developer/repo")
            try require(matches(failure) && !failure.keepsClone, "Classify the clone failure: \(output)")
            try require(failure.localizedDescription.contains("fatal") || failure.localizedDescription.contains("Permission"),
                        "Keep Git’s own explanation in the message")
            try require(!failure.localizedDescription.contains("Receiving objects"), "Drop progress lines from the message")
        }

        let transfer = "remote: Enumerating objects: 100, done.\nremote: Counting objects: 100, done.\n"
            + "remote: Total 100 (delta 5), reused 90 (delta 2), pack-reused 0\nTotal 3 (delta 0), reused 0 (delta 0)\nfatal: early EOF"
        try require(RepositoryCloneFailure.details(in: transfer) == "fatal: early EOF", "Drop Git’s transfer counts from the message")

        let checkout = "Cloning into 'repo'...\ndone.\nerror: external filter 'git-lfs filter-process' failed\n"
            + "fatal: model.bin: smudge filter lfs failed\nwarning: Clone succeeded, but checkout failed.\n"
            + "You can inspect what was checked out with 'git status'\nand retry with 'git restore --source=HEAD :/'\n"
        let checkoutFailure = RepositoryCloneFailure(gitOutput: checkout, destination: "~/Developer/repo")
        try require(checkoutFailure == .checkoutFailed(path: "~/Developer/repo",
                                                       details: "error: external filter 'git-lfs filter-process' failed\nfatal: model.bin: smudge filter lfs failed")
                    && checkoutFailure.keepsClone, "Recognize a clone whose checkout failed, even when a filter reports a missing file")
        try require(checkoutFailure.localizedDescription.contains("~/Developer/repo"), "Name the kept folder in the message")

        var reader = RepositoryCloneProgressReader()
        var stream = Data("Cloning into 'repo'...\n".utf8)
        for count in 1...4052 { stream.append(Data("Receiving objects:  \(count * 100 / 9000)% (\(count)/9000)\r".utf8)) }
        stream.append(Data("remote: Enumerating objects: 9000, done.\nerror: RPC failed; curl 18 transfer closed\nfetch-pack: unexpected disconnect\nfatal: early EOF\n".utf8))
        let tail = String(decoding: stream.suffix(4096), as: UTF8.self)
        try require(!tail.hasPrefix("Receiving objects"), "The fixture cuts a progress update at the start of the captured tail")
        for start in stride(from: 0, to: stream.count, by: 1000) { _ = reader.read(stream.subdata(in: start..<min(start + 1000, stream.count))) }
        try require(RepositoryCloneFailure(gitOutput: reader.output, destination: "~/repo")
                    == .git("error: RPC failed; curl 18 transfer closed\nfetch-pack: unexpected disconnect\nfatal: early EOF"),
                    "Explain a failure from complete standard error lines, without cut progress updates")
        print("PASS clone failure classification")
    }

    private static func repositoryCloneServiceTests(root: URL, repository: URL) async throws {
        let fm = FileManager.default
        let parent = root.appendingPathComponent("Clones")
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)

        let cloned = try await RepositoryCloneService.clone(RepositoryCloneRequest(source: repository.path, parent: parent, name: "API copy")) { _ in }
        try require(cloned.lastPathComponent == "API copy" && fm.fileExists(atPath: cloned.appendingPathComponent(".git").path),
                    "Clone a local repository into the chosen folder")
        let head = try await GitService.read(["log", "-1", "--format=%s"], at: cloned.path)
        try require(head == "Fixture", "The clone contains the source history")

        let existing = parent.appendingPathComponent("Existing")
        try fm.createDirectory(at: existing, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: existing.appendingPathComponent("notes.txt"))
        do {
            _ = try await RepositoryCloneService.clone(RepositoryCloneRequest(source: repository.path, parent: parent, name: "Existing")) { _ in }
            throw WorkspaceError(message: "FAIL: non-empty destination accepted")
        } catch let failure as RepositoryCloneFailure {
            try require(failure == .destinationExists(name: "Existing", parent: parent.path.abbreviatingHome), "Reject a non-empty destination")
        }
        try require(fm.fileExists(atPath: existing.appendingPathComponent("notes.txt").path), "A rejected destination is left untouched")

        let empty = parent.appendingPathComponent("Empty")
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        _ = try await RepositoryCloneService.clone(RepositoryCloneRequest(source: repository.path, parent: parent, name: "Empty")) { _ in }
        try require(fm.fileExists(atPath: empty.appendingPathComponent(".git").path), "Clone into an existing empty folder")

        do {
            _ = try await RepositoryCloneService.clone(RepositoryCloneRequest(source: root.appendingPathComponent("missing").path, parent: parent, name: "Missing")) { _ in }
            throw WorkspaceError(message: "FAIL: missing source cloned")
        } catch let failure as RepositoryCloneFailure {
            if case .repositoryNotFound = failure {} else { throw WorkspaceError(message: "FAIL: missing source reported as \(failure)") }
        }
        try require(!fm.fileExists(atPath: parent.appendingPathComponent("Missing").path), "A failed clone removes its folder")

        do {
            _ = try await RepositoryCloneService.clone(RepositoryCloneRequest(source: repository.path, parent: root.appendingPathComponent("nowhere"), name: "X")) { _ in }
            throw WorkspaceError(message: "FAIL: missing destination folder accepted")
        } catch let failure as RepositoryCloneFailure {
            try require(failure == .missingParent(root.appendingPathComponent("nowhere").path.abbreviatingHome), "Report a missing destination folder")
        }

        setenv("GIT_SSH_COMMAND", "sleep 30; true", 1)
        defer { unsetenv("GIT_SSH_COMMAND") }
        let stalled = RepositoryCloneRequest(source: "ssh://heka.invalid/repo.git", parent: parent, name: "Stalled")
        let started = ContinuousClock.now
        let clone = Task { try await RepositoryCloneService.clone(stalled) { _ in } }
        try await Task.sleep(for: .milliseconds(500))
        try require(fm.fileExists(atPath: stalled.destination.path), "The clone folder exists while Git runs")
        clone.cancel()
        do {
            _ = try await clone.value
            throw WorkspaceError(message: "FAIL: cancelled clone succeeded")
        } catch is CancellationError {}
        try require(ContinuousClock.now - started < .seconds(10), "Cancelling stops Git and its transport")
        try require(!fm.fileExists(atPath: stalled.destination.path), "A cancelled clone removes its partial folder")

        do {
            _ = try await RepositoryCloneService.clone(stalled, timeout: 0.5) { _ in }
            throw WorkspaceError(message: "FAIL: stalled clone succeeded")
        } catch is RepositoryCloneFailure {}
        try require(!fm.fileExists(atPath: stalled.destination.path), "A clone that times out removes its partial folder")
        print("PASS clone service")
    }

    private static func repositoryCloneFilterTests(root: URL) async throws {
        let fm = FileManager.default
        let source = root.appendingPathComponent("clone-filtered")
        let parent = root.appendingPathComponent("FilteredClones")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-q"], at: source.path)
        try Data("*.bin filter=probe\n".utf8).write(to: source.appendingPathComponent(".gitattributes"))
        try Data("payload\n".utf8).write(to: source.appendingPathComponent("asset.bin"))
        _ = try await GitService.run(["add", "."], at: source.path)
        _ = try await GitService.run(["-c", "user.name=Heka Tests", "-c", "user.email=tests@example.invalid", "commit", "-q", "-m", "Filtered"],
                                     at: source.path)

        let configuration = root.appendingPathComponent("clone-gitconfig")
        let searchPath = root.appendingPathComponent("clone-search-path.txt")
        let inheritedPath = ProcessInfo.processInfo.environment["PATH"]
        setenv("GIT_CONFIG_GLOBAL", configuration.path, 1)
        setenv("GIT_CONFIG_NOSYSTEM", "1", 1)
        setenv("PATH", "/usr/bin:/bin", 1)
        defer {
            unsetenv("GIT_CONFIG_GLOBAL")
            unsetenv("GIT_CONFIG_NOSYSTEM")
            if let inheritedPath { setenv("PATH", inheritedPath, 1) }
        }

        try Data("[filter \"probe\"]\n\tsmudge = printenv PATH > '\(searchPath.path)' && cat\n\trequired = true\n".utf8).write(to: configuration)
        let filtered = try await RepositoryCloneService.clone(RepositoryCloneRequest(source: source.path, parent: parent, name: "Filtered")) { _ in }
        let seenPath = try String(contentsOf: searchPath, encoding: .utf8)
        try require(seenPath.contains("/opt/homebrew/bin") && seenPath.contains("/usr/local/bin")
                    && fm.fileExists(atPath: filtered.appendingPathComponent("asset.bin").path),
                    "Git filters such as git-lfs run with the usual tool folders on the search path")

        try Data("[filter \"probe\"]\n\tsmudge = heka-missing-filter-command\n\trequired = true\n".utf8).write(to: configuration)
        let broken = RepositoryCloneRequest(source: source.path, parent: parent, name: "Broken")
        do {
            _ = try await RepositoryCloneService.clone(broken) { _ in }
            throw WorkspaceError(message: "FAIL: clone with a failing checkout succeeded")
        } catch let failure as RepositoryCloneFailure {
            guard case .checkoutFailed(let path, let details) = failure else {
                throw WorkspaceError(message: "FAIL: failing checkout reported as \(failure)")
            }
            try require(path == broken.destination.path.abbreviatingHome && details.contains("smudge filter probe failed")
                        && !details.contains("git restore"), "Report a failed checkout with Git’s reason")
        }
        try require(fm.fileExists(atPath: broken.destination.appendingPathComponent(".git").path),
                    "A clone whose checkout failed keeps its downloaded repository")
        print("PASS clone with Git filters")
    }
}
