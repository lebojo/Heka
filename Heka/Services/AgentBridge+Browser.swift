import AppKit

extension AgentBridge {
    func executeBrowser(_ request: BridgeRequest, scope: BridgeScope) async throws -> BridgeResponse {
        let request = resolvingContext(of: request, location: location(of: request.directory, scope: scope), scope: scope)
        switch request.action {
        case "browser.open": return try await openBrowser(request, scope: scope)
        case "browser.list": return browserList(request, scope: scope)
        default: break
        }
        let found = try existingBrowser(request.paneID, scope: scope)
        switch request.action {
        case "browser.navigate": return try navigateBrowser(request, found: found)
        case "browser.reload":
            try shownPage(found.pane).reload()
            return BridgeResponse(ok: true, browser: browserState(found))
        case "browser.read":
            let text = try await shownPage(found.pane).visibleText()
            return BridgeResponse(ok: true, browser: browserState(found, text: text))
        case "browser.screenshot": return try await screenshotBrowser(request, found: found, scope: scope)
        case "browser.eval":
            guard BrowserSettings.allowsAgentJavaScript else {
                throw WorkspaceError(message: String(localized: "Running JavaScript in browser panes is off. Ask the user to turn on “Let agents run JavaScript in browser panes” in Settings → General → Browser. Use heka browser read to get the page text instead."))
            }
            let result = try await shownPage(found.pane).evaluate(request.text ?? "")
            var state = browserState(found)
            state.result = result
            return BridgeResponse(ok: true, browser: state)
        case "browser.close":
            guard !store.isReadOnly else { throw WorkspaceError(message: String(localized: "The saved organization is unreadable. Fix it, then use Retry in the app.")) }
            store.closePane(found.pane.id)
            BrowserPages.shared.remove(found.pane.id)
            return BridgeResponse(ok: true, worktreeID: found.worktree.id, removed: true)
        default: throw WorkspaceError(message: String(localized: "Unknown command: \(request.action)"))
        }
    }

    private typealias FoundBrowser = (worktree: Worktree, pane: LayoutPane, address: String)

    private func openBrowser(_ request: BridgeRequest, scope: BridgeScope) async throws -> BridgeResponse {
        guard !store.isReadOnly else { throw WorkspaceError(message: String(localized: "The saved organization is unreadable. Fix it, then use Retry in the app before opening a browser pane.")) }
        guard let worktreeID = request.worktreeID, project(containing: worktreeID, scope: scope) != nil else {
            throw WorkspaceError(message: String(localized: "Worktree not found. Use --worktree UUID, or run the command from a Heka terminal or from the folder of a worktree open in Heka."))
        }
        let address = try request.url.map { try WebAddress.normalize($0).absoluteString } ?? ""
        let key = address.hasSuffix("/") ? String(address.dropLast()) : address
        let reusable = projects(in: scope).flatMap(\.worktrees).first { $0.id == worktreeID }?.layouts.flatMap(\.panes).first {
            guard case .browser(let browser) = $0.content, !key.isEmpty else { return false }
            return (browser.url.hasSuffix("/") ? String(browser.url.dropLast()) : browser.url) == key
        }?.id
        guard let paneID = reusable ?? store.openBrowser(address, in: worktreeID, reveal: false) else {
            throw WorkspaceError(message: String(localized: "The browser pane couldn’t be opened. Open a terminal in this worktree first: a pane is shown beside a terminal."))
        }
        for _ in 0..<40 where BrowserPages.shared.existing(paneID)?.isLive != true { try await Task.sleep(for: .milliseconds(50)) }
        let found = try existingBrowser(paneID, scope: scope)
        var response = BridgeResponse(ok: true, worktreeID: worktreeID, browser: browserState(found))
        if response.browser?.isShown != true {
            response.message = String(localized: "The pane is open but not on screen yet: the page loads once its worktree is shown.")
        }
        return response
    }

