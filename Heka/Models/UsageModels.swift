import Foundation

enum UsageProvider: String, CaseIterable, Identifiable, Sendable {
    case claude, codex, copilot
    case openCode = "opencode"
    var id: String { rawValue }
    init(_ agent: ConversationAgent) {
        switch agent {
        case .claude: self = .claude
        case .codex: self = .codex
        case .copilot: self = .copilot
        case .openCode: self = .openCode
        }
    }
    var title: String { agent.title }
    var agent: ConversationAgent {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .copilot: .copilot
        case .openCode: .openCode
        }
    }
    var signInHint: String {
        switch self {
        case .claude: String(localized: "Open Claude Code in a terminal to sign in with your Claude subscription.")
        case .codex: String(localized: "Run “codex login” in a terminal to sign in with your ChatGPT account.")
        case .copilot: String(localized: "Run “gh auth login” in a terminal: Heka reads Copilot usage with your GitHub CLI account.")
        case .openCode: String(localized: "Open OpenCode in a terminal to set it up.")
        }
    }
    var signInCommand: [String] {
        switch self {
        case .claude: ["claude"]
        case .codex: ["codex", "login"]
        case .copilot: ["gh", "auth", "login"]
        case .openCode: ["opencode"]
        }
    }
}

enum UsageWindowKind: Hashable, Sendable {
    case session(minutes: Int)
    case weekly
    case weeklyModel(String)
    case monthlySpend
    case monthlyQuota(String)
    case rolling
    case monthly
    case budget(String, id: String)

    var title: String {
        switch self {
        case .session(let minutes): minutes % 60 == 0 ? String(localized: "\(minutes / 60)h") : String(localized: "\(minutes) min")
        case .weekly: String(localized: "Week")
        case .weeklyModel(let model): String(localized: "Week · \(model)")
        case .monthlySpend: String(localized: "Monthly Credits")
        case .monthlyQuota(let name): name
        case .rolling: String(localized: "Rolling")
        case .monthly: String(localized: "Month")
        case .budget(let scope, _): String(localized: "Budget · \(scope)")
        }
    }
    var shortTitle: String {
        switch self {
        case .session: title
        case .weekly: String(localized: "7d")
        case .weeklyModel(let model): String(localized: "7d · \(model)")
        case .monthlySpend, .monthlyQuota, .monthly: String(localized: "Month")
        case .rolling: String(localized: "Rolling")
        case .budget: String(localized: "Budget")
        }
    }
    var distinctShortTitle: String {
        switch self {
        case .monthlyQuota(let name): name
        case .budget(let scope, _): scope
        default: title
        }
    }
    var detail: String {
        switch self {
        case .session(let minutes): minutes % 60 == 0 ? String(localized: "Rolling \(minutes / 60)-hour window") : String(localized: "Rolling \(minutes)-minute window")
        case .weekly: String(localized: "All models combined, over 7 days")
        case .weeklyModel(let model): String(localized: "\(model)-specific limit, over 7 days")
        case .monthlySpend: String(localized: "Extra usage billed beyond your plan")
        case .monthlyQuota: String(localized: "Monthly allowance of your plan")
        case .rolling: String(localized: "Rolling window of your plan")
        case .monthly: String(localized: "Over the current month")
        case .budget: String(localized: "Spending budget set in OpenCode Console")
        }
    }
    var isSession: Bool {
        switch self {
        case .session, .rolling: true
        default: false
        }
    }
}

struct UsageWindow: Identifiable, Equatable, Sendable {
    let kind: UsageWindowKind
    let usedPercent: Double
    let resetsAt: Date?
    var amount: UsageAmount? = nil
    var id: UsageWindowKind { kind }
    var fraction: Double { min(1, max(0, usedPercent / 100)) }
    var remainingPercent: Double { max(0, 100 - usedPercent) }
    var level: UsageLevel { UsageLevel(usedPercent: usedPercent) }
}

struct UsageCompactWindow: Identifiable, Equatable, Sendable {
    let window: UsageWindow
    let title: String
    var id: UsageWindowKind { window.kind }
}

