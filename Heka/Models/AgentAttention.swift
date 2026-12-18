import Foundation

struct AgentNotificationSettings: Codable, Equatable, Sendable {
    var needsInput = false
    var finished = false
    var badge = false

    var notifies: Bool { needsInput || finished }
    var isActive: Bool { notifies || badge }
}

struct AgentAttention: Sendable {
    enum Kind: String, Sendable {
        case needsInput, finished
    }

    enum Event: Equatable, Sendable {
        case notify(UUID, Kind)
        case clear(UUID)
    }

    private struct Entry: Sendable {
        var status: AgentStatus
        var workingSince: Date?
        var isPosted = false
    }

    static let minimumWork: TimeInterval = 5

    private var entries: [UUID: Entry] = [:]

    var isEmpty: Bool { entries.isEmpty }
    var posted: [UUID] { entries.filter(\.value.isPosted).map(\.key) }

    mutating func update(statuses: [UUID: AgentStatus], focused: Set<UUID>, announcedElsewhere: Set<UUID> = [],
                         settings: AgentNotificationSettings, now: Date) -> [Event] {
        guard settings.notifies else { return reset() }
        var events: [Event] = []
        for (id, entry) in entries where statuses[id] == nil {
            entries[id] = nil
            if entry.isPosted { events.append(.clear(id)) }
        }
        for (id, status) in statuses {
            guard var entry = entries[id] else {
                entries[id] = Entry(status: status, workingSince: status == .working ? now : nil)
                continue
            }
            let previous = entry.status
            guard previous != status else {
                if entry.isPosted, focused.contains(id) {
                    entries[id]?.isPosted = false
                    events.append(.clear(id))
                }
                continue
            }
            var kind = Self.kind(from: entry, to: status, settings: settings, now: now)
            if kind == .needsInput, announcedElsewhere.contains(id) { kind = nil }
            entry.status = status
            switch status {
            case .working: if previous != .waitingForInput || entry.workingSince == nil { entry.workingSince = now }
            case .ready: entry.workingSince = nil
            case .waitingForInput: break
            }
            if let kind, !focused.contains(id) {
                entry.isPosted = true
                events.append(.notify(id, kind))
            } else if entry.isPosted {
                entry.isPosted = false
                events.append(.clear(id))
            }
            entries[id] = entry
        }
        return events
    }

    mutating func reset() -> [Event] {
        let events = posted.map(Event.clear)
        entries = [:]
        return events
    }

    private static func kind(from entry: Entry, to status: AgentStatus, settings: AgentNotificationSettings, now: Date) -> Kind? {
        guard entry.status == .working else { return nil }
        switch status {
        case .working: return nil
        case .waitingForInput: return settings.needsInput ? .needsInput : nil
        case .ready:
            guard settings.finished, let start = entry.workingSince, now.timeIntervalSince(start) >= minimumWork else { return nil }
            return .finished
        }
    }
}

struct AgentNotificationContent: Equatable, Sendable {
    static let requestLimit = 200

    let title: String
    let subtitle: String
    let body: String

    init(title: String, subtitle: String = "", body: String) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
    }

    init(kind: AgentAttention.Kind, terminal: String, project: String, branch: String?, environment: String?, request: String?) {
        title = terminal
        subtitle = [project, branch, environment].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        switch kind {
        case .needsInput: body = Self.clipped(request) ?? String(localized: "The agent is waiting for your approval or your answer.")
        case .finished: body = String(localized: "The agent finished its turn and is ready for your next message.")
        }
    }

    static func clipped(_ request: String?) -> String? {
        guard let text = request?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text.count > requestLimit ? String(text.prefix(requestLimit)) + "…" : text
    }
}
