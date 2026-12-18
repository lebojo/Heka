import Foundation

enum UsageTests {
    @MainActor static func run() async throws {
        let require = CoreTests.require
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let claudeJSON = """
        {"five_hour":{"utilization":42.4,"resets_at":"2027-01-15T10:00:00.123456+00:00"},
         "seven_day":{"utilization":18,"resets_at":"2027-01-20T08:00:00Z"},
         "seven_day_opus":{"utilization":3,"resets_at":null},
         "seven_day_oauth_apps":null,
         "extra_usage":{"is_enabled":true,"monthly_limit":5000,"used_credits":1240,"utilization":24.8}}
        """
        let claude = try ProviderUsage.claude(from: Data(claudeJSON.utf8), now: now)
        try require(claude.session?.usedPercent == 42.4 && claude.session?.kind == .session(minutes: 300), "Claude five-hour window maps to a session")
        let sessionReset = try Date("2027-01-15T10:00:00Z", strategy: .iso8601)
        try require(abs(claude.session?.resetsAt?.timeIntervalSince(sessionReset) ?? 9) < 1, "Claude reset parses fractional ISO 8601")
        try require(claude.weekly?.usedPercent == 18, "Claude seven-day window maps to weekly")
        try require(claude.windows.contains { $0.kind == .weeklyModel("Opus") && $0.resetsAt == nil }, "Claude model windows keep their name")
        try require(claude.windows.count == 3, "Null Claude windows are skipped")
        try require(claude.spend == UsageSpend(isEnabled: true, spent: 12.4, limit: 50, currency: "USD"), "Claude extra usage converts minor units")

        let scoped = try ProviderUsage.claude(from: Data(#"{"five_hour":{"utilization":120},"limits":[{"kind":"weekly_scoped","percent":7,"resets_at":1800003600,"scope":{"model":{"display_name":"Fable"}}}]}"#.utf8))
        try require(scoped.session?.usedPercent == 100, "Utilization is clamped")
        try require(scoped.windows.contains { $0.kind == .weeklyModel("Fable") && $0.resetsAt == Date(timeIntervalSince1970: 1_800_003_600) }, "Scoped weekly limits are read")

        let enterprise = try ProviderUsage.claude(from: Data(#"{"extra_usage":{"is_enabled":true,"monthly_limit":10000,"used_credits":2500}}"#.utf8))
        try require(enterprise.windows.first?.kind == .monthlySpend && enterprise.windows.first?.usedPercent == 25, "Spend becomes the limit without plan windows")
        print("PASS Claude usage parsing")

        let codexJSON = """
        {"plan_type":"pro","rate_limit":{
          "primary_window":{"used_percent":64,"limit_window_seconds":604800,"reset_at":1800086400},
          "secondary_window":{"used_percent":12,"limit_window_seconds":18000,"reset_at":1800003600}}}
        """
        let codex = try ProviderUsage.codex(from: Data(codexJSON.utf8), now: now)
        try require(codex.plan == "Pro", "Codex plan is capitalized")
        try require(codex.windows.first?.kind == .session(minutes: 300) && codex.session?.usedPercent == 12, "Codex windows are classified by duration, session first")
        try require(codex.weekly?.usedPercent == 64 && codex.weekly?.resetsAt == Date(timeIntervalSince1970: 1_800_086_400), "Codex weekly window keeps its reset")
        try require(codex.mostConstrained?.kind == .weekly, "Most constrained window has the highest usage")
        print("PASS Codex usage parsing")

        try require(ClaudeCredentials.accessToken(in: Data("{\"claudeAiOauth\":{\"accessToken\":\"abc\"}}\n".utf8)) == "abc", "Keychain JSON yields the access token")
        try require(ClaudeCredentials.accessToken(in: Data("{}".utf8)) == nil, "Missing OAuth credentials mean signed out")
        try require(ClaudeCredentials.keychainService(environment: [:]) == "Claude Code-credentials"
                        && ClaudeCredentials.keychainService(environment: ["CLAUDE_CONFIG_DIR": ""]) == "Claude Code-credentials",
                    "The default Claude configuration uses the plain keychain item")
        try require(ClaudeCredentials.keychainService(environment: ["CLAUDE_CONFIG_DIR": "/Users/test/.claude-work"]) == "Claude Code-credentials-03abf0ee"
                        && ClaudeCredentials.keychainService(environment: ["CLAUDE_CONFIG_DIR": "/tmp/cafe\u{301}"]) == "Claude Code-credentials-0873cca0",
                    "A custom Claude configuration folder reads its own keychain item, named from the NFC folder path")
        try require(ClaudeCredentials.keychainService(environment: ["CLAUDE_CONFIG_DIR": "/elsewhere", "CLAUDE_SECURESTORAGE_CONFIG_DIR": ""]) == "Claude Code-credentials"
                        && ClaudeCredentials.keychainService(environment: ["CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/test/.claude-work"]) == "Claude Code-credentials-03abf0ee",
                    "The secure storage folder overrides the configuration folder for the keychain item")

        let extreme = try ProviderUsage.codex(from: Data(#"{"rate_limit":{"primary_window":{"used_percent":5,"limit_window_seconds":1e21,"reset_at":"inf"},"secondary_window":{"used_percent":5,"reset_at":1e25}}}"#.utf8))
        try require(extreme.windows.allSatisfy { $0.resetsAt == nil } && extreme.weekly != nil, "Absurd reset dates and window lengths are ignored instead of trapping")
        let extremeClaude = try ProviderUsage.claude(from: Data(#"{"five_hour":{"utilization":5,"resets_at":"nan"},"limits":[{"kind":"weekly_scoped","percent":1e300,"scope":{"model":{"display_name":"Fable"}}}],"extra_usage":{"monthly_limit":1,"used_credits":1e300,"decimal_places":-400}}"#.utf8))
        try require(extremeClaude.session?.resetsAt == nil && extremeClaude.windows.allSatisfy { $0.usedPercent <= 100 }
                        && extremeClaude.spend?.limit == 1, "Absurd percentages and decimal places are clamped")
        let spendOnly = try ProviderUsage.claude(from: Data(#"{"extra_usage":{"monthly_limit":1e-300,"used_credits":1e300}}"#.utf8))
        try require(spendOnly.windows.first?.usedPercent == 999, "An absurd spend percentage is capped")

        try require(UsageCountdown.text(until: now.addingTimeInterval(2 * 3600 + 13 * 60), from: now) == "2h 13", "Hours and minutes countdown")
        try require(UsageCountdown.text(until: now.addingTimeInterval(3 * 3600), from: now) == "3h", "Whole hours countdown")
        try require(UsageCountdown.text(until: now.addingTimeInterval(3 * 86_400 + 4 * 3600 + 20), from: now) == "3d 4h", "Days countdown drops minutes")
        try require(UsageCountdown.text(until: now.addingTimeInterval(30), from: now) == "1 min", "Under a minute shows one minute")
        try require(UsageCountdown.text(until: now.addingTimeInterval(-5), from: now) == "now", "Past reset")
        try require(UsageLevel(usedPercent: 69) == .comfortable && UsageLevel(usedPercent: 70) == .warning && UsageLevel(usedPercent: 95) == .critical, "Usage levels")
        print("PASS usage countdown and levels")

        let failing = Flag()
        let store = UsageStore { provider in
            switch provider {
            case .claude:
                if failing.value { throw UsageError(message: "Trop de requêtes.") }
                return claude
            case .codex, .copilot, .openCode: return nil
            }
        }
        await store.refresh()
        try require(store.state(for: .claude) == .loaded(claude) && store.state(for: .codex) == .signedOut, "Store loads each provider")
        try require(store.connectedProviders == [.claude], "Signed-out providers are hidden from the bar")
        failing.value = true
        await store.refresh(minimumAge: 3600)
        try require(store.state(for: .claude) == .loaded(claude), "Recent data is not refetched")
        await store.refresh()
        try require(store.state(for: .claude) == .failed("Trop de requêtes.", last: claude), "A failure keeps the last usage")
        try require(store.connectedProviders == [.claude], "A failing provider stays visible")
        let cancelledStore = UsageStore { _ in
            try? await Task.sleep(for: .seconds(5))
            return nil
        }
        let cancelledRefresh = Task { await cancelledStore.refresh() }
        try await Task.sleep(for: .milliseconds(50))
        cancelledRefresh.cancel()
        await cancelledRefresh.value
        try require(cancelledStore.state(for: .claude) == .loading && cancelledStore.state(for: .codex) == .loading && cancelledStore.lastRefresh == nil,
                    "A cancelled refresh leaves the usage untouched and is retried")
        print("PASS usage store")

        let signedIn = Flag()
        let signIn = UsageStore { provider in
            guard provider == .codex, signedIn.value else { return nil }
            return codex
        }
        await signIn.refresh()
        try require(signIn.isSignedOutEverywhere && signIn.connectedProviders.isEmpty, "Signed-out everywhere is detected")
        let waiting = Task { await signIn.waitForSignIn(.codex, interval: .milliseconds(10), timeout: .seconds(5)) }
        try await Task.sleep(for: .milliseconds(50))
        try require(signIn.pendingSignIns == [.codex] && signIn.state(for: .codex) == .signedOut, "Sign-in waits while credentials are missing")
        signedIn.value = true
        await waiting.value
        try require(signIn.pendingSignIns.isEmpty && signIn.state(for: .codex) == .loaded(codex), "Usage appears once signed in")
        await signIn.waitForSignIn(.claude, interval: .milliseconds(5), timeout: .milliseconds(30))
        try require(signIn.pendingSignIns.isEmpty && signIn.state(for: .claude) == .signedOut, "Sign-in wait gives up after its timeout")
        print("PASS usage sign-in wait")

        let queried = Recorder()
        let installed = UsageStore(providers: []) { provider in
            await queried.append(provider)
            return provider == .claude ? claude : codex
        }
        await installed.refresh()
        let queriedBeforeInstall = await queried.values
        try require(installed.connectedProviders.isEmpty && !installed.isSignedOutEverywhere && queriedBeforeInstall.isEmpty,
                    "Without any installed agent, no usage is fetched or shown")
        await installed.setInstalled([.codex, .openCode])
        let queriedAfterInstall = await queried.values
        try require(installed.providers == [.codex, .openCode] && installed.connectedProviders == [.codex, .openCode]
                        && Set(queriedAfterInstall) == [.codex, .openCode] && queriedAfterInstall.count == 2,
                    "Only installed agents get a usage row, fetched as soon as they are detected")
        await installed.refresh()
        let queriedAfterRefresh = await queried.values
        try require(queriedAfterRefresh.count == 4 && !queriedAfterRefresh.contains(.claude) && !queriedAfterRefresh.contains(.copilot),
                    "Refreshing skips agents that aren’t installed")
        await installed.setInstalled([])
        try require(installed.connectedProviders.isEmpty, "An uninstalled agent leaves the usage bar")
        print("PASS usage follows installed agents")

        let started = Recorder(), skipped = Recorder()
        let quiet = UsageStore(providers: []) { provider in
            guard UsageService.startsServers else {
                await skipped.append(provider)
                throw UsageNotRefreshed()
            }
            await started.append(provider)
            return codex
        }
        await quiet.setInstalled([.openCode])
        let watching = Task { await quiet.monitor(interval: .seconds(60)) }
        try await Task.sleep(for: .milliseconds(50))
        watching.cancel()
        await watching.value
        let startedValues = await started.values, skippedValues = await skipped.values
        try require(startedValues == [.openCode] && skippedValues == [.openCode] && quiet.state(for: .openCode) == .loaded(codex),
                    "The periodic refresh starts no server and keeps the last usage when none runs")
        print("PASS usage periodic refresh stays quiet")

        try copilot(now: now)
        try openCode(now: now)
    }

    private static func copilot(now: Date) throws {
        let require = CoreTests.require
        let copilotJSON = """
        {"copilot_plan":"business","quota_reset_date":"2027-02-01","quota_reset_date_utc":"2027-02-01T00:00:00.000Z",
         "quota_snapshots":{
          "chat":{"unlimited":true,"percent_remaining":100,"entitlement":0,"remaining":0},
          "completions":{"unlimited":true,"percent_remaining":100},
          "premium_interactions":{"unlimited":false,"entitlement":30000,"remaining":28572,"quota_remaining":28572.9,"percent_remaining":95.2,
                                  "overage_permitted":true,"overage_count":0,"token_based_billing":true}}}
        """
        let log = """
        {"type":"session.start","data":{},"timestamp":"2027-01-10T09:00:00.000Z"}
        {"type":"session.usage_record","timestamp":"2027-01-10T09:00:05.000Z","data":{"usage":{"model":"claude-sonnet-5.5","modelDisplayName":"Claude Sonnet 5.5","cost":1.0,"inputTokens":24529,"outputTokens":313,"cacheReadTokens":0,"cacheWriteTokens":24525,"reasoningTokens":122}}}
        not json "session.usage_record"
        {"type":"session.usage_record","timestamp":"2027-01-11T09:00:05.000Z","data":{"usage":{"model":"claude-sonnet-5.5","modelDisplayName":"Claude Sonnet 5.5","cost":1.0,"inputTokens":100,"outputTokens":10,"cacheReadTokens":50}}}
        {"type":"session.usage_record","timestamp":"2027-01-11T10:00:05.000Z","data":{"usage":{"model":"gpt-6-mini","cost":0,"inputTokens":40,"outputTokens":4}}}
        {"type":"session.usage_record","timestamp":"2026-12-20T10:00:05.000Z","data":{"usage":{"model":"gpt-6-mini","cost":0,"inputTokens":999,"outputTokens":999}}}
        """
        let records = CopilotUsageRecord.records(inLog: Data(log.utf8))
        try require(records.count == 4 && records[0].tokens == UsageTokens(input: 4, output: 313, cacheWrite: 24525),
                    "Copilot usage records are read from the session log, cache tokens apart from the input")
        let midJanuary = try Date("2027-01-15T00:00:00Z", strategy: .iso8601)
        let january = try Date("2027-01-01T00:00:00Z", strategy: .iso8601)
        let february = try Date("2027-02-01T00:00:00Z", strategy: .iso8601)
        let usage = try ProviderUsage.copilot(from: Data(copilotJSON.utf8), records: records, now: midJanuary)
        let premium = usage.windows.first
        try require(usage.plan == "Business" && usage.windows.count == 1 && premium?.kind == .monthlyQuota("Premium Requests"),
                    "Only the limited Copilot quota becomes a window")
        try require(abs((premium?.usedPercent ?? 0) - 4.8) < 0.001 && premium?.resetsAt == february,
                    "Copilot premium usage and reset come from the quota snapshot")
        try require(premium?.amount?.unit == .credits && premium?.amount?.limit == 30000 && abs((premium?.amount?.used ?? 0) - 1427.1) < 0.001,
                    "Token-based Copilot billing is counted in credits")
        try require(usage.facts == [.overage(isPermitted: true, count: 0), .unlimited("Chat"), .unlimited("Completions")],
                    "Unlimited quotas and the overage policy are reported as facts")
        let models = usage.breakdown?.items ?? []
        try require(usage.breakdown?.kind == .copilotModels(since: january),
                    "The model breakdown starts with the current quota period")
        try require(models.map(\.id) == ["claude-sonnet-5.5", "gpt-6-mini"] && models.first?.requests == 2 && models.first?.premiumRequests == 2
                        && models.first?.title == "Claude Sonnet 5.5" && models.last?.tokens.total == 44,
                    "Copilot records are grouped per model, without the previous period")
        try require(usage.gaps.isEmpty, "Nothing is missing when GitHub and the logs report usage")

        let empty = try ProviderUsage.copilot(from: Data(#"{"copilot_plan":"individual_pro","quota_snapshots":{}}"#.utf8), records: [], now: midJanuary)
        try require(empty.plan == "Pro+" && empty.windows.isEmpty && empty.gaps == [.copilotQuota, .copilotModels],
                    "Missing Copilot quota and model usage are stated, not shown as zero")
        let classic = try ProviderUsage.copilot(from: Data(#"{"quota_snapshots":{"premium_interactions":{"entitlement":300,"remaining":-20,"percent_remaining":0,"overage_permitted":false,"overage_count":20}}}"#.utf8),
                                                records: [], now: midJanuary)
        try require(classic.windows.first?.usedPercent == 100 && classic.windows.first?.amount == UsageAmount(used: 300, limit: 300, unit: .requests)
                        && classic.facts == [.overage(isPermitted: false, count: 20)],
                    "Request-based Copilot billing counts requests and caps the usage at the allowance")
        try require(ProviderUsage.periodStart(resetsAt: nil, now: midJanuary) == january,
                    "Without a reset date, the period starts with the calendar month")
        let periodStart = inTimeZone("America/Los_Angeles") { UsageBreakdown.periodStartText(january, locale: Locale(identifier: "en_US")) }
        try require(periodStart == "Jan 1, 2027", "The Copilot period start is shown as its UTC day, west of UTC too")
        try require(UsageBreakdown(kind: .copilotModels(since: january), items: []).collapsedLimit == 3
                        && UsageBreakdown(kind: .openCodeSessions, items: []).collapsedLimit == nil,
                    "Only the Copilot models breakdown collapses to its 3 most-used models")
        print("PASS Copilot usage parsing")

        let limited = try ProviderUsage.copilot(from: Data(#"{"quota_snapshots":{"chat":{"entitlement":50,"remaining":10},"completions":{"entitlement":2000,"remaining":1800}}}"#.utf8),
                                                records: [], now: midJanuary)
        try require(limited.compactWindows.map(\.title) == ["Chat", "Completions"]
                        && limited.compactWindows.map(\.window.usedPercent) == [80, 10],
                    "Monthly quotas shown side by side are told apart by name")
        try require(classic.compactWindows.map(\.title) == ["Month"], "A single monthly quota keeps its short title")
        let budgets = ProviderUsage(provider: .openCode, plan: nil, windows: [
            UsageWindow(kind: .budget("All models", id: "b1"), usedPercent: 10, resetsAt: nil),
            UsageWindow(kind: .budget("Claude", id: "b2"), usedPercent: 20, resetsAt: nil),
        ], spend: nil, updatedAt: now)
        try require(budgets.compactWindows.map(\.title) == ["All models", "Claude"], "Budgets shown side by side are told apart by scope")
        let claude = try ProviderUsage.claude(from: Data(#"{"five_hour":{"utilization":10},"seven_day":{"utilization":20}}"#.utf8))
        try require(claude.compactWindows.map(\.title) == ["5h", "7d"], "Distinct windows keep their short titles")
        print("PASS compact usage labels")
    }

    private static func openCode(now: Date) throws {
        let require = CoreTests.require
        let sessions = """
        {"data":[
          {"id":"ses_empty","cost":0,"tokens":{"input":0,"output":0,"reasoning":0,"cache":{"read":0,"write":0}},"time":{"created":1795970423881,"updated":1795970423881}},
          {"id":"ses_old","title":"Old","cost":0,"tokens":{"input":10,"output":5,"reasoning":0,"cache":{"read":0,"write":0}},"time":{"created":1795000000000,"updated":1795000000000}},
          {"id":"ses_new","title":"  ","cost":0.42,"tokens":{"input":12296,"output":170,"reasoning":744,"cache":{"read":281088,"write":0}},"time":{"created":1795900970473,"updated":1795901300665}}
        ],"cursor":{}}
        """
        let signedOut = try ProviderUsage.openCode(sessions: Data(sessions.utf8), limits: Data(#"{"location":{"directory":"/"},"data":null}"#.utf8), now: now)
        try require(signedOut.windows.isEmpty && signedOut.gaps == [.openCodeLimits] && signedOut.plan == nil,
                    "Without OpenCode Console, the missing limits are stated")
        let items = signedOut.breakdown?.items ?? []
        try require(items.map(\.id) == ["ses_new", "ses_old"], "OpenCode sessions without tokens are skipped, newest first")
        try require(items.first?.title == "Untitled session" && items.first?.cost == 0.42 && items.first?.tokens.total == 294_298
                        && items.last?.cost == nil && items.first?.date == Date(timeIntervalSince1970: 1_795_901_300.665),
                    "OpenCode session tokens, cost and update time are kept; a zero cost is not shown")
        try require(signedOut.tokenTotal == 294_313,
                    "Without plan limits, OpenCode shows the token total of its sessions")
        let many = (0..<7).map { #"{"id":"ses_\#($0)","tokens":{"input":100},"time":{"updated":\#(1795000000000 + $0)}}"# }
        let total = try ProviderUsage.openCode(sessions: Data(#"{"data":[\#(many.joined(separator: ","))]}"#.utf8), limits: nil, now: now)
        try require(total.breakdown?.items.count == ProviderUsage.openCodeSessionLimit && total.tokenTotal == 700 && total.tokenTotalSessions == 7,
                    "The OpenCode token total covers every fetched session, not only the listed ones")

        let limits = """
        {"data":{"go":{"rolling":{"percent":12.5,"resetsAt":1800003600000,"limited":false},"weekly":{"percent":40},"monthly":{"percent":101}},
                 "budgets":[{"id":"b1","limit":20,"spent":5,"coverage":"all","models":[]},{"id":"b2","limit":0,"spent":1}]}}
        """
        let console = try ProviderUsage.openCode(sessions: Data(#"{"data":[]}"#.utf8), limits: Data(limits.utf8), now: now)
        try require(console.plan == "Go" && console.windows.map(\.kind) == [.rolling, .weekly, .monthly, .budget("All models", id: "b1")],
                    "OpenCode Go windows and budgets become usage windows")
        try require(console.session?.usedPercent == 12.5 && console.session?.resetsAt == Date(timeIntervalSince1970: 1_800_003_600)
                        && console.windows[2].usedPercent == 100,
                    "OpenCode Go percentages are clamped and resets read in milliseconds")
        try require(console.windows.last?.amount == UsageAmount(used: 5, limit: 20, unit: .currency("USD")) && console.windows.last?.usedPercent == 25,
                    "OpenCode budgets show their spend")
        try require(console.gaps == [.openCodeSessions] && console.breakdown == nil, "No OpenCode token usage is stated, not shown as zero")
        try require(console.tokenTotal == nil, "OpenCode without token usage has no total")
        let unreachable = try ProviderUsage.openCode(sessions: Data(#"{"data":[]}"#.utf8), limits: nil, now: now)
        try require(unreachable.gaps == [.openCodeLimits, .openCodeSessions], "Unavailable OpenCode limits are stated")
        print("PASS OpenCode usage parsing")
    }

    private static func inTimeZone<Value>(_ identifier: String, _ body: () -> Value) -> Value {
        let previous = getenv("TZ").map { String(cString: $0) }
        setenv("TZ", identifier, 1)
        tzset()
        NSTimeZone.resetSystemTimeZone()
        defer {
            if let previous { setenv("TZ", previous, 1) } else { unsetenv("TZ") }
            tzset()
            NSTimeZone.resetSystemTimeZone()
        }
        return body()
    }

    private actor Recorder {
        private(set) var values: [UsageProvider] = []
        func append(_ value: UsageProvider) { values.append(value) }
    }

    private final class Flag: @unchecked Sendable {
        var value = false
    }
}
