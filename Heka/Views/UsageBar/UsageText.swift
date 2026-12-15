import SwiftUI

extension UsageAmount {
    var text: String {
        switch unit {
        case .requests: String(localized: "\(UsageAmount.number(used)) of \(UsageAmount.number(limit)) requests")
        case .credits: String(localized: "\(UsageAmount.number(used)) of \(UsageAmount.number(limit)) credits")
        case .currency(let code):
            String(localized: "\(used.formatted(.currency(code: code))) of \(limit.formatted(.currency(code: code)))")
        }
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }
}

extension UsageFact {
    var title: String {
        switch self {
        case .unlimited(let name): name
        case .overage: String(localized: "Additional Premium Requests")
        }
    }
    var value: String {
        switch self {
        case .unlimited: String(localized: "Unlimited")
        case .overage(let isPermitted, _): isPermitted ? String(localized: "Allowed") : String(localized: "Not allowed")
        }
    }
    var detail: String? {
        switch self {
        case .unlimited: nil
        case .overage(false, _): String(localized: "Premium requests stop once the allowance is used up.")
        case .overage(true, let count) where count > 0: String(localized: "\(UsageAmount.number(count)) billed beyond the allowance this period.")
        case .overage(true, _): String(localized: "Billed once the allowance is used up.")
        }
    }
    var isUnlimited: Bool {
        if case .unlimited = self { return true }
        return false
    }
}

extension UsageBreakdown {
    var title: String {
        switch kind {
        case .copilotModels: String(localized: "Models")
        case .openCodeSessions: String(localized: "Recent Sessions")
        }
    }
    var detail: String {
        switch kind {
        case .copilotModels(let since): String(localized: "Copilot CLI on this Mac since \(UsageBreakdown.periodStartText(since))")
        case .openCodeSessions: String(localized: "Tokens used by each OpenCode session")
        }
    }
}

extension UsageTokens {
    static func compact(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }
}

extension UsageBreakdownItem {
    var totalText: String { String(localized: "\(UsageTokens.compact(tokens.total)) tokens") }

    var detailText: String {
        var parts = [String(localized: "In \(UsageTokens.compact(tokens.input))"), String(localized: "Out \(UsageTokens.compact(tokens.output))")]
        if tokens.reasoning > 0 { parts.append(String(localized: "Reasoning \(UsageTokens.compact(tokens.reasoning))")) }
        if tokens.cacheRead + tokens.cacheWrite > 0 { parts.append(String(localized: "Cache \(UsageTokens.compact(tokens.cacheRead + tokens.cacheWrite))")) }
        if let requests { parts.append(String(localized: "\(requests) requests")) }
        if let premiumRequests, premiumRequests > 0 { parts.append(String(localized: "\(UsageAmount.number(premiumRequests)) premium")) }
        if let cost { parts.append(cost.formatted(.currency(code: "USD"))) }
        return parts.joined(separator: " · ")
    }
}

extension ProviderUsage {
    var tokenTotalText: String? {
        tokenTotal.map { String(localized: "\(UsageTokens.compact($0)) tokens") }
    }

    var compactSummary: String {
        if let tokenTotal { return String(localized: "\(UsageTokens.compact(tokenTotal)) tokens over the last \(tokenTotalSessions) sessions") }
        if facts.contains(where: \.isUnlimited) { return String(localized: "Unlimited") }
        return String(localized: "No limits reported")
    }
}
