import Foundation

enum AutomationField: Hashable, Sendable {
    case name, project, branch, options, prompt, trigger
}

extension Automation {
    static let maximumNameLength = 80
    static let maximumPromptLength = 100_000
    static let maximumOptionLength = 100

    var trimmed: Automation {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.model = Self.option(model)
        copy.effort = Self.option(effort)
        copy.mode = Self.option(mode)
        if case .newWorktree(let template) = workspace {
            copy.workspace = .newWorktree(branchTemplate: template.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        switch trigger {
        case .weekly(let weekdays, let hour, let minute): copy.trigger = .weekly(weekdays: Array(Set(weekdays)).sorted(), hour: hour, minute: minute)
        case .issueLabeled(let label): copy.trigger = .issueLabeled(label: label.trimmingCharacters(in: .whitespacesAndNewlines))
        default: break
        }
        return copy
    }

    func issues(among others: [Automation], projects: [UUID]) -> [AutomationField: String] {
        let draft = trimmed
        var issues: [AutomationField: String] = [:]
        if draft.name.isEmpty {
            issues[.name] = String(localized: "Enter a name.")
        } else if draft.name.count > Self.maximumNameLength {
            issues[.name] = String(localized: "Use a name of \(Self.maximumNameLength) characters at most.")
        } else if UUID(uuidString: draft.name) != nil {
            issues[.name] = String(localized: "A name can’t be a UUID.")
        } else if others.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(draft.name) == .orderedSame }) {
            issues[.name] = String(localized: "An automation named “\(draft.name)” already exists.")
        }
        if !projects.contains(projectID) {
            issues[.project] = String(localized: "This project is no longer in Heka. Choose another project.")
        }
        if case .newWorktree(let template) = draft.workspace, let issue = Self.branchIssue(template) { issues[.branch] = issue }
        if [draft.model, draft.effort, draft.mode].compactMap({ $0 }).contains(where: { !Self.isValidOption($0) }) {
            issues[.options] = String(localized: "Model, effort and mode are single words of \(Self.maximumOptionLength) characters at most that don’t start with “-”.")
        }
        if draft.prompt.isEmpty {
            issues[.prompt] = String(localized: "Enter the prompt to send to the agent.")
        } else if draft.prompt.count > Self.maximumPromptLength {
            issues[.prompt] = String(localized: "The prompt is too long: \(Self.maximumPromptLength) characters at most.")
        }
        if let issue = draft.trigger.issue { issues[.trigger] = issue }
        return issues
    }

    func validated(among others: [Automation], projects: [UUID]) throws -> Automation {
        let found = issues(among: others, projects: projects)
        let order: [AutomationField] = [.name, .project, .branch, .options, .trigger, .prompt]
        if let message = order.compactMap({ found[$0] }).first { throw WorkspaceError(message: message) }
        return trimmed
    }

    private static func option(_ value: String?) -> String? {
        let text = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    private static func isValidOption(_ value: String) -> Bool {
        value.count <= maximumOptionLength && !value.hasPrefix("-") && !value.contains(where: { $0.isWhitespace || $0.isNewline })
    }

    private static func branchIssue(_ template: String) -> String? {
        let forbidden = CharacterSet(charactersIn: "~^:?*[\\").union(.whitespacesAndNewlines).union(.controlCharacters)
        let sample = template.replacingOccurrences(of: "<name>", with: "name").replacingOccurrences(of: "<date>", with: "date")
        guard !template.isEmpty, !template.hasPrefix("-"), !template.hasPrefix("/"), !template.hasSuffix("/"), !sample.contains(".."),
              !sample.contains("<"), !sample.contains(">"), sample.rangeOfCharacter(from: forbidden) == nil,
              !sample.contains("//"), !sample.contains("@{"), !sample.contains("/."), !sample.hasPrefix("."), !sample.hasSuffix("."), !sample.split(separator: "/").contains(where: { $0.hasSuffix(".lock") }) else {
            return String(localized: "Enter a branch name template without spaces, for example \(AutomationWorkspace.defaultBranchTemplate).")
        }
        guard template.contains("<date>") else {
            return String(localized: "Add <date> to the template, so each run gets its own branch.")
        }
        return nil
    }
}

extension AutomationTrigger {
    static let maximumLabelLength = 100

    var issue: String? {
        switch self {
        case .interval(let minutes):
            guard (Self.minimumInterval...Self.maximumInterval).contains(minutes) else {
                return String(localized: "Choose an interval from \(Self.minimumInterval) minutes to 7 days.")
            }
        case .daily(let hour, let minute):
            guard Self.isTime(hour, minute) else { return Self.timeIssue }
        case .weekly(let weekdays, let hour, let minute):
            guard !weekdays.isEmpty, weekdays.allSatisfy((1...7).contains) else { return String(localized: "Choose at least one day of the week.") }
            guard Self.isTime(hour, minute) else { return Self.timeIssue }
        case .issueLabeled(let label):
            guard !label.isEmpty, label.count <= Self.maximumLabelLength, !label.contains(where: { $0 == "," || $0.isNewline }) else {
                return String(localized: "Enter the issue label to watch, without a comma.")
            }
        case .changeRequestOpened, .checkFailed:
            break
        }
        return nil
    }

    private static var timeIssue: String { String(localized: "Enter a time from 00:00 to 23:59.") }

    private static func isTime(_ hour: Int, _ minute: Int) -> Bool {
        (0...23).contains(hour) && (0...59).contains(minute)
    }
}
