import Foundation

enum AgentAttentionTests {
    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw WorkspaceError(message: "FAIL: " + message) }
    }

    static func run() throws {
        try transitionTests()
        try coalescingTests()
        try settingsTests()
        try announcedElsewhereTests()
        try contentTests()
        try benchmark()
    }

    private static func announcedElsewhereTests() throws {
        let both = AgentNotificationSettings(needsInput: true, finished: true)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let run = UUID()
        var attention = AgentAttention()
        _ = attention.update(statuses: [run: .working], focused: [], announcedElsewhere: [run], settings: both, now: start)
        try require(attention.update(statuses: [run: .waitingForInput], focused: [], announcedElsewhere: [run], settings: both, now: start + 1).isEmpty,
                    "An automation run waiting for input is announced by the automation, not a second time here")
        _ = attention.update(statuses: [run: .working], focused: [], announcedElsewhere: [run], settings: both, now: start + 2)
        try require(attention.update(statuses: [run: .ready], focused: [], announcedElsewhere: [run], settings: both, now: start + 9) == [.notify(run, .finished)],
                    "The end of an automation turn is still announced here")
    }

    private static func transitionTests() throws {
        let both = AgentNotificationSettings(needsInput: true, finished: true)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let terminal = UUID()
        let other = UUID()

        var launch = AgentAttention()
        try require(launch.update(statuses: [terminal: .waitingForInput, other: .ready], focused: [], settings: both, now: start).isEmpty,
                    "Agents already waiting or ready when tracking starts are not announced")
        try require(launch.update(statuses: [terminal: .waitingForInput, other: .ready], focused: [], settings: both, now: start + 60).isEmpty,
                    "An unchanged state stays silent")

        var attention = AgentAttention()
        _ = attention.update(statuses: [terminal: .working], focused: [], settings: both, now: start)
        try require(attention.update(statuses: [terminal: .waitingForInput], focused: [], settings: both, now: start + 1)
                    == [.notify(terminal, .needsInput)], "Working to waiting announces that the agent needs input, whatever the turn length")
        try require(attention.update(statuses: [terminal: .working], focused: [], settings: both, now: start + 2) == [.clear(terminal)],
                    "The notification is removed when the agent resumes working")
        try require(attention.update(statuses: [terminal: .ready], focused: [], settings: both, now: start + 6) == [.notify(terminal, .finished)],
                    "The turn length counts from before the approval")
        try require(attention.update(statuses: [:], focused: [], settings: both, now: start + 7) == [.clear(terminal)],
                    "Closing the terminal removes its notification")
        try require(attention.isEmpty, "A closed terminal is forgotten")

        var short = AgentAttention()
        _ = short.update(statuses: [terminal: .ready], focused: [], settings: both, now: start)
        _ = short.update(statuses: [terminal: .working], focused: [], settings: both, now: start + 10)
        try require(short.update(statuses: [terminal: .ready], focused: [], settings: both, now: start + 14).isEmpty,
                    "A turn shorter than the minimum is not announced")
        _ = short.update(statuses: [terminal: .working], focused: [], settings: both, now: start + 20)
        try require(short.update(statuses: [terminal: .ready], focused: [], settings: both, now: start + 25) == [.notify(terminal, .finished)],
                    "A turn of the minimum length is announced")

        var focused = AgentAttention()
        _ = focused.update(statuses: [terminal: .working, other: .working], focused: [terminal], settings: both, now: start)
        let events = focused.update(statuses: [terminal: .waitingForInput, other: .waitingForInput], focused: [terminal], settings: both, now: start + 1)
        try require(events == [.notify(other, .needsInput)], "The terminal on screen is not announced, the other one is")
        try require(focused.update(statuses: [terminal: .waitingForInput, other: .waitingForInput], focused: [other], settings: both, now: start + 2)
                    == [.clear(other)], "Selecting the terminal removes its notification")
        try require(focused.update(statuses: [terminal: .waitingForInput, other: .waitingForInput], focused: [other], settings: both, now: start + 3).isEmpty,
                    "A notification is removed once")

        var denied = AgentAttention()
        _ = denied.update(statuses: [terminal: .working], focused: [], settings: both, now: start)
        _ = denied.update(statuses: [terminal: .waitingForInput], focused: [], settings: both, now: start + 1)
        try require(denied.update(statuses: [terminal: .ready], focused: [], settings: both, now: start + 2) == [.clear(terminal)],
                    "A request answered without resuming work removes its notification and announces nothing")
        print("PASS agent attention transitions")
    }

    private static func coalescingTests() throws {
        let both = AgentNotificationSettings(needsInput: true, finished: true)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let terminal = UUID()
        var attention = AgentAttention()
        _ = attention.update(statuses: [terminal: .working], focused: [], settings: both, now: start)
        var notifications = 0
        var posted = false
        for step in 1...40 {
            let status: AgentStatus = step.isMultiple(of: 2) ? .working : .waitingForInput
            for event in attention.update(statuses: [terminal: status], focused: [], settings: both, now: start + Double(step)) {
                switch event {
                case .notify(let id, _):
                    try require(id == terminal && !posted, "A terminal has at most one notification at a time")
                    posted = true
                    notifications += 1
                case .clear:
                    try require(posted, "Only a posted notification is removed")
                    posted = false
                }
            }
            try require(attention.posted == (posted ? [terminal] : []), "The posted notification matches the events")
        }
        try require(notifications == 20, "Each transition is announced once")
        print("PASS agent attention coalescing")
    }

    private static func settingsTests() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let terminal = UUID()
        var off = AgentAttention()
        let disabled = AgentNotificationSettings(badge: true)
        _ = off.update(statuses: [terminal: .working], focused: [], settings: disabled, now: start)
        try require(off.update(statuses: [terminal: .waitingForInput], focused: [], settings: disabled, now: start + 1).isEmpty && off.isEmpty,
                    "Nothing is tracked while both notifications are off")

        var inputOnly = AgentAttention()
        let needsInput = AgentNotificationSettings(needsInput: true)
        _ = inputOnly.update(statuses: [terminal: .working], focused: [], settings: needsInput, now: start)
        try require(inputOnly.update(statuses: [terminal: .ready], focused: [], settings: needsInput, now: start + 30).isEmpty,
                    "A finished turn is silent when only input requests are announced")

        var finishedOnly = AgentAttention()
        let finished = AgentNotificationSettings(finished: true)
        _ = finishedOnly.update(statuses: [terminal: .working], focused: [], settings: finished, now: start)
        try require(finishedOnly.update(statuses: [terminal: .waitingForInput], focused: [], settings: finished, now: start + 30).isEmpty,
                    "An input request is silent when only finished turns are announced")
        try require(finishedOnly.update(statuses: [terminal: .ready], focused: [], settings: finished, now: start + 31).isEmpty,
                    "A turn that ends from a request is not announced as finished")

        var revoked = AgentAttention()
        _ = revoked.update(statuses: [terminal: .working], focused: [], settings: needsInput, now: start)
        _ = revoked.update(statuses: [terminal: .waitingForInput], focused: [], settings: needsInput, now: start + 1)
        try require(revoked.update(statuses: [terminal: .waitingForInput], focused: [], settings: disabled, now: start + 2) == [.clear(terminal)]
                    && revoked.isEmpty, "Turning notifications off removes the posted ones and forgets every terminal")
        try require(revoked.update(statuses: [terminal: .waitingForInput], focused: [], settings: needsInput, now: start + 3).isEmpty,
                    "Turning notifications back on does not announce the current state")

        let data = try JSONEncoder().encode(AgentNotificationSettings(needsInput: true, finished: false, badge: true))
        let decoded = try JSONDecoder().decode(AgentNotificationSettings.self, from: data)
        try require(decoded == AgentNotificationSettings(needsInput: true, badge: true),
                    "Notification settings round-trip")
        try require(!AgentNotificationSettings().isActive, "Everything is off by default")
        print("PASS agent attention settings")
    }

    private static func contentTests() throws {
        let question = AgentNotificationContent(kind: .needsInput, terminal: "Fix login", project: "API", branch: "fix/login",
                                                environment: "Sandbox", request: "  Allow rm -rf build?\n")
        try require(question.title == "Fix login" && question.subtitle == "API · fix/login · Sandbox" && question.body == "Allow rm -rf build?",
                    "The notification names the terminal, its project, branch and environment, and the request")
        let generic = AgentNotificationContent(kind: .needsInput, terminal: "Terminal", project: "API", branch: nil, environment: nil, request: " ")
        try require(generic.subtitle == "API" && !generic.body.isEmpty, "A missing request falls back to a generic sentence")
        let long = AgentNotificationContent(kind: .needsInput, terminal: "T", project: "P", branch: nil, environment: nil,
                                            request: String(repeating: "x", count: 5_000))
        try require(long.body.count == AgentNotificationContent.requestLimit + 1, "A long request is clipped")
        let finished = AgentNotificationContent(kind: .finished, terminal: "T", project: "P", branch: "main", environment: nil, request: "ignored")
        try require(finished.body != "ignored" && !finished.body.isEmpty, "A finished turn has its own sentence")
        print("PASS agent notification content")
    }

    private static func benchmark() throws {
        let both = AgentNotificationSettings(needsInput: true, finished: true)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let terminals = (0..<500).map { _ in UUID() }
        let working = Dictionary(uniqueKeysWithValues: terminals.map { ($0, AgentStatus.working) })
        let waiting = Dictionary(uniqueKeysWithValues: terminals.map { ($0, AgentStatus.waitingForInput) })
        let focused = Set(terminals.prefix(2))
        var attention = AgentAttention()
        _ = attention.update(statuses: working, focused: focused, settings: both, now: start)
        let clock = ContinuousClock()
        let idle = clock.measure {
            for step in 0..<1_000 { _ = attention.update(statuses: working, focused: focused, settings: both, now: start + Double(step)) }
        }
        var events = 0
        let flapping = clock.measure {
            for step in 0..<1_000 {
                events += attention.update(statuses: step.isMultiple(of: 2) ? waiting : working, focused: focused, settings: both,
                                           now: start + Double(step)).count
            }
        }
        var disabled = AgentAttention()
        let off = clock.measure {
            for step in 0..<1_000 { _ = disabled.update(statuses: working, focused: focused, settings: AgentNotificationSettings(), now: start + Double(step)) }
        }
        try require(events == 498 * 1_000, "Every unfocused terminal is announced or cleared at each flap")
        print("BENCH agent attention, 500 agents: unchanged refresh \(idle / 1_000), all agents changing \(flapping / 1_000), notifications off \(off / 1_000)")
        try require(idle < .seconds(1), "An unchanged refresh of 500 agents stays under 1 ms")
        try require(flapping < .seconds(2), "A refresh where 500 agents change stays under 2 ms")
        try require(off < .milliseconds(50), "A refresh with notifications off does no work")
        print("PASS agent attention benchmark")
    }
}