enum UsageLevel: Sendable {
    case comfortable, warning, critical
    init(usedPercent: Double) {
        self = usedPercent >= 90 ? .critical : (usedPercent >= 70 ? .warning : .comfortable)
    }
}

struct UsageAmount: Equatable, Sendable {
    enum Unit: Equatable, Sendable {
        case requests, credits
        case currency(String)
    }
    let used: Double
    let limit: Double
    let unit: Unit
}

enum UsageFact: Identifiable, Equatable, Sendable {
    case unlimited(String)
    case overage(isPermitted: Bool, count: Double)

    var id: String {
        switch self {
        case .unlimited(let name): "unlimited-" + name
        case .overage: "overage"
        }
    }
}

struct UsageTokens: Equatable, Sendable {
    var input = 0
    var output = 0
    var reasoning = 0
    var cacheRead = 0
    var cacheWrite = 0

    var total: Int { input + output + reasoning + cacheRead + cacheWrite }

    static func + (lhs: UsageTokens, rhs: UsageTokens) -> UsageTokens {
        UsageTokens(input: lhs.input + rhs.input, output: lhs.output + rhs.output, reasoning: lhs.reasoning + rhs.reasoning,
                    cacheRead: lhs.cacheRead + rhs.cacheRead, cacheWrite: lhs.cacheWrite + rhs.cacheWrite)
    }
}

struct UsageBreakdownItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let date: Date?
    let tokens: UsageTokens
    let requests: Int?
    let premiumRequests: Double?
    let cost: Double?
}

struct UsageBreakdown: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case copilotModels(since: Date)
        case openCodeSessions
    }
    let kind: Kind
    let items: [UsageBreakdownItem]

    var collapsedLimit: Int? {
        switch kind {
        case .copilotModels: 3
        case .openCodeSessions: nil
        }
    }

    static func periodStartText(_ date: Date, locale: Locale = .autoupdatingCurrent) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: .gmt))
    }
}

enum UsageGap: Hashable, Sendable {
    case copilotQuota
    case copilotModels
    case openCodeLimits
    case openCodeSessions

    var message: String {
        switch self {
        case .copilotQuota: String(localized: "GitHub reports no Copilot quota for this account.")
        case .copilotModels: String(localized: "No Copilot CLI usage recorded on this Mac since the last reset. GitHub does not report usage per model.")
        case .openCodeLimits: String(localized: "OpenCode reports no plan limits. Sign in to OpenCode Console in OpenCode’s terminal to see them.")
        case .openCodeSessions: String(localized: "OpenCode has not recorded any token usage yet.")
        }
    }
}

struct UsageSpend: Equatable, Sendable {
    let isEnabled: Bool
    let spent: Double
    let limit: Double
    let currency: String
}

struct ProviderUsage: Equatable, Sendable {
    let provider: UsageProvider
    let plan: String?
    let windows: [UsageWindow]
    let spend: UsageSpend?
    let updatedAt: Date
    var facts: [UsageFact] = []
    var breakdown: UsageBreakdown? = nil
    var gaps: [UsageGap] = []
    var tokenTotal: Int? = nil
    var tokenTotalSessions = 0
    var accountLabel: String? = nil

    var session: UsageWindow? { windows.first { $0.kind.isSession } }
    var weekly: UsageWindow? { windows.first { $0.kind == .weekly } }
    var isLimitReached: Bool { windows.contains { $0.usedPercent >= 100 } }
    var hasRoom: Bool { !windows.isEmpty && !isLimitReached }
    var mostConstrained: UsageWindow? { windows.max { $0.usedPercent < $1.usedPercent } }
    var headline: UsageWindow? { session ?? mostConstrained }

    var compactWindows: [UsageCompactWindow] {
        let preferred = [session, weekly].compactMap { $0 }
        let shown = preferred.isEmpty ? Array(windows.prefix(2)) : preferred
        return shown.map { window in
            let isAmbiguous = shown.contains { $0.kind != window.kind && $0.kind.shortTitle == window.kind.shortTitle }
            return UsageCompactWindow(window: window, title: isAmbiguous ? window.kind.distinctShortTitle : window.kind.shortTitle)
        }
    }
}

