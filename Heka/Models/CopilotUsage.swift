import Foundation

struct CopilotUsageRecord: Equatable, Sendable {
    let model: String
    let title: String
    let date: Date
    let premiumRequests: Double
    let tokens: UsageTokens

    static func records(inLog data: Data) -> [CopilotUsageRecord] {
        let decoder = JSONDecoder()
        let marker = Data("\"session.usage_record\"".utf8)
        return data.split(separator: UInt8(ascii: "\n")).compactMap { line in
            guard line.range(of: marker) != nil, let event = try? decoder.decode(CopilotUsageEvent.self, from: Data(line)) else { return nil }
            return event.record
        }
    }
}

extension ProviderUsage {
    static func copilot(from data: Data, records: [CopilotUsageRecord], now: Date = .now) throws -> ProviderUsage {
        let payload = try JSONDecoder().decode(CopilotUserPayload.self, from: data)
        let resetsAt = payload.resetDateUTC?.date ?? payload.resetDate.flatMap(CopilotUserPayload.day)
        let snapshots = (payload.quotaSnapshots ?? [:]).sorted { order($0.key) < order($1.key) }
        var windows: [UsageWindow] = []
        var facts: [UsageFact] = []
        for (key, snapshot) in snapshots {
            let name = quotaName(key)
            if snapshot.unlimited == true {
                facts.append(.unlimited(name))
                continue
            }
            guard let window = snapshot.window(.monthlyQuota(name), resetsAt: resetsAt) else { continue }
            windows.append(window)
            if key == "premium_interactions", let permitted = snapshot.overagePermitted {
                facts.append(.overage(isPermitted: permitted, count: max(0, snapshot.overageCount ?? 0)))
            }
        }
        let since = periodStart(resetsAt: resetsAt, now: now)
        let breakdown = modelBreakdown(records.filter { $0.date >= since && $0.date <= now }, since: since)
        var gaps: [UsageGap] = []
        if windows.isEmpty && facts.isEmpty { gaps.append(.copilotQuota) }
        if breakdown == nil { gaps.append(.copilotModels) }
        return ProviderUsage(provider: .copilot, plan: payload.plan.map(copilotPlanName), windows: windows, spend: nil, updatedAt: now,
                             facts: facts, breakdown: breakdown, gaps: gaps)
    }

    static func periodStart(resetsAt: Date?, now: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        if let resetsAt, resetsAt > now, let start = calendar.date(byAdding: .month, value: -1, to: resetsAt) { return start }
        return calendar.dateInterval(of: .month, for: now)?.start ?? now
    }

    private static func modelBreakdown(_ records: [CopilotUsageRecord], since: Date) -> UsageBreakdown? {
        let items = Dictionary(grouping: records, by: \.model).map { model, records in
            UsageBreakdownItem(id: model, title: records.max { $0.date < $1.date }?.title ?? model, date: records.map(\.date).max(),
                               tokens: records.reduce(UsageTokens()) { $0 + $1.tokens }, requests: records.count,
                               premiumRequests: records.reduce(0) { $0 + $1.premiumRequests }, cost: nil)
        }
        .sorted { ($0.premiumRequests ?? 0, $0.tokens.total, $1.title) > ($1.premiumRequests ?? 0, $1.tokens.total, $0.title) }
        return items.isEmpty ? nil : UsageBreakdown(kind: .copilotModels(since: since), items: items)
    }

    private static func order(_ key: String) -> Int {
        switch key {
        case "premium_interactions": 0
        case "chat": 1
        case "completions": 2
        default: 3
        }
    }

    private static func quotaName(_ key: String) -> String {
        switch key {
        case "premium_interactions": String(localized: "Premium Requests")
        case "chat": String(localized: "Chat")
        case "completions": String(localized: "Completions")
        default: key.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
    }

    private static func copilotPlanName(_ plan: String) -> String {
        switch plan {
        case "individual": "Pro"
        case "individual_pro": "Pro+"
        default: planName(plan.replacingOccurrences(of: "_", with: " "))
        }
    }
}

private struct CopilotUserPayload: Decodable {
    let plan: String?
    let resetDate: String?
    let resetDateUTC: UsageTimestamp?
    let quotaSnapshots: [String: CopilotQuotaPayload]?
    enum CodingKeys: String, CodingKey {
        case plan = "copilot_plan"
        case resetDate = "quota_reset_date"
        case resetDateUTC = "quota_reset_date_utc"
        case quotaSnapshots = "quota_snapshots"
    }

    static func day(_ value: String) -> Date? {
        try? Date(value, strategy: Date.ISO8601FormatStyle().year().month().day())
    }
}

private struct CopilotQuotaPayload: Decodable {
    let entitlement: Double?
    let remaining: Double?
    let quotaRemaining: Double?
    let percentRemaining: Double?
    let unlimited: Bool?
    let overagePermitted: Bool?
    let overageCount: Double?
    let tokenBasedBilling: Bool?
    enum CodingKeys: String, CodingKey {
        case entitlement, remaining, unlimited
        case quotaRemaining = "quota_remaining"
        case percentRemaining = "percent_remaining"
        case overagePermitted = "overage_permitted"
        case overageCount = "overage_count"
        case tokenBasedBilling = "token_based_billing"
    }

    func window(_ kind: UsageWindowKind, resetsAt: Date?) -> UsageWindow? {
        let left = quotaRemaining ?? remaining
        let limit = entitlement.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        let used = limit.flatMap { limit in left.map { min(limit, max(0, limit - $0)) } }
        guard let percent = percentRemaining.map({ 100 - $0 }) ?? used.flatMap({ used in limit.map { used / $0 * 100 } }),
              percent.isFinite else { return nil }
        let amount = limit.flatMap { limit in used.map { UsageAmount(used: $0, limit: limit, unit: tokenBasedBilling == true ? .credits : .requests) } }
        return UsageWindow(kind: kind, usedPercent: min(100, max(0, percent)), resetsAt: resetsAt, amount: amount)
    }
}

private struct CopilotUsageEvent: Decodable {
    struct Payload: Decodable {
        struct Usage: Decodable {
            let model: String?
            let modelDisplayName: String?
            let cost: Double?
            let inputTokens: Int?
            let outputTokens: Int?
            let cacheReadTokens: Int?
            let cacheWriteTokens: Int?
        }
        let usage: Usage?
    }
    let type: String?
    let timestamp: UsageTimestamp?
    let data: Payload?

    var record: CopilotUsageRecord? {
        guard type == "session.usage_record", let usage = data?.usage, let model = usage.model, let date = timestamp?.date else { return nil }
        let input = max(0, (usage.inputTokens ?? 0) - (usage.cacheReadTokens ?? 0) - (usage.cacheWriteTokens ?? 0))
        let tokens = UsageTokens(input: input, output: usage.outputTokens ?? 0, cacheRead: usage.cacheReadTokens ?? 0, cacheWrite: usage.cacheWriteTokens ?? 0)
        return CopilotUsageRecord(model: model, title: usage.modelDisplayName ?? model, date: date,
                                  premiumRequests: max(0, usage.cost ?? 0), tokens: tokens)
    }
}
