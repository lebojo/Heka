import CoreImage
import Foundation
import Observation

@main struct RemoteTests {
    static func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw RemoteError(message: "FAIL: " + message) }
    }

    @MainActor static func main() async throws {
        for address in ["192.168.1.42", "10.0.0.1", "172.16.0.1", "172.31.255.254", "127.0.0.1", "::1", "fd00::1", " 192.168.0.1\n", "::ffff:192.168.1.42"] {
            _ = try RemoteProtocol.host(address)
        }
        for address in ["", "8.8.8.8", "172.32.0.1", "192.169.1.1", "https://192.168.1.1", "mac.local", "192.168.1.1:80", "2001:4860:4860::8888", "::ffff:8.8.8.8"] {
            do {
                _ = try RemoteProtocol.host(address)
                throw RemoteError(message: "FAIL: accepted " + address)
            } catch let error as RemoteError {
                try require(!error.message.hasPrefix("FAIL:"), error.message)
            }
        }
        print("PASS literal LAN address validation")

        let invitation = PairingInvitation(hostID: UUID(), name: "Jordan’s MacBook Pro & Co", addresses: ["192.168.1.42", "10.0.0.5"],
                                           code: RemotePairing.newCode())
        let scanned = try PairingInvitation(scanned: invitation.link)
        try require(scanned == invitation, "QR link round-trips every field")
        let padded = try PairingInvitation(scanned: " \(invitation.link)\n")
        try require(padded.addresses == invitation.addresses, "QR link tolerates surrounding whitespace")
        let mixed = try PairingInvitation(scanned: invitation.link.replacingOccurrences(of: "10.0.0.5", with: "8.8.8.8"))
        try require(mixed.addresses == ["192.168.1.42"], "QR link drops public addresses")
        let rejected = ["https://example.com", "heka://other?id=\(invitation.hostID)",
                        invitation.link.replacingOccurrences(of: invitation.code, with: "NOPE"),
                        invitation.link.replacingOccurrences(of: "192.168.1.42,10.0.0.5", with: "8.8.8.8"),
                        invitation.link.replacingOccurrences(of: invitation.hostID.uuidString, with: "mac")]
        for text in rejected {
            do {
                _ = try PairingInvitation(scanned: text)
                throw RemoteError(message: "FAIL: accepted QR " + text)
            } catch let error as RemoteError {
                try require(!error.message.hasPrefix("FAIL:"), error.message)
            }
        }
        let image = try QRCode.image(encoding: invitation.link).map(CIImage.init(cgImage:)) ?? { throw RemoteError(message: "FAIL: QR image") }()
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let decoded = detector?.features(in: image.transformed(by: CGAffineTransform(scaleX: 8, y: 8))).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        try require(decoded == [invitation.link], "Generated QR code decodes back to the pairing link")
        let saved = SavedHost(name: "Mac", addresses: ["192.168.1.42", "10.0.0.5"])
        try require(saved.preferring(.direct("10.0.0.5")).addresses == ["10.0.0.5", "192.168.1.42"], "Saved host moves the working address first")
        try require(saved.pairingAccount.hasSuffix(saved.id.uuidString), "Each saved host keeps its own keychain account")
        let persisted = try JSONDecoder().decode(SavedHost.self, from: JSONEncoder().encode(saved))
        try require(persisted == saved, "Saved host persists")
        let legacyHost = try JSONDecoder().decode(SavedHost.self, from: Data(#"{"id":"\#(saved.id.uuidString)","name":"Mac","addresses":["192.168.1.42"],"pairingAccount":"remotePairingCode"}"#.utf8))
        try require(!legacyHost.isScanned && legacyHost.pairingAccount == "remotePairingCode", "A host saved before scanned hosts were recorded decodes as added by address")
        let otherMac = PairingInvitation(hostID: UUID(), name: "Other Mac", addresses: ["192.168.1.42"], code: RemotePairing.newCode())
        let scannedMac = SavedHost(id: invitation.hostID, name: invitation.name, addresses: invitation.addresses, isScanned: true)
        try require(saved.matches(otherMac), "A Mac added by address merges with the scanned Mac sharing its address")
        try require(!scannedMac.matches(otherMac), "A scanned Mac is never replaced by another Mac sharing its address")
        try require(scannedMac.matches(invitation), "A scanned Mac is updated by its own QR code")
        let interfaces = [LocalAddress(interface: "bridge100", value: "192.168.64.1"), LocalAddress(interface: "utun4", value: "10.8.0.2"),
                          LocalAddress(interface: "en10", value: "10.0.0.9"), LocalAddress(interface: "en1", value: "192.168.1.60"),
                          LocalAddress(interface: "en0", value: "192.168.1.42"), LocalAddress(interface: "en0", value: "169.254.3.4")]
        try require(LocalAddress.reachable(interfaces) == ["192.168.1.42", "192.168.1.60", "10.0.0.9"], "Mac lists Wi-Fi and Ethernet first, without VM, VPN or link-local addresses")
        let fallback = [LocalAddress(interface: "bridge0", value: "192.168.2.1"), LocalAddress(interface: "en0", value: "169.254.3.4")]
        try require(LocalAddress.reachable(fallback) == ["192.168.2.1"], "Mac falls back to other interfaces when Ethernet and Wi-Fi have no address")
        try require(LocalAddress.reachable([LocalAddress(interface: "en0", value: "169.254.3.4")]) == ["169.254.3.4"], "Mac keeps link-local as a last resort")
        print("PASS QR pairing link and saved hosts")

        try testRelay()

        let transcript = SessionTranscript()
        transcript.update(screen: "Welcome\0\n$ ")
        try require(transcript.messages.last?.text.contains("\0") == false, "Remove wide-character terminal padding from accessible chat text")
        transcript.sent("pwd")
        transcript.update(screen: "Welcome\n$ pwd\n/project\n$ ")
        try require(transcript.messages.count == 3, "Chat retains input and the initial output separately")
        try require(transcript.messages.last?.text.contains("/project") == true, "Chat contains process output")
        let prompt = SessionTranscript()
        prompt.update(screen: "╰─＞")
        prompt.sent("ls")
        prompt.update(screen: "╰─＞ ls\nREADME.md\n╰─＞")
        try require(prompt.messages.last?.text.contains("README.md") == true, "A repeated prompt does not hide the output")
        let scrollback = (0..<3_000).map { "line \($0) of a long session" }.joined(separator: "\n")
        transcript.update(screen: scrollback + "\n$ ")
        transcript.sent("ls")
        transcript.update(screen: String(scrollback.dropFirst(500)) + "\n$ ls\nREADME.md\n$ ")
        try require(transcript.messages.last?.text == "ls\nREADME.md\n$ ", "A sliding scrollback window still isolates the new output")
        let rows = (0..<300).map { "row \($0)" }.joined(separator: "\n")
        let run = "$ cat rows\n" + rows + "\n"
        let repeated = SessionTranscript()
        repeated.update(screen: run + run + "$ ")
        repeated.sent("cat rows")
        repeated.update(screen: run + run + run + "$ ")
        try require(repeated.messages.last?.text == "cat rows\n" + rows + "\n$ ", "A repeated command only shows its own output")
        let outputID = transcript.messages.last?.id
        transcript.update(screen: "A full-screen tool redrew its output")
        try require(transcript.messages.last?.id == outputID, "Redraw updates the current bubble without adding history")
        for _ in 0..<150 {
            transcript.sent("continue")
            transcript.update(screen: String(repeating: "x", count: 40_000) + UUID().uuidString)
        }
        try require(transcript.messages.count <= 100, "Message count is bounded")
        try require(transcript.messages.reduce(0) { $0 + $1.text.utf8.count } <= 262_144, "Chat memory is bounded")
        let repetitive = SessionTranscript()
        repetitive.update(screen: String(repeating: "x", count: 40_000))
        repetitive.sent("go")
        let clock = ContinuousClock()
        let elapsed = clock.measure { repetitive.update(screen: String(repeating: "x", count: 40_001)) }
        try require(elapsed < .milliseconds(100), "Finding the sent anchor in repetitive output stays fast")
        print("PASS shared chat transcript and redraw handling")

        let old = SessionMessage(kind: .output, text: String(repeating: "a", count: 50_000))
        var grown = old
        grown.text += "next token"
        let incremental = SessionTranscriptDelta(previous: [old], current: [grown])
        try require(incremental.messages.isEmpty && incremental.append?.text == "next token", "Stream only appended text, not the entire growing bubble")
        var spinner = old
        spinner.text += "⠋"
        var spun = old
        spun.text += "⠙ done"
        let spinning = SessionTranscriptDelta(previous: [spinner], current: [spun])
        try require(spinning.messages.isEmpty && spinning.append?.text == "⠙ done" && spinning.append?.applied(to: spinner.text) == spun.text,
                    "A redraw near the end only sends the changed tail")
        var composed = old
        composed.text += "café"
        var decomposed = old
        decomposed.text += "cafe\u{301} ok"
        let normalization = SessionTranscriptDelta(previous: [composed], current: [decomposed])
        try require(normalization.append?.applied(to: composed.text).map { Array($0.utf8) } == Array(decomposed.text.utf8),
                    "Canonically equivalent text is rebuilt byte for byte on the phone")
        grown.text = "redrawn screen"
        let redraw = SessionTranscriptDelta(previous: [old], current: [grown])
        try require(redraw.append == nil && redraw.messages.first?.text == "redrawn screen", "Redraw replaces changed output")
        let history = (0..<5).map { SessionMessage(id: "m\($0)", kind: .assistant, text: "\($0)") }
        let trimmed = Array(history.dropFirst(2)) + [SessionMessage(id: "m5", kind: .assistant, text: "5")]
        let shifted = SessionTranscriptDelta(previous: history, current: trimmed)
        try require(shifted.dropped == 2 && shifted.start == 3 && shifted.messages.map(\.id) == ["m5"],
                    "A transcript trimmed from the front only sends the new message")
        let replaced = SessionTranscriptDelta(previous: history, current: [SessionMessage(id: "other", kind: .notice, text: "x")])
        try require(replaced.dropped == history.count && replaced.start == 0 && replaced.messages.count == 1, "An unrelated transcript is replaced")
        print("PASS incremental chat transport and full-screen redraw fallback")

        let diff = GitDiff(path: "test.swift", sections: [GitDiffSection(kind: .unstaged, patch: "@@ -1 +1 @@\n-old\n+new\n")])
        let reply = try RemoteReply.success(RemoteDiff(diff))
        let restored = try reply.decode(RemoteDiff.self).diff
        try require(restored.sections.first?.patch == diff.sections.first?.patch, "Diff patches survive transport")
        try require(restored.sections.first?.additions == 1, "Derived diff rows are reconstructed locally")
        let terminal = UUID()
        let legacy = Data(#"{"diff":{"terminal":"\#(terminal.uuidString)","change":{"path":"a","indexStatus":"M","worktreeStatus":"M"}}}"#.utf8)
        let scoped = try JSONEncoder().encode(RemoteRequest.diff(terminal: terminal, change: GitChange(path: "a", originalPath: nil, indexStatus: "M", worktreeStatus: "M"),
                                                                 including: [.staged]))
        guard case .diff(terminal, let legacyChange, nil) = try JSONDecoder().decode(RemoteRequest.self, from: legacy),
              case .diff(terminal, legacyChange, [.staged]) = try JSONDecoder().decode(RemoteRequest.self, from: scoped) else {
            throw RemoteError(message: "FAIL: diff requests lost their scope or legacy compatibility")
        }
        print("PASS remote diff round trip and scoped diff requests")

        for hosting in [GitHosting.github, .gitlab] {
            let snapshot = RemoteSnapshot(hosting: hosting,
                repository: RemoteRepository(nameWithOwner: "team/project", url: "https://example.invalid/team/project", description: nil),
                changeRequest: ChangeRequest(number: 7, title: "Review", url: "https://example.invalid/7", state: "OPEN", isDraft: false,
                    headRefName: "feature", headRefOid: "abc", baseRefName: "main", reviewDecision: nil,
                    statusCheckRollup: [RemoteCheck(name: "Tests", context: nil, status: "completed", conclusion: "SUCCESS", state: nil, detailsUrl: nil, targetUrl: nil)]),
                runs: [PipelineRun(databaseId: 3, displayTitle: "Build", workflowName: "CI", status: "completed", conclusion: "SUCCESS", headSha: "abc", url: "https://example.invalid/3")],
                changeRequestError: nil, checksError: nil)
            let transported = try RemoteReply.success(snapshot).decode(RemoteSnapshot.self)
            try require(transported == snapshot, "GitHub and GitLab reviews/checks survive mobile transport")
        }
        try reviewSnapshotFitting()
        try await repositoryActions()
        let tracked = LocalGitSnapshot(root: "/r", branch: GitBranch(name: "feature"), headSHA: "abc", changes: [],
                                       tracking: GitTracking(upstream: "origin/feature", ahead: 2, tracksSameBranch: true))
        let legacyTracking = Data(#"{"root":"/r","headSHA":"abc","changes":[],"omittedChanges":0,"tracking":{"upstream":"origin/feature","ahead":2}}"#.utf8)
        let legacySnapshot = try JSONDecoder().decode(LocalGitSnapshot.self, from: legacyTracking)
        let transportedTracking = try RemoteReply.success(tracked).decode(LocalGitSnapshot.self)
        try require(transportedTracking == tracked && legacySnapshot.tracking == GitTracking(upstream: "origin/feature", ahead: 2) && legacySnapshot.tracking?.isPublished == false,
                    "Branch tracking survives mobile transport and older payloads without the same-branch flag still decode")
        let address = #"{"scheme":"https","host":"github.com","path":"team/app"}"#
        let legacyAddresses = Data(#"{"root":"/r","changes":[],"omittedChanges":0,"webAddress":\#(address),"pushWebAddress":\#(address),"remoteWebAddresses":{"origin":\#(address)}}"#.utf8)
        let addressed = try JSONDecoder().decode(LocalGitSnapshot.self, from: legacyAddresses)
        var named = addressed
        named.primaryRemote = "origin"
        named.pushRemote = "origin"
        try require(addressed.webAddress == nil && addressed.remoteWebAddresses?["origin"] != nil
                        && named.webAddress == addressed.remoteWebAddresses?["origin"] && named.pushWebAddress == named.webAddress,
                    "Older payloads with stored web addresses still decode, and the addresses derive from the remote names")
        print("PASS GitHub and GitLab inspector round trip")

        let rejection = try JSONEncoder().encode(RemoteRejection("Versions incompatibles."))
        guard case .failure(let message) = try JSONDecoder().decode(RemoteEvent.self, from: rejection) else {
            throw RemoteError(message: "FAIL: A rejection must decode as a stream failure")
        }
        try require(message == "Versions incompatibles.", "A rejection carries its message to a stream")
        let rejectedReply = try JSONDecoder().decode(RemoteReply.self, from: rejection)
        try require(rejectedReply.error == "Versions incompatibles.", "A rejection carries its message to a request")
        let entries = (0..<60_000).map { "/Users/someone/Developer/project/Sources/Generated/File\($0).swift" }
        let fitted = try RemoteReply.fitting(entries) { kept, omitted in [String(omitted)] + kept }
        try require((fitted.payload?.count ?? .max) <= RemoteProtocol.maximumPayload, "A long list is trimmed to fit one frame")
        let kept = try fitted.decode([String].self)
        try require(kept.count > 10_000, "A trimmed list keeps as many entries as fit")
        try require(Int(kept[0]).map { $0 + kept.count - 1 } == entries.count, "A trimmed list reports how many entries were left out")
        let limited = try RemoteReply.fitting(entries, limit: 100) { kept, omitted in [String(omitted)] + kept }.decode([String].self)
        try require(limited.count == 101 && limited[0] == String(entries.count - 100), "A capped list keeps the limit and reports the rest as omitted")
        print("PASS version rejections and oversized lists fit the mobile protocol")

        let oversized = RemoteTerminalSnapshot(identity: UUID(), isChat: false, output: Data(), columns: 100_000, rows: -3, transcript: [],
                                               transcriptDropped: 0, transcriptStart: 0, transcriptAppend: nil, hasExited: false, exitCode: nil)
        try require(oversized.mirroredColumns == RemoteTerminalSnapshot.maximumColumns && oversized.mirroredRows == 1, "The phone bounds the grid it mirrors")
        let wide = RemoteTerminalSnapshot(identity: UUID(), isChat: false, output: Data(), columns: 640, rows: 180, transcript: [],
                                          transcriptDropped: 0, transcriptStart: 0, transcriptAppend: nil, hasExited: false, exitCode: nil)
        try require(wide.mirroredColumns == 640 && wide.mirroredRows == 180, "The phone mirrors a full-screen Mac grid unchanged")
        print("PASS the mirrored terminal grid stays within bounds")

        let olderPhone = Data(#"{"newTerminal":{"project":"\#(UUID().uuidString)","worktree":"\#(UUID().uuidString)"}}"#.utf8)
        guard case .newTerminal(_, _, let opensShell) = try JSONDecoder().decode(RemoteRequest.self, from: olderPhone) else {
            throw RemoteError(message: "FAIL: A new terminal request from an older phone must decode")
        }
        try require(opensShell == nil, "An older phone's new terminal request keeps the Mac's launch setting")
        print("PASS new terminal requests stay compatible with older phones")

        try testRemoteGridRequests()
        print("PASS a phone grid applies until the Mac takes it back, and only typing on the phone claims it again")
        try testPinnedFrameSize()
        print("PASS the pinned terminal frame makes SwiftTerm compute exactly the phone grid")
        try testActivityValues()
        try testNativeRuntimeProtocol()
        try testEnvironmentScope()
    }

    @MainActor static func testEnvironmentScope() throws {
        let container = UUID()
        let hostTerminal = TerminalRecord(name: "Host")
        let containerTerminal = TerminalRecord(name: "Box")
        let hostProject = Project(url: URL(fileURLWithPath: "/tmp/scope-host"), terminals: [hostTerminal])
        let containerProject = Project(url: URL(fileURLWithPath: "/tmp/scope-box"), terminals: [containerTerminal], environmentID: container)
        let hostFolder = ProjectFolder(name: "Host folder")
        let containerFolder = ProjectFolder(name: "Box folder", environmentID: container)
        let all = Workspace(folders: [hostFolder, containerFolder], projects: [hostProject, containerProject], selection: nil, collapsed: [])

        let summaries = [EnvironmentSummary(workspace: .main, in: .main, state: .running),
                         EnvironmentSummary(workspace: HekaWorkspace(defaultFor: HekaEnvironment(containerNamed: "Box", id: container)), in: HekaEnvironment(containerNamed: "Box", id: container), state: .stopped, activeAgents: 2)]
        let event = try JSONDecoder().decode(RemoteEvent.self, from: JSONEncoder().encode(RemoteEvent.environments(summaries, active: container)))
        guard case .environments(let decoded, let active) = event, decoded == summaries, active == container else {
            throw RemoteError(message: "FAIL: The environment list and the watched environment must round-trip")
        }
        let watch = try JSONDecoder().decode(RemoteRequest.self, from: JSONEncoder().encode(
            RemoteRequest.watch(version: RemoteProtocol.version, terminal: nil, prefersChat: true, environment: container)))
        guard case .watch(_, _, _, let environment) = watch, environment == container else {
            throw RemoteError(message: "FAIL: A watch request carries its environment")
        }
        let legacy = try JSONDecoder().decode(RemoteRequest.self, from: Data(#"{"watch":{"version":12,"prefersChat":true}}"#.utf8))
        guard case .watch(_, _, _, let none) = legacy, none == nil else { throw RemoteError(message: "FAIL: A watch without environment decodes") }
        print("PASS environment events and watch requests round-trip")

        let workspaceID = UUID()
        let localProject = Project(url: URL(fileURLWithPath: "/tmp/scope-local"), terminals: [TerminalRecord(name: "Local")], workspaceID: workspaceID)
        let localFolder = ProjectFolder(name: "Local folder", workspaceID: workspaceID)
        let withLocal = Workspace(folders: [hostFolder, localFolder], projects: [hostProject, localProject])
        let localSummary = EnvironmentSummary(workspace: HekaWorkspace(id: workspaceID, name: "Work", environmentID: HekaEnvironment.mainID), in: .main, state: .running)
        let sent = try JSONDecoder().decode(RemoteEvent.self, from: JSONEncoder().encode(RemoteEvent.environments(summaries + [localSummary], active: workspaceID)))
        guard case .environments(let received, _) = sent, received.last?.isLocal == true, received.last?.id == workspaceID else {
            throw RemoteError(message: "FAIL: A local workspace reaches the phone with its flag")
        }
        var oldSummary = try JSONSerialization.jsonObject(with: JSONEncoder().encode(localSummary)) as? [String: Any] ?? [:]
        oldSummary["isLocal"] = nil
        let fromOldMac = try JSONDecoder().decode(EnvironmentSummary.self, from: JSONSerialization.data(withJSONObject: oldSummary))
        try require(fromOldMac.id == workspaceID && !fromOldMac.isLocal, "A summary from a Mac without local workspaces decodes")
        try require(RemoteScope.workspace(withLocal, in: workspaceID).projects.map(\.id) == [localProject.id]
                    && RemoteScope.workspace(withLocal, in: workspaceID).folders.map(\.id) == [localFolder.id]
                    && RemoteScope.workspace(withLocal, in: HekaEnvironment.mainID).projects.map(\.id) == [hostProject.id],
                    "A phone watching a local workspace gets only its projects and folders")
        try require(RemoteScope.resolved(workspaceID, among: [workspaceID]) == workspaceID, "A phone may choose a local workspace")
        try require(RemoteScope.environment(of: localProject.worktrees[0].terminals[0].id, in: withLocal) == workspaceID, "An item of a local workspace resolves to it")
        try require(!RemoteScope.permits(.rename(id: localProject.id, name: "x", appearance: nil), in: HekaEnvironment.mainID, workspace: withLocal)
                    && RemoteScope.permits(.rename(id: localProject.id, name: "x", appearance: nil), in: workspaceID, workspace: withLocal, execution: HekaEnvironment.mainID),
                    "A phone in This Mac can't touch a local workspace's items, and a local workspace checks paths against This Mac")
        print("PASS local workspaces over the remote protocol")

        let scoped = RemoteScope.workspace(all, in: container)
        try require(scoped.projects.map(\.id) == [containerProject.id] && scoped.folders.map(\.id) == [containerFolder.id],
                    "A phone watching an environment gets only its projects and folders")
        let main = RemoteScope.workspace(all, in: HekaEnvironment.mainID)
        try require(main.projects.map(\.id) == [hostProject.id] && main.folders.map(\.id) == [hostFolder.id], "This Mac shows only its own projects")
        try require(RemoteScope.resolved(UUID(), among: [container]) == HekaEnvironment.mainID && RemoteScope.resolved(nil, among: [container]) == HekaEnvironment.mainID
                    && RemoteScope.resolved(container, among: [container]) == container, "An unknown environment falls back to This Mac")
        var withPanes = all
        let paneTerminal = TerminalRecord(name: "Side")
        let diffPane = LayoutPane(content: .diff(DiffPane(path: "a.swift", isStaged: false)))
        let futurePane = LayoutPane(content: .unsupported(UnsupportedPane(kind: "browser", version: 2, payload: .string("https://example.com"))))
        withPanes.projects[0].worktrees[0].terminals.append(paneTerminal)
        withPanes.projects[0].worktrees[0].layouts = [
            .split(.horizontal, [.terminal(hostTerminal.id), .pane(diffPane), .terminal(paneTerminal.id), .pane(futurePane)]),
            .split(.vertical, [.terminal(hostTerminal.id), .pane(diffPane)])
        ]
        let phone = RemoteScope.workspace(withPanes, in: HekaEnvironment.mainID)
        let phoneLayouts = phone.projects[0].worktrees[0].layouts
        try require(phoneLayouts.count == 1 && phoneLayouts[0].leafIDs == [hostTerminal.id, paneTerminal.id] && phoneLayouts[0].panes.isEmpty,
                    "The phone receives terminals only, and a layout reduced to one terminal disappears")
        let roundTrip = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(phone))
        try require(roundTrip.projects[0].worktrees[0].layouts == phoneLayouts, "A snapshot of a layout that held panes still round-trips")
        print("PASS remote snapshots ignore non-terminal panes")
        print("PASS workspaces are filtered per watched environment with a fallback to This Mac")

        let inContainer = { (request: RemoteRequest) in RemoteScope.permits(request, in: container, workspace: all) }
        let onMac = { (request: RemoteRequest) in RemoteScope.permits(request, in: HekaEnvironment.mainID, workspace: all) }
        try require(inContainer(.interrupt(terminal: containerTerminal.id)), "A terminal of the request's environment is reachable")
        try require(!inContainer(.interrupt(terminal: hostTerminal.id)), "A terminal of another environment is refused")
        try require(!inContainer(.newTerminal(project: hostProject.id, worktree: hostProject.worktrees[0].id, opensShell: nil)),
                    "A new terminal in another environment's project is refused")
        try require(!inContainer(.moveProject(project: containerProject.id, folder: hostFolder.id)) && !onMac(.moveProject(project: containerProject.id, folder: hostFolder.id)),
                    "Moving across environments is refused")
        try require(!inContainer(.remove(removal: .terminal(hostTerminal.id), branch: .keep)), "Removing a foreign terminal is refused")
        try require(!onMac(.interrupt(terminal: containerTerminal.id)), "A phone on This Mac can't reach an environment's terminal")
        try require(inContainer(.addFolder(name: "x", parent: nil, appearance: nil)) && inContainer(.interrupt(terminal: UUID())),
                    "Unknown identifiers are left to the handler")
        let orphan = Removal.orphanWorktree(path: "/environments/box/home/tree", name: "tree")
        let ownedByContainer = { (path: String) -> UUID? in
            if path.hasPrefix("/environments/box/") { return container }
            return path.hasPrefix("/environments/") ? nil : HekaEnvironment.mainID
        }
        try require(RemoteScope.permits(.deletableBranch(removal: orphan), in: container, workspace: all, environmentOfHostPath: ownedByContainer)
                    && !RemoteScope.permits(.deletableBranch(removal: orphan), in: HekaEnvironment.mainID, workspace: all, environmentOfHostPath: ownedByContainer)
                    && !RemoteScope.permits(.remove(removal: orphan, branch: .keep), in: HekaEnvironment.mainID, workspace: all, environmentOfHostPath: ownedByContainer)
                    && RemoteScope.permits(.deletableBranch(removal: .orphanWorktree(path: "/Users/me/tree", name: "tree")), in: HekaEnvironment.mainID,
                                           workspace: all, environmentOfHostPath: ownedByContainer),
                    "An orphan worktree belongs to the environment of its path")
        let unroutable = Removal.orphanWorktree(path: "/environments/box-mailbox/tree", name: "tree")
        try require(!RemoteScope.permits(.remove(removal: unroutable, branch: .keep), in: HekaEnvironment.mainID, workspace: all, environmentOfHostPath: ownedByContainer)
                    && !RemoteScope.permits(.remove(removal: unroutable, branch: .keep), in: container, workspace: all, environmentOfHostPath: ownedByContainer),
                    "A path no environment owns is refused everywhere, including on This Mac")
        let keyedActions: [RemoteRequest] = [.gitAction(terminal: hostTerminal.id, key: UUID(), action: .stageAll), .cancelGitActions(terminal: hostTerminal.id, key: UUID()),
                                             .replyToReview(terminal: hostTerminal.id, key: UUID(), thread: "T", body: "ok"),
                                             .draftReply(terminal: hostTerminal.id, prompt: "p"), .agentAction(terminal: hostTerminal.id, key: UUID(), action: .commit)]
        try require(keyedActions.allSatisfy { onMac($0) && !inContainer($0) && $0.targets == [hostTerminal.id] },
                    "Repository actions are refused for a terminal of another environment")
        try require(keyedActions.allSatisfy { !$0.waitsForInspectorSlot }, "Long repository actions never hold an inspector slot")
        print("PASS repository actions follow the environment scope")
        let wrapped = RemoteRequest.interrupt(terminal: containerTerminal.id).scoped(to: container)
        let decodedWrapped = try JSONDecoder().decode(RemoteRequest.self, from: JSONEncoder().encode(wrapped))
        guard case .scoped(container, .interrupt(containerTerminal.id)) = decodedWrapped, decodedWrapped.targets == [containerTerminal.id],
              decodedWrapped.unscoped.environment == container, wrapped.timeout == RemoteRequest.interrupt(terminal: containerTerminal.id).timeout else {
            throw RemoteError(message: "FAIL: A request carries its environment and keeps its own targets")
        }
        let bare = RemoteRequest.interrupt(terminal: hostTerminal.id).unscoped
        try require(bare.environment == nil && RemoteScope.resolved(bare.environment, among: [container]) == HekaEnvironment.mainID,
                    "A request without environment is handled as This Mac")
        print("PASS operations outside the watched environment are refused")
    }

    @MainActor static func testNativeRuntimeProtocol() throws {
        try require(RemoteProtocol.version == 12, "Generic agents travel in an optional field: the protocol stays at 12")
        let approval = AgentApproval(id: "a1", kind: .fileChange, title: "Edit main.swift", paths: ["main.swift"], diff: "+x",
                                     decisions: [.allowOnce, .allowForSession, .deny], toolCallID: "call-1")
        let turn = AgentTurn(state: .awaitingApproval, approvals: [approval], outcome: nil, error: nil)
        var snapshot = RemoteTerminalSnapshot(identity: UUID(), isChat: true, output: Data(), columns: 80, rows: 24, transcript: [],
                                              transcriptDropped: 0, transcriptStart: 0, transcriptAppend: nil, hasExited: false, exitCode: nil,
                                              chatSource: .codex, turn: turn)
        snapshot.isReadOnly = true
        let decoded = try JSONDecoder().decode(RemoteTerminalSnapshot.self, from: JSONEncoder().encode(snapshot))
        try require(decoded.turn == turn && decoded.turn?.status == .waitingForInput && decoded.isReadOnly,
                    "A snapshot carries pending approvals, turn state and read-only access to the phone")
        let journal = RemoteTerminalSnapshot(identity: UUID(), isChat: true, output: Data(), columns: 80, rows: 24, transcript: [],
                                             transcriptDropped: 0, transcriptStart: 0, transcriptAppend: nil, hasExited: false, exitCode: nil)
        let journalDecoded = try JSONDecoder().decode(RemoteTerminalSnapshot.self, from: JSONEncoder().encode(journal))
        try require(journalDecoded.turn == nil, "A terminal agent snapshot has no native turn")
        var prompted = journal
        prompted.terminalPrompt = TerminalPrompt(screen: ["Which one?", "❯ 1. First", "  2. Second"], isWaiting: false)
        let promptedDecoded = try JSONDecoder().decode(RemoteTerminalSnapshot.self, from: JSONEncoder().encode(prompted))
        try require(promptedDecoded.terminalPrompt == prompted.terminalPrompt && prompted.terminalPrompt?.options.count == 2
                        && journalDecoded.terminalPrompt == nil,
                    "A terminal agent snapshot carries the menu waiting on screen, and none without one")
        let terminal = UUID()
        let requests: [RemoteRequest] = [.sendMessage(terminal: terminal, text: "Hi"), .interrupt(terminal: terminal),
                                         .respondApproval(terminal: terminal, approval: "a1", response: .decision(.allowForSession)),
                                         .respondApproval(terminal: terminal, approval: "q1", response: .answer("Blue")),
                                         .setAgentOptions(terminal: terminal, model: "opencode/free", effort: nil),
                                         .setAgentOptions(terminal: terminal, model: nil, effort: "high"),
                                         .performPanel(terminal: terminal, request: AgentPanelRequest(panelID: "skills", itemID: "pr", actionID: "rename", input: "x")),
                                         .performPanel(terminal: terminal, request: AgentPanelRequest(panelID: "mcp", actionID: "reload")),
                                         .closePanel(terminal: terminal, panel: "skills"),
                                         .setAgentMode(terminal: terminal, mode: "plan")]
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for request in requests {
            let data = try encoder.encode(request)
            let back = try JSONDecoder().decode(RemoteRequest.self, from: data)
            let again = try encoder.encode(back)
            try require(again == data && !back.waitsForInspectorSlot, "Native request \(request) round-trips without waiting for the inspector")
        }
        guard case .respondApproval(let id, let approvalID, .answer(let answer)) = try JSONDecoder().decode(RemoteRequest.self, from: JSONEncoder().encode(requests[3])) else {
            throw RemoteError(message: "FAIL: An approval answer must decode")
        }
        try require(id == terminal && approvalID == "q1" && answer == "Blue", "An approval answer keeps its terminal and request")
        let options = NativeAgentOptions(models: [NativeAgentModel(id: "opus", name: "Opus 5.5", efforts: ["low", "max"], defaultEffort: "low", isDefault: true)],
                                         model: "opus", effort: "max", commands: [NativeAgentCommand(name: "compact", summary: "Summarize", argument: "focus")])
        let optioned = RemoteTerminalSnapshot(identity: UUID(), isChat: true, output: Data(), columns: 80, rows: 24, transcript: [],
                                              transcriptDropped: 0, transcriptStart: 0, transcriptAppend: nil, hasExited: false, exitCode: nil,
                                              chatSource: .claude, turn: AgentTurn(options: options))
        let optionedBack = try JSONDecoder().decode(RemoteTerminalSnapshot.self, from: JSONEncoder().encode(optioned))
        try require(optionedBack.turn?.options == options, "The native models, effort and commands reach the phone")
        let moded = options.selecting(mode: "plan")
        try require(moded.mode == "plan" && options.mode == nil && moded.currentMode == NativeAgentMode(id: "plan", name: "plan"), "Selecting a mode keeps the other options")
        let modes = [NativeAgentMode(id: "build", name: "Build", summary: "Edits", systemImage: "hammer"), NativeAgentMode(id: "plan", name: "Plan", summary: "Plans", systemImage: "list.bullet.clipboard")]
        let listed = NativeAgentOptions(models: options.models, model: "opus", modes: modes, mode: "plan")
        try require(listed.currentMode?.name == "Plan" && listed.modeChoices == modes && listed.hasChoices, "The current mode comes from the listed modes")
        try require(NativeAgentOptions(modes: modes, mode: "custom").modeChoices.map(\.id) == ["custom", "build", "plan"], "A current mode outside the list is still shown")
        try require(NativeAgentOptions(models: options.models).currentMode == nil && NativeAgentOptions(modes: modes).hasChoices == false, "Modes alone are not model choices")
        let withModes = RemoteTerminalSnapshot(identity: UUID(), isChat: true, output: Data(), columns: 80, rows: 24, transcript: [],
                                               transcriptDropped: 0, transcriptStart: 0, transcriptAppend: nil, hasExited: false, exitCode: nil,
                                               chatSource: .openCode, turn: AgentTurn(options: listed))
        let modesBack = try JSONDecoder().decode(RemoteTerminalSnapshot.self, from: JSONEncoder().encode(withModes))
        try require(modesBack.turn?.options == listed, "The agent modes reach the phone")
        let oldOptions = try JSONDecoder().decode(NativeAgentOptions.self, from: Data(#"{"models":[{"id":"opus","name":"Opus","efforts":[],"isDefault":true}],"commands":[],"model":"opus"}"#.utf8))
        try require(oldOptions.modes.isEmpty && oldOptions.mode == nil && oldOptions.model == "opus", "Options from a Mac without modes still decode")
        let bareOptions = try JSONDecoder().decode(NativeAgentOptions.self, from: Data("{}".utf8))
        try require(bareOptions == NativeAgentOptions(), "Options without any key decode as empty")
        let oldPeer = try JSONEncoder().encode(NativeAgentOptions(models: options.models, model: "opus"))
        try require(!String(decoding: oldPeer, as: UTF8.self).contains(#""mode""#) && !String(decoding: oldPeer, as: UTF8.self).contains("modes"), "Options without modes are sent exactly as before")
        let older = try JSONDecoder().decode(AgentTurn.self, from: Data(#"{"state":"idle","approvals":[],"hasExited":false}"#.utf8))
        try require(older.options == nil, "A turn from a Mac without native options still decodes")
        try require(older.panel == nil, "A turn without an open panel still decodes")
        let item = AgentPanel.Item(id: "pr", title: "pr-stack", subtitle: "Stack", detail: "Long", badges: ["project"], state: .on,
                                   primaryAction: "toggle", actions: [AgentPanel.Action(id: "rename", title: "Rename", symbol: "pencil",
                                                                                         input: AgentPanel.Input(title: "Name", isMultiline: true))])
        let panel = AgentPanel(id: "skills", title: "Skills", message: "Two skills", isSearchable: true,
                               sections: [AgentPanel.Section(id: "s", title: "Project", footer: "From .github", items: [item])],
                               actions: [AgentPanel.Action(id: "reload", title: "Reload", role: .destructive, confirmation: "Sure?")], error: "Failed")
        let paneled = RemoteTerminalSnapshot(identity: UUID(), isChat: true, output: Data(), columns: 80, rows: 24, transcript: [],
                                             transcriptDropped: 0, transcriptStart: 0, transcriptAppend: nil, hasExited: false, exitCode: nil,
                                             chatSource: .copilot, turn: AgentTurn(panel: panel))
        let paneledBack = try JSONDecoder().decode(RemoteTerminalSnapshot.self, from: JSONEncoder().encode(paneled))
        try require(paneledBack.turn?.panel == panel, "The open panel reaches the phone with its sections, actions and error")
        guard case .performPanel(let panelTerminal, let request) = try JSONDecoder().decode(RemoteRequest.self, from: JSONEncoder().encode(requests[6])) else {
            throw RemoteError(message: "FAIL: A panel action must decode")
        }
        try require(panelTerminal == terminal && request == AgentPanelRequest(panelID: "skills", itemID: "pr", actionID: "rename", input: "x"),
                    "A panel action keeps its terminal, item and input")
        print("PASS remote protocol 13 for native runtime sessions")
    }

    static func testRelay() throws {
        try require(RelayPreamble.sign(.hello, id: "my-mac", timestamp: 1000, nonce: "00112233445566778899aabbccddeeff",
                                       password: "a-relay-password-for-tests")
                    == "b21e5401f1969787766f3fd87483403933cae0cd0d3cb8c866b0eef8bbb87ca4", "Relay signature matches heka-relay")
        let line = String(decoding: RelayPreamble.line(.connect, id: "host", password: "a-relay-password-for-tests",
                                                       date: Date(timeIntervalSince1970: 42), nonce: "0123456789abcdef"), as: UTF8.self)
        try require(line.hasPrefix("CONNECT host 42 0123456789abcdef ") && line.hasSuffix("\n") && line.count == 33 + 64 + 1,
                    "Relay preamble has the command, id, timestamp, nonce and signature")
        try require(RelayPreamble.randomNonce().count == 32 && RelayPreamble.randomNonce() != RelayPreamble.randomNonce(), "Relay nonces are random")
        try require((try? RelayPreamble.validated("short")) == nil && (try? RelayPreamble.validated(" 0123456789abcdef ")) == "0123456789abcdef",
                    "Relay passwords need 16 characters")

        let servers: [(String, String, UInt16)] = [("relay.example.com", "relay.example.com", 7443), (" 203.0.113.7:8443 ", "203.0.113.7", 8443),
                                                   ("[2001:db8::1]:9000", "2001:db8::1", 9000), ("2001:db8::1", "2001:db8::1", 7443)]
        for (text, host, port) in servers {
            try require(RelayServer(text).map { ($0.host, $0.port) } ?? ("", 0) == (host, port), "Relay address \(text) parses")
            try require(RelayServer(RelayServer(text)!.address) == RelayServer(text), "Relay address \(text) round-trips")
        }
        for text in ["", "https://relay.example.com", "relay.example.com:0", "relay.example.com:99999", "relay example.com", "[::1", ":7443"] {
            try require(RelayServer(text) == nil, "Relay address \(text) is rejected")
        }

        let relay = RelayAccess(server: RelayServer("relay.example.com")!, password: "p&ss=word+with spaces")
        let invitation = PairingInvitation(hostID: UUID(), name: "Mac", addresses: ["192.168.1.42"], code: RemotePairing.newCode(), relay: relay)
        let scanned = try PairingInvitation(scanned: invitation.link)
        try require(scanned == invitation, "QR link carries the relay")
        let relayOnly = PairingInvitation(hostID: UUID(), name: "", addresses: [], code: RemotePairing.newCode(), relay: relay)
        let scannedRelayOnly = try PairingInvitation(scanned: relayOnly.link)
        try require(scannedRelayOnly.relay == relay && scannedRelayOnly.name == "relay.example.com", "QR link works with only a relay")
        let weak = PairingInvitation(hostID: UUID(), name: "Mac", addresses: [], code: RemotePairing.newCode(),
                                     relay: RelayAccess(server: relay.server, password: "short"))
        try require((try? PairingInvitation(scanned: weak.link)) == nil, "QR link without an address or a valid relay is rejected")

        let saved = SavedHost(name: "Mac", addresses: ["192.168.1.42"], relay: relay.server)
        let relayed = RemoteRoute.relay(RelayRoute(server: relay.server, hostID: saved.id.uuidString, password: relay.password))
        try require(saved.routes(relayPassword: relay.password, relayFirst: false) == [.direct("192.168.1.42"), relayed],
                    "On Wi-Fi, direct addresses come before the relay")
        try require(saved.routes(relayPassword: relay.password, relayFirst: true) == [relayed, .direct("192.168.1.42")],
                    "On cellular, the relay comes first")
        try require(saved.routes(relayPassword: nil, relayFirst: true) == [.direct("192.168.1.42")], "The relay needs its password")
        try require(saved.preferring(relayed) == saved, "Using the relay doesn't reorder the local addresses")
        let persisted = try JSONDecoder().decode(SavedHost.self, from: JSONEncoder().encode(saved))
        try require(persisted == saved, "Saved relay persists")
        let legacy = Data(#"{"id":"\#(UUID().uuidString)","name":"Mac","addresses":["10.0.0.5"],"pairingAccount":"remotePairingCode"}"#.utf8)
        let decoded = try JSONDecoder().decode(SavedHost.self, from: legacy)
        try require(decoded.relay == nil && decoded.addresses == ["10.0.0.5"], "Hosts saved before the relay still load")
        print("PASS relay preamble, address, QR link and route order")
    }

    static func testRemoteGridRequests() throws {
        let phone = UUID()
        let tablet = UUID()
        let portrait = TerminalGridSize(columns: 45, rows: 50)
        let landscape = TerminalGridSize(columns: 100, rows: 20)
        let tabletGrid = TerminalGridSize(columns: 120, rows: 40)
        try require([UInt8]("\u{1b}[I".utf8).isTerminalFocusReport && Data("\u{1b}[O".utf8).isTerminalFocusReport,
                    "Focus-in and focus-out reports are recognised")
        try require(![UInt8]("\u{1b}[Ix".utf8).isTerminalFocusReport && !Data("I".utf8).isTerminalFocusReport && !Data().isTerminalFocusReport,
                    "Typed text is never a focus report")
        let motions = ["\u{1b}[<35;10;5M", "\u{1b}[<32;1;1M", "\u{1b}[<43;120;40M", "\u{1b}[M\u{43}\u{2a}\u{25}", "\u{1b}[67;10;5M"]
        try require(motions.allSatisfy { [UInt8]($0.utf8).isTerminalMouseMotionReport },
                    "Pointer motion reports in SGR, X10 and urxvt encodings are recognised")
        let presses = ["\u{1b}[<0;10;5M", "\u{1b}[<0;10;5m", "\u{1b}[<64;3;4M", "\u{1b}[M\u{20}\u{2a}\u{25}", "\u{1b}[32;10;5M", "\u{1b}[<35;10M",
                       "\u{1b}[A", "\u{1b}[200~pasted\u{1b}[201~", "\u{1b}[<35;10;5x", "a"]
        try require(presses.allSatisfy { ![UInt8]($0.utf8).isTerminalMouseMotionReport },
                    "Mouse presses, releases, scrolls, keys and pastes aren't motion reports")
        var grids = RemoteGridRequests()
        grids.takeBack()
        try require(grids.isEmpty && grids.size == nil, "Using an unwatched terminal on the Mac leaves no state behind")
        grids.request(portrait, by: phone)
        try require(grids.size == portrait, "A phone grid applies as soon as the phone asks")
        grids.request(tabletGrid, by: tablet)
        try require(grids.size == tabletGrid, "The latest viewer grid applies")
        grids.receive(Data("x".utf8), from: phone)
        try require(grids.size == portrait, "Typing on a phone gives the terminal its grid")
        grids.takeBack()
        try require(grids.size == nil && !grids.isEmpty, "Using the terminal on the Mac returns it to the Mac grid")
        grids.request(landscape, by: phone)
        try require(grids.size == nil, "Rotating the phone or changing its text size never takes the terminal back from the Mac")
        grids.receive(Data("\u{1b}[O".utf8), from: phone)
        grids.receive(Data("\u{1b}[I".utf8), from: phone)
        try require(grids.size == nil, "Focus reports sent when the phone keyboard opens or closes are not typing")
        grids.withdraw(phone)
        grids.request(landscape, by: phone)
        try require(grids.size == nil, "A phone reconnecting after a network blip doesn't take the terminal back")
        grids.receive(Data("y".utf8), from: UUID())
        try require(grids.size == nil, "Typing from a viewer without a grid, such as Chat, claims nothing")
        grids.receive(Data("y".utf8), from: phone)
        try require(grids.size == landscape, "Typing on the phone claims its latest grid again")
        grids.withdraw(phone)
        try require(grids.size == tabletGrid, "When a phone leaves the terminal or switches to Chat, the next viewer grid applies")
        grids.withdraw(tablet)
        try require(grids.isEmpty && grids.size == nil, "The Mac grid returns once no viewer shows the terminal")
        grids.request(portrait, by: phone)
        grids.takeBack()
        grids.withdraw(phone)
        try require(grids.isEmpty && grids.size == nil, "The last viewer leaving a terminal the Mac took back leaves no state behind")
        grids.request(tabletGrid, by: tablet)
        try require(grids.size == tabletGrid, "A viewer opening the terminal afterwards gets its grid without typing")
    }

    static func testPinnedFrameSize() throws {
        let grids = [TerminalGridSize(columns: 20, rows: 5), TerminalGridSize(columns: 45, rows: 50),
                     TerminalGridSize(columns: 80, rows: 24), TerminalGridSize(columns: 211, rows: 63), TerminalGridSize(columns: 400, rows: 200)]
        for cell in [CGSize(width: 7, height: 14), CGSize(width: 7.2246, height: 16.5), CGSize(width: 7.8, height: 17),
                     CGSize(width: 8.4375, height: 19.2), CGSize(width: 15.6, height: 31.0001)] {
            for scroller: CGFloat in [0, 15, 16] {
                for current in [(columns: 1, rows: 1), (columns: 87, rows: 31), (columns: 400, rows: 200)] {
                    let optimal = CGSize(width: cell.width * CGFloat(current.columns) + scroller, height: cell.height * CGFloat(current.rows))
                    for grid in grids {
                        guard let size = grid.frameSize(scaling: optimal, columns: current.columns, rows: current.rows, scrollerWidth: scroller) else {
                            throw RemoteError(message: "FAIL: No frame for \(grid) with cell \(cell)")
                        }
                        try require(Int((size.width - scroller) / cell.width) == grid.columns && Int(size.height / cell.height) == grid.rows,
                                    "SwiftTerm fits \(grid.columns)x\(grid.rows) in the pinned frame \(size) for cell \(cell)")
                        try require(size.width == size.width.rounded() && size.height == size.height.rounded(), "The pinned frame is point aligned")
                    }
                }
            }
        }
        try require(TerminalGridSize(columns: 80, rows: 24).frameSize(scaling: .zero, columns: 0, rows: 0, scrollerWidth: 15) == nil,
                    "An empty terminal has no pinned frame")
    }

    @MainActor static func testActivityValues() throws {
        let future = try JSONDecoder().decode(TerminalSummary.self, from: Data(#"{"agent":"future-agent","hasExited":true,"subagents":[]}"#.utf8))
        try require(future.agent?.title == "future-agent" && future.hasExited && future.agent?.generic != nil,
                    "A terminal summary with an unknown agent still decodes")
        let values = MobileActivityValues()
        let terminal = UUID()
        nonisolated(unsafe) var notified = false
        withObservationTracking { _ = values.terminalSummary(terminal) } onChange: { notified = true }
        values.update(SidebarActivity())
        values.update(SidebarActivity(terminals: [terminal: TerminalSummary(agent: .claude)]))
        try require(notified && values.terminalSummary(terminal)?.agent == .claude,
                    "A terminal observed before it has a summary is notified when its agent starts")
        let request = TerminalSummary(agent: .claude, status: .waitingForInput, request: "Allow git push?")
        let roundTrip = try JSONDecoder().decode(TerminalSummary.self, from: JSONEncoder().encode(request))
        try require(roundTrip == request,
                    "The request of a waiting agent reaches the phone")
        struct OldSummary: Decodable {
            var agent: ConversationAgent?
            var status: AgentStatus?
            var hasExited = false
            var subagents: [Subagent] = []
            var request: String?
        }
        let generic = TerminalSummary(agent: .generic(GenericAgent(id: "gemini", name: "Gemini CLI")), status: .working)
        let genericData = try JSONEncoder().encode(generic)
        let old = try JSONDecoder().decode(OldSummary.self, from: genericData)
        try require(old.agent == nil && old.status == .working, "An older phone decodes a generic agent as a plain terminal that keeps its status")
        let reread = try JSONDecoder().decode(TerminalSummary.self, from: genericData)
        try require(reread == generic, "A phone of this version reads a generic agent")
        let integratedData = try JSONEncoder().encode(TerminalSummary(agent: .claude, status: .working))
        let oldIntegrated = try JSONDecoder().decode(OldSummary.self, from: integratedData)
        try require(oldIntegrated.agent == .claude, "An integrated agent keeps its old shape")
        let fromOldMac = try JSONDecoder().decode(TerminalSummary.self, from: Data(#"{"agent":"codex","status":{"working":{}},"hasExited":false,"subagents":[]}"#.utf8))
        try require(fromOldMac.agent == .codex && fromOldMac.status == .working, "A phone reads the summary of an older Mac")
        let legacy = try JSONDecoder().decode(TerminalSummary.self, from: Data(#"{"hasExited":false,"subagents":[]}"#.utf8))
        try require(legacy.request == nil, "A summary from a Mac that sends no request still decodes")
        print("PASS phone sidebar activity values")
    }

    @MainActor static func repositoryActions() async throws {
        let key = UUID(), terminal = UUID()
        let requests: [RemoteRequest] = [.gitAction(terminal: terminal, key: key, action: .commit(title: "Fix", message: "Body")),
                                         .gitAction(terminal: terminal, key: key, action: .stage(["a.swift"])),
                                         .gitAction(terminal: terminal, key: key, action: .pushUpstream(GitUpstream(remote: "origin", branch: "x"))),
                                         .gitAction(terminal: terminal, key: key, action: .republish(remote: "origin", branch: "x")),
                                         .cancelGitActions(terminal: terminal, key: key), .replyToReview(terminal: terminal, key: key, thread: "T1", body: "Thanks"),
                                         .draftReply(terminal: terminal, prompt: "Draft"),
                                         .agentAction(terminal: terminal, key: key, action: .reviewFix(prompt: "Fix these", agent: "gemini")),
                                         .fixOptions(terminal: terminal, threads: ["T1", "T2"]),
                                         .agentAction(terminal: terminal, key: key, action: .changeRequest(baseBranch: "main"))]
        for request in requests {
            let decoded = try JSONDecoder().decode(RemoteRequest.self, from: JSONEncoder().encode(request.scoped(to: HekaEnvironment.mainID)))
            try require(decoded.unscoped.request.targets == [terminal] && "\(decoded.unscoped.request)" == "\(request)", "Repository action \(request) round-trips")
        }
        try require(RemoteRequest.gitAction(terminal: terminal, key: key, action: .push).timeout > .seconds(900)
                    && RemoteRequest.gitAction(terminal: terminal, key: key, action: .commit(title: "t", message: "")).timeout > .seconds(3600),
                    "A Git action may run as long as the Mac allows it")
        print("PASS repository action requests round-trip")

        try require(RemoteCapabilities.advertised(isWritable: true) == .hosted && RemoteCapabilities.advertised(isWritable: false).isEmpty,
                    "A read-only Mac advertises nothing")
        var snapshot = RemoteTerminalSnapshot(identity: UUID(), isChat: false, output: Data(), columns: 80, rows: 24, transcript: [],
                                              transcriptDropped: 0, transcriptStart: 0, transcriptAppend: nil, hasExited: false, exitCode: nil)
        snapshot.capabilities = .hosted
        let newer = try JSONEncoder().encode(snapshot)
        let decodedNewer = try JSONDecoder().decode(RemoteTerminalSnapshot.self, from: newer)
        try require(decodedNewer.capabilities == .hosted, "A phone reads the capabilities of a newer Mac")
        var object = try JSONSerialization.jsonObject(with: newer) as? [String: Any] ?? [:]
        try require(object["capabilities"] != nil, "The Mac sends its capabilities in the terminal snapshot")
        object["capabilities"] = nil
        let older = try JSONDecoder().decode(RemoteTerminalSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        try require((older.capabilities ?? []).isEmpty, "A phone paired with an older Mac sees no capabilities and stays read-only")
        object["capabilities"] = RemoteCapabilities.hosted.rawValue | 1 << 20
        let future = try JSONDecoder().decode(RemoteTerminalSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        try require(future.capabilities?.isSuperset(of: .hosted) == true, "Capabilities the phone doesn't know are ignored")
        struct OlderPhoneSnapshot: Decodable { let identity: UUID; let isReadOnly: Bool }
        try require((try? JSONDecoder().decode(OlderPhoneSnapshot.self, from: newer)) != nil, "A phone that predates capabilities keeps decoding a newer Mac")
        print("PASS capability negotiation degrades in both directions")

        let staged = GitChange(path: "new.swift", originalPath: "old.swift", indexStatus: "R", worktreeStatus: " ")
        let modified = GitChange(path: "dir/m.swift", originalPath: nil, indexStatus: " ", worktreeStatus: "M")
        let published = LocalGitSnapshot(root: "/r", branch: GitBranch(name: "feature"), headSHA: "abc", changes: [staged, modified],
                                         tracking: GitTracking(upstream: "origin/feature", ahead: 2, tracksSameBranch: true))
        func rejects(_ action: GitAction, _ local: LocalGitSnapshot, _ message: String) throws {
            do {
                try RemoteActionPolicy.validate(action, against: local)
                throw RemoteError(message: "FAIL: accepted " + message)
            } catch let error as RemoteError { try require(!error.message.hasPrefix("FAIL:"), error.message) }
        }
        try RemoteActionPolicy.validate(.stage(["dir/m.swift"]), against: published)
        try RemoteActionPolicy.validate(.unstage(["new.swift", "old.swift"]), against: published)
        try RemoteActionPolicy.validate(.stageAll, against: published)
        for path in ["../etc/passwd", "/etc/passwd", "dir/../dir/m.swift", "new.swift", "unknown.swift", "-A", ":(glob)*"] {
            try rejects(.stage([path]), published, "stage " + path)
        }
        try rejects(.stage([]), published, "an empty stage")
        try rejects(.unstage(["dir/m.swift"]), published, "unstaging an unstaged file")
        try rejects(.stage((0..<(RemoteActionPolicy.maximumPaths + 1)).map { "f\($0)" }), published, "too many paths")
        print("PASS repository paths must be changed files of the worktree")

        try RemoteActionPolicy.validate(.commit(title: "Fix", message: String(repeating: "x", count: 1_000)), against: published)
        try rejects(.commit(title: "", message: ""), published, "an empty title")
        try rejects(.commit(title: "a\nb", message: ""), published, "a multiline title")
        try rejects(.commit(title: String(repeating: "x", count: 1_025), message: ""), published, "a long title")
        try rejects(.commit(title: "Fix", message: String(repeating: "x", count: 65_537)), published, "a long description")
        let unstaged = LocalGitSnapshot(root: "/r", branch: GitBranch(name: "feature"), headSHA: "abc", changes: [modified])
        try rejects(.commit(title: "Fix", message: ""), unstaged, "a commit without staged changes")
        print("PASS commit messages are bounded")

        try RemoteActionPolicy.validate(.push, against: published)
        try rejects(.pushUpstream(GitUpstream(remote: "evil", branch: "x")), published, "a push to another remote")
        try rejects(.publish(remote: "origin", branch: "feature"), published, "publishing a published branch")
        let gone = LocalGitSnapshot(root: "/r", branch: GitBranch(name: "feature"), headSHA: "abc", changes: [],
                                    tracking: GitTracking(upstream: nil, ahead: 0, remote: "origin", tracksSameBranch: true, goneUpstream: "origin/feature", mergeState: .unmerged))
        try rejects(.push, gone, "a push after the remote branch was deleted")
        try rejects(.publish(remote: "origin", branch: "feature"), gone, "a first publish after the remote branch was deleted")
        try RemoteActionPolicy.validate(.republish(remote: "origin", branch: "feature"), against: gone)
        let local = LocalGitSnapshot(root: "/r", branch: GitBranch(name: "feature"), headSHA: "abc", changes: [],
                                     tracking: GitTracking(upstream: nil, remote: "origin"))
        try RemoteActionPolicy.validate(.publish(remote: "origin", branch: "feature"), against: local)
        try rejects(.publish(remote: "origin", branch: "other"), local, "publishing another branch")
        print("PASS push and publish follow the Mac's own offer")

        try RemoteActionPolicy.validateReply("Thanks", thread: "T1")
        for (body, thread) in [("  \n", "T1"), ("ok", ""), (String(repeating: "x", count: 65_537), "T1")] {
            do { try RemoteActionPolicy.validateReply(body, thread: thread); throw RemoteError(message: "FAIL: accepted a reply") }
            catch let error as RemoteError { try require(!error.message.hasPrefix("FAIL:"), error.message) }
        }
        try RemoteActionPolicy.validate(.changeRequest(baseBranch: "origin/main"))
        try RemoteActionPolicy.validate(.reviewFix(prompt: "Fix", agent: nil))
        try RemoteActionPolicy.validateThreads(["T1"])
        for action in [RemoteAgentAction.changeRequest(baseBranch: ""), .changeRequest(baseBranch: "-x"), .changeRequest(baseBranch: "a\nb"),
                       .changeRequest(baseBranch: String(repeating: "x", count: 257)), .reviewFix(prompt: " \n", agent: nil),
                       .reviewFix(prompt: String(repeating: "x", count: RemoteActionPolicy.maximumPromptBytes + 1), agent: nil),
                       .reviewFix(prompt: "Fix", agent: String(repeating: "x", count: RemoteAgentAction.maximumAgentIDBytes + 1))] {
            do { try RemoteActionPolicy.validate(action); throw RemoteError(message: "FAIL: accepted \(action)") }
            catch let error as RemoteError { try require(!error.message.hasPrefix("FAIL:"), error.message) }
        }
        for threads in [[], ["T1", "T1"], (0..<201).map(String.init)] {
            do { try RemoteActionPolicy.validateThreads(threads); throw RemoteError(message: "FAIL: accepted \(threads.count) threads") }
            catch let error as RemoteError { try require(!error.message.hasPrefix("FAIL:"), error.message) }
        }
        print("PASS review replies and agent actions are validated")

        let options = RemoteFixOptions(prompt: "Fix", launch: AgentLaunch(), choices: AgentChoices(integrated: [.claude], generic: [AgentCatalog.definition(id: "gemini")!]))
        let reoptions = try JSONDecoder().decode(RemoteFixOptions.self, from: JSONEncoder().encode(options))
        try require(reoptions == options, "The fix options round-trip with their agent definitions")
        let readsOnly: [RemoteRequest] = [.children(terminal: terminal, path: "/"), .text(terminal: terminal, path: "/a"), .git(terminal: terminal), .github(terminal: terminal),
                                          .branches(terminal: terminal), .conversations(terminal: terminal, fresh: false), .projectBranches(project: terminal),
                                          .fixOptions(terminal: terminal, threads: ["T1"]), .workspace(version: RemoteProtocol.version, environment: nil)]
        let writes: [RemoteRequest] = [.gitAction(terminal: terminal, key: key, action: .stageAll), .gitAction(terminal: terminal, key: key, action: .push),
                                       .cancelGitActions(terminal: terminal, key: key), .replyToReview(terminal: terminal, key: key, thread: "T", body: "x"),
                                       .draftReply(terminal: terminal, prompt: "p"), .agentAction(terminal: terminal, key: key, action: .commit),
                                       .agentAction(terminal: terminal, key: key, action: .reviewFix(prompt: "p", agent: nil)), .input(id: terminal, data: Data(), message: nil),
                                       .sendMessage(terminal: terminal, text: "x"), .newTerminal(project: terminal, worktree: terminal, opensShell: nil),
                                       .remove(removal: .terminal(terminal), branch: .keep)]
        try require(readsOnly.allSatisfy { !$0.changesTheMac } && writes.allSatisfy(\.changesTheMac)
                    && writes.allSatisfy { $0.scoped(to: HekaEnvironment.mainID).changesTheMac },
                    "Every action that changes the Mac needs a writable Mac, also when scoped: a read-only Mac refuses it before running it")

        let cancelLedger = RemoteActionLedger()
        let cancelled = UUID(), neighbour = UUID()
        async let stopped = cancelLedger.run(key: cancelled) { try await Task.sleep(for: .seconds(30)); return try .success(true) }
        async let kept = cancelLedger.run(key: neighbour) { try await Task.sleep(for: .milliseconds(200)); return try .success(true) }
        try await Task.sleep(for: .milliseconds(50))
        try require(cancelLedger.cancel(key: cancelled) && !cancelLedger.cancel(key: UUID()), "A stop request reaches only the action with its key")
        let stoppedReply = await stopped, keptReply = await kept
        try require(stoppedReply.error != nil && keptReply.error == nil && !cancelLedger.cancel(key: cancelled), "Stopping one action leaves the others running")
        print("PASS read-only requests and stopping one action")

        var now = ContinuousClock.now
        let ledger = RemoteActionLedger(now: { now })
        final class Counter { var runs = 0 }
        let counter = Counter()
        let first = UUID()
        let slow = Task { @MainActor in await ledger.run(key: first) { counter.runs += 1; try await Task.sleep(for: .milliseconds(100)); return try .success(true) } }
        let duplicate = Task { @MainActor in await ledger.run(key: first) { counter.runs += 1; return try .success(false) } }
        let (original, repeated) = await (slow.value, duplicate.value)
        try require(counter.runs == 1 && original.payload == repeated.payload, "A request repeated while it runs shares its one execution")
        let afterwards = await ledger.run(key: first) { counter.runs += 1; return try .success(false) }
        try require(counter.runs == 1 && afterwards.payload == original.payload, "A request repeated after it finished returns the remembered result")
        let failing = UUID()
        let failed = await ledger.run(key: failing) { counter.runs += 1; throw RemoteError(message: "hook failed") }
        let failedAgain = await ledger.run(key: failing) { counter.runs += 1; return try .success(true) }
        try require(counter.runs == 2 && failed.error == "hook failed" && failedAgain.error == "hook failed", "A failure is remembered and never retried under the same key")
        now = now.advanced(by: RemoteActionLedger.lifetime + .seconds(1))
        _ = await ledger.run(key: UUID()) { try .success(true) }
        try require(ledger.count == 1, "Results are forgotten after their lifetime")
        for _ in 0..<(RemoteActionLedger.capacity + 50) { _ = await ledger.run(key: UUID()) { try .success(true) } }
        try require(ledger.count <= RemoteActionLedger.capacity, "The ledger stays bounded")
        let early = UUID(), runsBefore = counter.runs
        _ = ledger.cancel(key: early)
        let lateReply = await ledger.run(key: early) { counter.runs += 1; return try .success(true) }
        try require(counter.runs == runsBefore && lateReply.error != nil, "A stop that reaches the Mac before its action keeps the action from running")
        print("PASS repository actions run once per idempotency key")

        let reported = try? RemoteReply(error: "push rejected").decode(Bool.self)
        try require(reported == nil, "A Mac error reaches the phone")
        do { _ = try RemoteReply(error: "push rejected").decode(Bool.self) }
        catch let error as RemoteError { try require(error.isReportedByMac && error.message == "push rejected", "The phone tells the Mac's answer from a transport failure") }
    }

    static func reviewSnapshotFitting() throws {
        func thread(_ index: Int, comments: Int, length: Int) -> ReviewThread {
            ReviewThread(id: "T\(index)", path: "f.swift", line: index, comments: (0..<comments).map {
                ReviewComment(id: "\(index)-\($0)", author: "ana", body: String(repeating: "x", count: length), createdAt: nil, url: nil)
            })
        }
        func snapshot(_ threads: [ReviewThread]?) -> RemoteSnapshot {
            RemoteSnapshot(repository: RemoteRepository(nameWithOwner: "o/r", url: "u", description: nil), changeRequest: nil, runs: [],
                           changeRequestError: nil, checksError: nil, reviewThreads: threads)
        }
        let small = snapshot([thread(1, comments: 2, length: 10)])
        let empty = snapshot(nil)
        let smallReply = try RemoteReply.fitting(small).decode(RemoteSnapshot.self)
        let emptyReply = try RemoteReply.fitting(empty).decode(RemoteSnapshot.self)
        try require(smallReply == small && emptyReply == empty, "A snapshot that fits travels unchanged")
        let many = snapshot((0..<400).map { thread($0, comments: 5, length: 2_000) })
        let fitted = try RemoteReply.fitting(many)
        let trimmed = try fitted.decode(RemoteSnapshot.self)
        let kept = trimmed.reviewThreads ?? []
        try require((fitted.payload?.count ?? .max) <= RemoteProtocol.maximumPayload && !kept.isEmpty
                    && kept.count + (trimmed.omittedReviewThreads ?? 0) == 400 && kept.map(\.id) == many.reviewThreads?.prefix(kept.count).map(\.id)
                    && trimmed.omittedReviewThreadsNotice != nil, "Too many review threads are trimmed from the end and counted")
        let long = snapshot([thread(1, comments: 100, length: 60_000)])
        let shortened = try RemoteReply.fitting(long).decode(RemoteSnapshot.self)
        let body = shortened.reviewThreads?.first?.comments.first?.body ?? ""
        try require(shortened.reviewThreads?.first?.comments.count == 100 && shortened.omittedReviewThreads == nil
                    && body.count == RemoteSnapshot.fittedCommentLength + 1 && body.hasSuffix("…"),
                    "Huge comments are shortened before whole threads are dropped")
        let legacy = try JSONDecoder().decode(RemoteSnapshot.self, from: Data(#"{"hosting":"gitlab","repository":{"nameWithOwner":"o/r","url":"u"},"runs":[]}"#.utf8))
        try require(legacy.omittedReviewThreads == nil && legacy.omittedReviewThreadsNotice == nil, "Older peers decode without the omitted count")
        print("PASS remote snapshots fit their review threads in one frame")
    }
}