struct UsageNotRefreshed: Error {}

enum UsageState: Equatable, Sendable {
    case loading
    case signedOut
    case loaded(ProviderUsage)
    case failed(String, last: ProviderUsage?)

    var usage: ProviderUsage? {
        switch self {
        case .loaded(let usage): usage
        case .failed(_, let last): last
        case .loading, .signedOut: nil
        }
    }
    var error: String? {
        if case .failed(let message, _) = self { return message }
        return nil
    }
}

enum UsageCountdown {
    static func text(until date: Date, from now: Date = .now) -> String {
        let seconds = Int(date.timeIntervalSince(now).rounded(.up))
        guard seconds > 0 else { return String(localized: "now") }
        let minutes = (seconds + 59) / 60
        let days = minutes / 1440, hours = (minutes % 1440) / 60, rest = minutes % 60
        if days > 0 { return hours > 0 ? String(localized: "\(days)d \(hours)h") : String(localized: "\(days)d") }
        if hours > 0 { return rest > 0 ? String(localized: "\(hours)h \(String(format: "%02d", rest))") : String(localized: "\(hours)h") }
        return String(localized: "\(minutes) min")
    }
}

extension ProviderUsage {
    static func claude(from data: Data, now: Date = .now) throws -> ProviderUsage {
        let payload = try JSONDecoder().decode(ClaudeUsagePayload.self, from: data)
        var windows: [UsageWindow] = []
        if let window = payload.windows["five_hour"]?.window(.session(minutes: 300)) { windows.append(window) }
        if let window = payload.windows["seven_day"]?.window(.weekly) { windows.append(window) }
        let models = payload.windows
            .filter { $0.key.hasPrefix("seven_day_") }
            .sorted { $0.key < $1.key }
            .compactMap { key, value in value.window(.weeklyModel(modelName(key.dropFirst("seven_day_".count)))) }
        windows += models
        let scoped = (payload.limits ?? [])
            .filter { $0.kind == "weekly_scoped" }
            .compactMap { limit -> UsageWindow? in
                guard let name = limit.scope?.model?.displayName, let percent = limit.percent,
                      !windows.contains(where: { $0.kind == .weeklyModel(name) }) else { return nil }
                return UsageWindow(kind: .weeklyModel(name), usedPercent: min(100, max(0, percent)), resetsAt: limit.resetsAt?.date)
            }
        windows += scoped
        let spend = payload.extraUsage?.spend
        if windows.isEmpty, let spend, spend.limit > 0 {
            windows.append(UsageWindow(kind: .monthlySpend, usedPercent: min(999, max(0, spend.spent / spend.limit * 100)), resetsAt: nil))
        }
        return ProviderUsage(provider: .claude, plan: nil, windows: windows, spend: spend, updatedAt: now)
    }

    static func codex(from data: Data, now: Date = .now) throws -> ProviderUsage {
        let payload = try JSONDecoder().decode(CodexUsagePayload.self, from: data)
        let windows = [payload.rateLimit?.primaryWindow, payload.rateLimit?.secondaryWindow]
            .compactMap { $0?.window }
            .sorted { $0.kind.isSession && !$1.kind.isSession }
        return ProviderUsage(provider: .codex, plan: payload.planType.map(planName), windows: windows, spend: nil, updatedAt: now)
    }

    private static func modelName(_ key: Substring) -> String {
        key.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    static func planName(_ plan: String) -> String {
        plan.prefix(1).uppercased() + plan.dropFirst()
    }
}

struct UsageTimestamp: Decodable {
    let date: Date?
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Double.self) {
            date = Self.date(fromEpoch: value)
        } else if let value = try? container.decode(String.self) {
            date = (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                ?? Double(value).flatMap(Self.date(fromEpoch:))
        } else {
            date = nil
        }
    }

    private static func date(fromEpoch value: Double) -> Date? {
        let seconds = value > 10_000_000_000 ? value / 1000 : value
        return seconds.isFinite && abs(seconds) < 10_000_000_000 ? Date(timeIntervalSince1970: seconds) : nil
    }
}

