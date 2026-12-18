import Foundation

enum SessionDisplayMode: String, CaseIterable, Identifiable {
    case chat, terminal
    var id: String { rawValue }
    var title: String { self == .chat ? "Chat" : "Terminal" }
    var symbol: String { self == .chat ? "bubble.left.and.bubble.right" : "terminal" }
}

struct McpAppReference: Codable, Hashable, Sendable {
    let server: String
    let tool: String
    let resourceURI: String
    let callID: String
}

struct SessionMessage: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case input, output, assistant, reasoning, commandResult, tool, notice }
    enum ToolState: String, Codable, Sendable {
        case running, completed, failed

        var symbol: String {
            switch self {
            case .running: "gearshape"
            case .completed: "checkmark.circle"
            case .failed: "exclamationmark.circle"
            }
        }
    }

    enum Presentation: Equatable, Sendable {
        case input, assistant, reasoning, commandResult, tool, output, notice
        case question([SessionUserQuestion])
        case app(McpAppReference)
    }

    let id: String
    let kind: Kind
    var text: String
    var title: String?
    var toolState: ToolState?
    var detail: String?
    var app: McpAppReference?

    var userQuestions: [SessionUserQuestion] {
        guard kind == .tool, let title, Self.questionTools.contains(title), let detail,
              let data = detail.data(using: .utf8),
              let request = try? JSONDecoder().decode(SessionUserQuestion.Request.self, from: data) else { return [] }
        return request.questions
    }

    var presentation: Presentation {
        switch kind {
        case .input: return .input
        case .assistant: return .assistant
        case .reasoning: return .reasoning
        case .commandResult: return .commandResult
        case .output: return .output
        case .notice: return .notice
        case .tool:
            if let app { return .app(app) }
            let questions = userQuestions
            return questions.isEmpty ? .tool : .question(questions)
        }
    }

    static let questionTools: Set<String> = ["AskUserQuestion", "question"]

    var displayedToolState: ToolState { toolState ?? .running }

    var isAwaitingAnswer: Bool { displayedToolState == .running }

    var questionAnswer: String? {
        toolState != .running && text != detail ? text : nil
    }

    init(id: String = UUID().uuidString, kind: Kind, text: String, title: String? = nil, toolState: ToolState? = nil, detail: String? = nil,
         app: McpAppReference? = nil) {
        self.id = id
        self.app = app
        self.title = title
        self.toolState = toolState
        self.kind = kind
        self.text = text
        self.detail = detail
    }
}

struct SessionUserQuestion: Decodable, Equatable, Identifiable, Sendable {
    struct Request: Decodable, Sendable {
        let questions: [SessionUserQuestion]
    }

    struct Option: Decodable, Equatable, Identifiable, Sendable {
        let label: String
        let description: String?

        var id: String { label }

        var detail: String? { description?.isEmpty == false ? description : nil }
    }

    let header: String?
    let question: String
    let multiSelect: Bool?
    let options: [Option]?

    private enum CodingKeys: String, CodingKey {
        case header, question, multiSelect, multiple, options
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        header = try container.decodeIfPresent(String.self, forKey: .header)
        question = try container.decode(String.self, forKey: .question)
        multiSelect = try container.decodeIfPresent(Bool.self, forKey: .multiSelect)
            ?? container.decodeIfPresent(Bool.self, forKey: .multiple)
        options = try container.decodeIfPresent([Option].self, forKey: .options)
    }

    var id: String { question }
    var heading: String? { header?.isEmpty == false ? header : nil }
    var choices: [Option] { options ?? [] }
    var choiceSymbol: String { multiSelect == true ? "square" : "circle" }
}

struct SessionTextAppend: Codable, Sendable {
    let id: String
    let keeping: Int
    let text: String

    func applied(to previous: String) -> String? {
        guard (0...previous.utf8.count).contains(keeping) else { return nil }
        return String(decoding: previous.utf8.prefix(keeping), as: UTF8.self) + text
    }
}

struct SessionTranscriptDelta: Sendable {
    let dropped: Int
    let start: Int
    let messages: [SessionMessage]
    let append: SessionTextAppend?

    init(previous: [SessionMessage], current: [SessionMessage]) {
        dropped = current.first.flatMap { first in previous.firstIndex { $0.id == first.id } } ?? previous.count
        let kept = previous.dropFirst(dropped)
        let firstChanged = zip(kept, current).prefix { $0 == $1 }.count
        if kept.count == current.count, firstChanged == current.count - 1,
           let old = kept.last, let new = current.last,
           old.id == new.id, old.kind == new.kind, old.title == new.title, old.toolState == new.toolState, old.detail == new.detail, old.app == new.app,
           case let shared = Self.sharedScalarBytes(old.text, new.text), shared > 0 {
            start = current.count
            messages = []
            append = SessionTextAppend(id: new.id, keeping: shared, text: String(decoding: new.text.utf8.dropFirst(shared), as: UTF8.self))
        } else {
            start = firstChanged
            messages = Array(current.dropFirst(firstChanged))
            append = nil
        }
    }

    private static func sharedScalarBytes(_ old: String, _ new: String) -> Int {
        let newBytes = Array(new.utf8)
        var shared = zip(old.utf8, newBytes).prefix { $0 == $1 }.count
        while shared > 0, shared < newBytes.count, newBytes[shared] & 0xC0 == 0x80 { shared -= 1 }
        return shared
    }
}

struct ChatJournalRead: Sendable {
    var messages: [SessionMessage]
    var options = AgentOptionsReport()
    var defaults = AgentOptionsReport()
}

enum SessionChatSource: String, Codable, Sendable {
    case terminal, claude, codex, copilot
    case openCode = "opencode"
}

extension Array where Element == SessionMessage {
    mutating func trimHistory(keepingAtLeast minimum: Int) {
        var bytes = reduce(0) { $0 + $1.text.utf8.count + ($1.detail?.utf8.count ?? 0) }
        var dropped = 0
        while count - dropped > minimum && (count - dropped > 200 || bytes > 262_144) {
            bytes -= self[dropped].text.utf8.count + (self[dropped].detail?.utf8.count ?? 0)
            dropped += 1
        }
        removeFirst(dropped)
    }
}
