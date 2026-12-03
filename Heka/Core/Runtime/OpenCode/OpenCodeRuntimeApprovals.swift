import Foundation

struct OpenCodeRuntimeFormField: Equatable, Sendable {
    enum Kind: String, Sendable {
        case string, number, integer, boolean, multiselect, other
    }

    struct Option: Equatable, Sendable {
        let value: String
        let label: String
        var detail: String?
    }

    let key: String
    let kind: Kind
    var options: [Option] = []
    var defaultValue: RuntimeJSON?

    static let yes = String(localized: "Yes", comment: "Answer to an OpenCode yes or no question")
    static let no = String(localized: "No", comment: "Answer to an OpenCode yes or no question")

    var choices: [String] {
        kind == .boolean ? [Self.yes, Self.no] : options.map(\.label)
    }

    var choiceDetails: [String: String]? {
        let details = options.compactMap { option in option.detail.flatMap { $0.isEmpty ? nil : (option.label, $0) } }
        return details.isEmpty ? nil : Dictionary(details, uniquingKeysWith: { first, _ in first })
    }

    func value(for answer: String) -> RuntimeJSON {
        let answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .boolean:
            return .bool([Self.yes.lowercased(), "yes", "true", "y", "1"].contains(answer.lowercased()))
        case .number, .integer:
            return Double(answer).map(RuntimeJSON.number) ?? .string(answer)
        case .multiselect:
            return .array(AgentApproval.picks(in: answer, offering: options.flatMap { [$0.label, $0.value] }).map { .string(optionValue(for: $0)) })
        case .string, .other:
            return .string(optionValue(for: answer))
        }
    }

    private func optionValue(for answer: String) -> String {
        options.first { $0.label.trimmingCharacters(in: .whitespacesAndNewlines) == answer || $0.value == answer }?.value ?? answer
    }
}

enum OpenCodeRuntimePending: Equatable, Sendable {
    case permission(action: String, save: [String])
    case form(id: String, field: OpenCodeRuntimeFormField)

    var formID: String? {
        if case .form(let id, _) = self { id } else { nil }
    }
}

enum OpenCodeRuntimeApprovals {
    static let shellActions: Set<String> = ["shell", "bash"]
    static let editActions: Set<String> = ["edit", "write", "patch", "apply_patch", "multiedit"]

    static func permission(_ data: RuntimeJSON) -> (AgentApproval, OpenCodeRuntimePending)? {
        guard let id = data["id"]?.string, let action = data["action"]?.string else { return nil }
        let resources = data["resources"]?.array?.compactMap(\.string) ?? []
        let save = data["save"]?.array?.compactMap(\.string) ?? []
        let metadata = data["metadata"]
        let message = data["message"]?.string
        let toolCallID = data["source"]?["id"]?.string
        let decisions: [AgentApproval.Decision] = [.allowOnce, .allowForSession, .deny]
        let pending = OpenCodeRuntimePending.permission(action: action, save: save.isEmpty ? resources : save)
        if shellActions.contains(action) {
            let command = metadata?["command"]?.string ?? resources.joined(separator: "\n")
            return (AgentApproval(id: id, kind: .command, title: String(localized: "Run this command?"), detail: message,
                                  command: command, decisions: decisions, toolCallID: toolCallID), pending)
        }
        if editActions.contains(action) {
            let files = metadata?["files"]?.array ?? []
            let filePaths = files.compactMap { $0["file"]?.string }
            let paths = filePaths.isEmpty ? resources : filePaths
            let patches = files.compactMap { $0["patch"]?.string }
            return (AgentApproval(id: id, kind: .fileChange, title: String(localized: "Allow these file changes?"), detail: message,
                                  paths: paths, diff: patches.isEmpty ? nil : patches.joined(separator: "\n"),
                                  decisions: decisions, toolCallID: toolCallID), pending)
        }
        let detail = [message, resources.filter { $0 != "*" }.joined(separator: "\n")].compactMap { $0 }.filter { !$0.isEmpty }
        return (AgentApproval(id: id, kind: .permission, title: String(localized: "Allow OpenCode to use \(action)?"),
                              detail: detail.isEmpty ? nil : detail.joined(separator: "\n\n"),
                              paths: action == "read" || action == "external_directory" ? resources.filter { $0 != "*" } : [],
                              decisions: decisions, toolCallID: toolCallID), pending)
    }

    static func form(_ form: RuntimeJSON) -> [(AgentApproval, OpenCodeRuntimePending)] {
        guard let formID = form["id"]?.string else { return [] }
        let toolCallID = form["metadata"]?["tool"]?["id"]?.string
        let fields = (form["fields"]?.array ?? []).filter { $0["hidden"]?.bool != true && $0["type"]?.string != "external" }
        return fields.compactMap { raw in
            guard let field = field(raw) else { return nil }
            let id = fields.count == 1 ? formID : "\(formID)#\(field.key)"
            let question = raw["description"]?.string ?? raw["title"]?.string ?? form["title"]?.string ?? ""
            let header = raw["description"] == nil ? nil : raw["title"]?.string
            let freeform = raw["custom"]?.bool ?? (field.kind != .boolean && field.options.isEmpty)
            let approval = AgentApproval(id: id, kind: .question, title: question, detail: header, choices: field.choices,
                                         allowsFreeform: freeform, decisions: [.cancel], toolCallID: toolCallID,
                                         choiceDetails: field.choiceDetails, isMultipleChoice: field.kind == .multiselect ? true : nil)
            return (approval, .form(id: formID, field: field))
        }
    }

    static func field(_ raw: RuntimeJSON) -> OpenCodeRuntimeFormField? {
        guard let key = raw["key"]?.string else { return nil }
        let kind = raw["type"]?.string.flatMap(OpenCodeRuntimeFormField.Kind.init(rawValue:)) ?? .other
        let options = (raw["options"]?.array ?? []).compactMap { option -> OpenCodeRuntimeFormField.Option? in
            guard let value = option["value"]?.string else { return nil }
            return .init(value: value, label: option["label"]?.string ?? value, detail: option["description"]?.string)
        }
        return OpenCodeRuntimeFormField(key: key, kind: kind, options: options, defaultValue: raw["default"])
    }

    static func permissionReply(for response: AgentApprovalResponse) -> RuntimeJSON {
        switch response {
        case .decision(.allowOnce), .decision(.allowForSession): ["decision": "once"]
        case .decision(.deny), .decision(.cancel): ["decision": "reject"]
        case .answer(let text): ["decision": "reject", "message": .string(text)]
        }
    }

    static func sessionRules(adding action: String, save: [String], to rules: [RuntimeJSON]) -> RuntimeJSON {
        let allowed = save.map { RuntimeJSON.object(["action": .string(action), "resource": .string($0), "effect": "allow"]) }
        return .array(rules + allowed.filter { !rules.contains($0) })
    }
}