private struct UsageKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

private struct ClaudeUsagePayload: Decodable {
    let windows: [String: ClaudeWindowPayload]
    let extraUsage: ClaudeExtraUsagePayload?
    let limits: [ClaudeLimitPayload]?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: UsageKey.self)
        var windows: [String: ClaudeWindowPayload] = [:]
        for key in container.allKeys where key.stringValue.hasPrefix("five_hour") || key.stringValue.hasPrefix("seven_day") {
            if let window = try? container.decode(ClaudeWindowPayload.self, forKey: key) { windows[key.stringValue] = window }
        }
        self.windows = windows
        extraUsage = try? container.decode(ClaudeExtraUsagePayload.self, forKey: UsageKey(stringValue: "extra_usage"))
        limits = try? container.decode([ClaudeLimitPayload].self, forKey: UsageKey(stringValue: "limits"))
    }
}

private struct ClaudeWindowPayload: Decodable {
    let utilization: Double?
    let resetsAt: UsageTimestamp?
    enum CodingKeys: String, CodingKey {
        case utilization
        case resetsAt = "resets_at"
    }
    func window(_ kind: UsageWindowKind) -> UsageWindow? {
        utilization.map { UsageWindow(kind: kind, usedPercent: min(100, max(0, $0)), resetsAt: resetsAt?.date) }
    }
}

private struct ClaudeExtraUsagePayload: Decodable {
    let isEnabled: Bool?
    let monthlyLimit: Double?
    let usedCredits: Double?
    let currency: String?
    let decimalPlaces: Int?
    enum CodingKeys: String, CodingKey {
        case isEnabled = "is_enabled"
        case monthlyLimit = "monthly_limit"
        case usedCredits = "used_credits"
        case currency
        case decimalPlaces = "decimal_places"
    }
    var spend: UsageSpend? {
        guard let monthlyLimit else { return nil }
        let divisor = pow(10, Double(min(6, max(0, decimalPlaces ?? 2))))
        return UsageSpend(isEnabled: isEnabled == true, spent: (usedCredits ?? 0) / divisor, limit: monthlyLimit / divisor,
                          currency: currency ?? "USD")
    }
}

private struct ClaudeLimitPayload: Decodable {
    struct Scope: Decodable {
        struct Model: Decodable {
            let displayName: String?
            enum CodingKeys: String, CodingKey { case displayName = "display_name" }
        }
        let model: Model?
    }
    let kind: String?
    let percent: Double?
    let resetsAt: UsageTimestamp?
    let scope: Scope?
    enum CodingKeys: String, CodingKey {
        case kind, percent, scope
        case resetsAt = "resets_at"
    }
}

private struct CodexUsagePayload: Decodable {
    struct RateLimit: Decodable {
        let primaryWindow: CodexWindowPayload?
        let secondaryWindow: CodexWindowPayload?
        enum CodingKeys: String, CodingKey {
            case primaryWindow = "primary_window"
            case secondaryWindow = "secondary_window"
        }
    }
    let planType: String?
    let rateLimit: RateLimit?
    enum CodingKeys: String, CodingKey {
        case planType = "plan_type"
        case rateLimit = "rate_limit"
    }
}

private struct CodexWindowPayload: Decodable {
    let usedPercent: Double?
    let limitWindowSeconds: Double?
    let resetAt: UsageTimestamp?
    enum CodingKeys: String, CodingKey {
        case usedPercent = "used_percent"
        case limitWindowSeconds = "limit_window_seconds"
        case resetAt = "reset_at"
    }
    var window: UsageWindow? {
        guard let usedPercent else { return nil }
        let minutes = Int((min(limitWindowSeconds ?? 18_000, 31_536_000) / 60).rounded(.up))
        let kind: UsageWindowKind = minutes <= 1440 ? .session(minutes: minutes) : .weekly
        return UsageWindow(kind: kind, usedPercent: min(100, max(0, usedPercent)), resetsAt: resetAt?.date)
    }
}
