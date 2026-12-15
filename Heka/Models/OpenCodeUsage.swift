import Foundation

extension ProviderUsage {
    static let openCodeSessionLimit = 5

    static func openCode(sessions: Data, limits: Data?, now: Date = .now) throws -> ProviderUsage {
        let list = try JSONDecoder().decode(OpenCodeSessionsPayload.self, from: sessions)
        let recorded = (list.data ?? [])
            .compactMap(\.item)
            .filter { $0.tokens.total > 0 }
        let items = recorded
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            .prefix(openCodeSessionLimit)
        let console = limits.flatMap { try? JSONDecoder().decode(OpenCodeLimitsPayload.self, from: $0) }?.data
        let go = console?.go
        let windows = [go?.rolling?.window(.rolling), go?.weekly?.window(.weekly), go?.monthly?.window(.monthly)].compactMap { $0 }
            + (console?.budgets ?? []).enumerated().compactMap { $1.window(fallbackID: String($0)) }
        var gaps: [UsageGap] = []
        if console == nil { gaps.append(.openCodeLimits) }
        if items.isEmpty { gaps.append(.openCodeSessions) }
        return ProviderUsage(provider: .openCode, plan: go?.isEmpty == false ? "Go" : nil, windows: windows, spend: nil, updatedAt: now,
                             breakdown: items.isEmpty ? nil : UsageBreakdown(kind: .openCodeSessions, items: Array(items)), gaps: gaps,
                             tokenTotal: items.isEmpty ? nil : recorded.reduce(0) { $0 + $1.tokens.total }, tokenTotalSessions: recorded.count)
    }
}

private struct OpenCodeSessionsPayload: Decodable {
    let data: [OpenCodeSessionPayload]?
}

private struct OpenCodeSessionPayload: Decodable {
    struct Tokens: Decodable {
        struct Cache: Decodable {
            let read: Int?
            let write: Int?
        }
        let input: Int?
        let output: Int?
        let reasoning: Int?
        let cache: Cache?
    }
    struct Time: Decodable {
        let created: UsageTimestamp?
        let updated: UsageTimestamp?
    }
    let id: String?
    let title: String?
    let cost: Double?
    let tokens: Tokens?
    let time: Time?

    var item: UsageBreakdownItem? {
        guard let id else { return nil }
        let usage = UsageTokens(input: max(0, tokens?.input ?? 0), output: max(0, tokens?.output ?? 0), reasoning: max(0, tokens?.reasoning ?? 0),
                                cacheRead: max(0, tokens?.cache?.read ?? 0), cacheWrite: max(0, tokens?.cache?.write ?? 0))
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return UsageBreakdownItem(id: id, title: name.isEmpty ? String(localized: "Untitled session") : name,
                                  date: time?.updated?.date ?? time?.created?.date, tokens: usage, requests: nil, premiumRequests: nil,
                                  cost: cost.flatMap { $0 > 0 && $0.isFinite ? $0 : nil })
    }
}

private struct OpenCodeLimitsPayload: Decodable {
    let data: OpenCodeConsolePayload?
}

private struct OpenCodeConsolePayload: Decodable {
    struct Go: Decodable {
        let rolling: OpenCodeGoWindowPayload?
        let weekly: OpenCodeGoWindowPayload?
        let monthly: OpenCodeGoWindowPayload?
        var isEmpty: Bool { rolling == nil && weekly == nil && monthly == nil }
    }
    let go: Go?
    let budgets: [OpenCodeBudgetPayload]?
}

private struct OpenCodeGoWindowPayload: Decodable {
    let percent: Double?
    let resetsAt: UsageTimestamp?

    func window(_ kind: UsageWindowKind) -> UsageWindow? {
        guard let percent, percent.isFinite else { return nil }
        return UsageWindow(kind: kind, usedPercent: min(100, max(0, percent)), resetsAt: resetsAt?.date)
    }
}

private struct OpenCodeBudgetPayload: Decodable {
    struct Model: Decodable { let name: String? }
    let id: String?
    let limit: Double?
    let spent: Double?
    let coverage: String?
    let models: [Model]?

    func window(fallbackID: String) -> UsageWindow? {
        guard let limit, limit > 0, limit.isFinite else { return nil }
        let spent = max(0, spent.flatMap { $0.isFinite ? $0 : nil } ?? 0)
        let names = (models ?? []).compactMap(\.name).joined(separator: ", ")
        let scope = coverage == "all" || names.isEmpty ? String(localized: "All models") : names
        return UsageWindow(kind: .budget(scope, id: id ?? fallbackID), usedPercent: min(999, spent / limit * 100), resetsAt: nil,
                           amount: UsageAmount(used: spent, limit: limit, unit: .currency("USD")))
    }
}
