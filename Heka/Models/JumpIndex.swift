import Foundation

struct JumpItem: Identifiable, Equatable, Sendable {
    let target: JumpTarget
    let title: String
    let subtitle: String
    let symbol: String
    var agent: ConversationAgent? = nil
    var status: AgentStatus? = nil
    var shortcut: String? = nil
    let searchableTitle: FuzzyText
    let searchableText: FuzzyText

    var id: JumpTarget { target }

    var isTerminal: Bool {
        if case .terminal = target { return true }
        return false
    }

    init(target: JumpTarget, title: String, details: [String?], symbol: String,
         agent: ConversationAgent? = nil, status: AgentStatus? = nil, shortcut: String? = nil) {
        self.target = target
        self.title = title
        subtitle = details.compactMap { $0 }.joined(separator: " · ")
        self.symbol = symbol
        self.agent = agent
        self.status = status
        self.shortcut = shortcut
        searchableTitle = FuzzyText(title)
        searchableText = FuzzyText(title + " " + subtitle)
    }
}

struct JumpCommand: Equatable, Sendable {
    let action: ShortcutAction
    let title: String
    let shortcut: String
}

struct JumpSource {
    var environments: [HekaEnvironment] = [.main]
    var folders: [ProjectFolder] = []
    var projects: [Project] = []
    var commands: [JumpCommand] = []
    var recentTerminals: [UUID] = []
    var selectedTerminal: UUID? = nil
    var summary: (UUID) -> TerminalSummary? = { _ in nil }
    var branch: (String) -> GitBranch? = { _ in nil }
}

struct JumpIndex: Sendable {
    static let resultLimit = 50
    private static let titleBonus = 40

    let items: [JumpItem]

    var isEmpty: Bool { items.isEmpty }

    init(_ source: JumpSource) {
        let showsEnvironment = source.environments.count > 1
        let environmentNames = Dictionary(source.environments.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let folderNames = Dictionary(source.folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        func environmentName(_ id: UUID) -> String? { showsEnvironment ? environmentNames[id] : nil }

        var terminals: [JumpItem] = []
        var places: [JumpItem] = []
        if showsEnvironment {
            places += source.environments.map { environment in
                JumpItem(target: .environment(environment.id), title: environment.name,
                         details: [String(localized: "Environment")], symbol: environment.displaySymbol.rawValue)
            }
        }
        places += source.folders.map { folder in
            JumpItem(target: .folder(folder.id), title: folder.name,
                     details: [environmentName(folder.environment), folder.parentID.flatMap { folderNames[$0] }, String(localized: "Virtual Folder")],
                     symbol: folder.appearance.displaySymbol.rawValue)
        }
        for project in source.projects {
            let environment = environmentName(project.environment)
            places.append(JumpItem(target: .project(project.id), title: project.name,
                                   details: [environment, project.folderID.flatMap { folderNames[$0] }, String(localized: "Project")],
                                   symbol: project.appearance.displaySymbol.rawValue))
            places += project.worktreeGroups.map { group in
                JumpItem(target: .worktreeGroup(projectID: project.id, groupID: group.id), title: group.name,
                         details: [environment, project.name, String(localized: "Worktree Group")], symbol: "rectangle.stack")
            }
            for worktree in project.worktrees {
                let branch = source.branch(worktree.path)?.name
                let location = branch ?? worktree.displayName
                if !worktree.isPrimary {
                    places.append(JumpItem(target: .worktree(projectID: project.id, worktreeID: worktree.id), title: worktree.displayName,
                                           details: [environment, project.name, branch == worktree.displayName ? nil : branch],
                                           symbol: "arrow.triangle.branch"))
                }
                terminals += worktree.terminals.map { terminal in
                    let summary = source.summary(terminal.id)
                    return JumpItem(target: .terminal(terminal.id), title: terminal.name, details: [environment, project.name, location],
                                    symbol: "terminal", agent: summary?.agent, status: summary?.status)
                }
            }
        }
        let commands = source.commands.map { command in
            JumpItem(target: .command(command.action), title: command.title, details: [String(localized: "Command")],
                     symbol: "command", shortcut: command.shortcut)
        }
        items = Self.byRecency(terminals, recent: source.recentTerminals, selected: source.selectedTerminal) + places + commands
    }

    func results(matching query: String) -> [JumpItem] {
        var matcher = FuzzyMatcher(query: query)
        guard !matcher.isEmpty else { return Array(items.prefix(Self.resultLimit)) }
        var matches: [(score: Int, index: Int)] = []
        for index in items.indices {
            if let score = matcher.score(items[index].searchableTitle) {
                matches.append((score + Self.titleBonus, index))
            } else if let score = matcher.score(items[index].searchableText) {
                matches.append((score, index))
            }
        }
        matches.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
        return matches.prefix(Self.resultLimit).map { items[$0.index] }
    }

    private static func byRecency(_ terminals: [JumpItem], recent: [UUID], selected: UUID?) -> [JumpItem] {
        let unranked = recent.count + 1
        var ranks = Dictionary(recent.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        if let selected, ranks[selected] != nil { ranks[selected] = recent.count }
        func rank(_ item: JumpItem) -> Int {
            guard case .terminal(let id) = item.target else { return unranked }
            return ranks[id] ?? unranked
        }
        return terminals.enumerated().sorted { first, second in
            let firstWaits = first.element.status == .waitingForInput
            let secondWaits = second.element.status == .waitingForInput
            if firstWaits != secondWaits { return firstWaits }
            let firstRank = rank(first.element)
            let secondRank = rank(second.element)
            return firstRank != secondRank ? firstRank < secondRank : first.offset < second.offset
        }.map(\.element)
    }
}