    private func browserList(_ request: BridgeRequest, scope: BridgeScope) -> BridgeResponse {
        let worktrees = projects(in: scope).flatMap(\.worktrees).filter { request.worktreeID == nil || $0.id == request.worktreeID }
        let states = worktrees.flatMap { worktree in
            worktree.layouts.flatMap(\.panes).compactMap { pane -> BrowserState? in
                guard case .browser(let browser) = pane.content else { return nil }
                return browserState((worktree, pane, browser.url))
            }
        }
        return BridgeResponse(ok: true, browsers: states)
    }

    private func navigateBrowser(_ request: BridgeRequest, found: FoundBrowser) throws -> BridgeResponse {
        let address = try WebAddress.normalize(request.url ?? "")
        var response = BridgeResponse(ok: true, worktreeID: found.worktree.id)
        if let page = BrowserPages.shared.existing(found.pane.id), page.isShown {
            page.open(address.absoluteString)
        } else {
            guard !store.isReadOnly else { throw WorkspaceError(message: String(localized: "The saved organization is unreadable. Fix it, then use Retry in the app.")) }
            store.setBrowserURL(address.absoluteString, ofPane: found.pane.id)
            response.message = String(localized: "The pane isn’t shown: it loads this address once its worktree is shown.")
        }
        var state = browserState((found.worktree, found.pane, address.absoluteString))
        state.url = address.absoluteString
        response.browser = state
        return response
    }

    private func screenshotBrowser(_ request: BridgeRequest, found: FoundBrowser, scope: BridgeScope) async throws -> BridgeResponse {
        guard let callerID = request.worktreeID, let caller = projects(in: scope).flatMap(\.worktrees).first(where: { $0.id == callerID }) else {
            throw WorkspaceError(message: String(localized: "Run heka browser screenshot from a Heka terminal or from the folder of a worktree: the image is written inside that worktree."))
        }
        let destination = try screenshotDestination(request.path ?? "", in: caller, scope: scope)
        let data = try await shownPage(found.pane).screenshot()
        do { try data.write(to: destination, options: .atomic) }
        catch { throw WorkspaceError(message: String(localized: "Couldn’t write the screenshot: \(error.localizedDescription)")) }
        return BridgeResponse(ok: true, worktreeID: caller.id, path: destination.path, browser: browserState(found))
    }

    private func screenshotDestination(_ path: String, in worktree: Worktree, scope: BridgeScope) throws -> URL {
        let outside = WorkspaceError(message: String(localized: "The screenshot must be a .png file inside the current worktree."))
        guard let hostPath = scope.isHost ? path : scope.pathMap.hostPath(forContainer: path) else { throw outside }
        let destination = URL(fileURLWithPath: hostPath).standardizedFileURL
        let root = WorkspacePath.canonical(URL(fileURLWithPath: worktree.path))
        let folder = WorkspacePath.canonical(destination.deletingLastPathComponent())
        guard destination.pathExtension.lowercased() == "png", folder == root || folder.hasPrefix(root + "/") else { throw outside }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: destination.path, isDirectory: &isDirectory), isDirectory.boolValue || (try? destination.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw WorkspaceError(message: String(localized: "The screenshot path is a folder or a link. Choose a new .png file name."))
        }
        return destination
    }

    private func existingBrowser(_ id: UUID?, scope: BridgeScope) throws -> FoundBrowser {
        for worktree in projects(in: scope).flatMap(\.worktrees) {
            for layout in worktree.layouts {
                if let pane = layout.pane(id ?? UUID()), case .browser(let browser) = pane.content { return (worktree, pane, browser.url) }
            }
        }
        throw WorkspaceError(message: String(localized: "Browser pane not found. Get its UUID with heka browser list."))
    }

    private func shownPage(_ pane: LayoutPane) throws -> BrowserPage {
        guard let page = BrowserPages.shared.existing(pane.id), page.isShown else { throw BrowserError.notShown }
        return page
    }

    private func browserState(_ found: FoundBrowser, text: String? = nil) -> BrowserState {
        let page = BrowserPages.shared.existing(found.pane.id)
        let isShown = page?.isShown == true
        return BrowserState(paneID: found.pane.id, worktreeID: found.worktree.id, url: page?.url?.absoluteString ?? found.address,
                            title: isShown ? page?.title : nil, isShown: isShown, isLoading: isShown ? page?.isLoading : nil,
                            failure: page?.failure?.summary, text: text)
    }
}
