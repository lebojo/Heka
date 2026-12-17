import Foundation
import AppKit
import Observation

@MainActor @Observable final class AutomationEngine {
    struct Clock {
        var now: @MainActor () -> Date = { .now }
        var calendar: @MainActor () -> Calendar = { .autoupdatingCurrent }
        var sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    }

    typealias EventFetch = @Sendable (_ repository: String, _ trigger: AutomationTrigger) async throws -> [AutomationOccurrence]

    private struct Poll {
        var next: Date
        var failures = 0
        var isRunning = false
    }

    private struct Plan {
        var nextRuns: [UUID: Date] = [:]
        var blockers: [UUID: AutomationBlocker] = [:]
        var repositories: Set<String> = []
    }

    static let pollInterval: TimeInterval = 300
    static let maximumPollInterval: TimeInterval = 3600

    let store: AutomationStore
    private(set) var nextRuns: [UUID: Date] = [:]
    private(set) var blockers: [UUID: AutomationBlocker] = [:]
    var failure: String?
    @ObservationIgnored private(set) var armedUntil: Date?
    @ObservationIgnored var runLimit: @MainActor () -> AutomationRunLimit = { AutomationRunLimit() }
    @ObservationIgnored var notify: @MainActor (_ title: String, _ body: String) -> Void = { _, _ in }
    @ObservationIgnored var announceWaiting: @MainActor (_ title: String, _ body: String, _ terminal: UUID?) -> Void = { _, _, _ in }
    @ObservationIgnored private let launcher: any AutomationLaunching
    @ObservationIgnored private var blocks: [UUID: (since: Date, reason: String)] = [:]
    @ObservationIgnored private var waitWatchers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let fetchEvents: EventFetch
    @ObservationIgnored private let clock: Clock
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var polls: [String: Poll] = [:]
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var isStarted = false

    init(store: AutomationStore, launcher: any AutomationLaunching, fetchEvents: @escaping EventFetch, clock: Clock = Clock()) {
        self.store = store
        self.launcher = launcher
        self.fetchEvents = fetchEvents
        self.clock = clock
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        let changes: [(NotificationCenter, Notification.Name)] = [
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
            (.default, .NSSystemClockDidChange),
            (.default, .NSSystemTimeZoneDidChange),
        ]
        observers = changes.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rearm() }
            })
        }
        reportInterruptedRuns()
        rearm()
    }

    private func reportInterruptedRuns() {
        let runs = store.interruptedAtLaunch
        guard !runs.isEmpty else { return }
        notify(String(localized: "Runs were interrupted when Heka last quit"),
               String(localized: "Interrupted: \(runs.count) automation runs. Their agents are not resumed. Open Window → Automations to see where each stopped."))
    }

    func stop() {
        isStarted = false
        generation &+= 1
        timer?.cancel()
        timer = nil
        armedUntil = nil
        polls = [:]
        waitWatchers.values.forEach { $0.cancel() }
        waitWatchers = [:]
        blocks = [:]
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
    }

    func rearm() {
        guard isStarted else { return }
        generation &+= 1
        let current = generation
        timer?.cancel()
        timer = nil
        fireDueSchedules()
        let plan = withObservationTracking { self.plan() } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.rearm()
            }
        }
        if nextRuns != plan.nextRuns { nextRuns = plan.nextRuns }
        if blockers != plan.blockers { blockers = plan.blockers }
        startDuePolls(in: plan.repositories)
        let wake = (Array(plan.nextRuns.values) + polls.values.filter { !$0.isRunning }.map(\.next)).min()
        armedUntil = wake
        guard let wake else { return }
        let delay = max(wake.timeIntervalSince(clock.now()), 0)
        timer = Task { [weak self, sleep = clock.sleep] in
            do { try await sleep(delay) } catch { return }
            guard let self, self.generation == current else { return }
            self.rearm()
        }
    }

    func setEnabled(_ id: UUID, _ isEnabled: Bool) {
        do { try store.setEnabled(id, isEnabled) } catch { failure = error.localizedDescription }
    }

    func remove(_ id: UUID) {
        do { try store.remove(id) } catch { failure = error.localizedDescription }
    }

    func runNow(_ automation: Automation) {
        Task {
            let run = await self.run(automation)
            if run.outcome == .failed || run.outcome == .skipped, let error = run.error { failure = error }
        }
    }

    @discardableResult func run(_ automation: Automation, context: AutomationRunContext = AutomationRunContext()) async -> AutomationRun {
        var run = AutomationRun(automationID: automation.id, startedAt: clock.now(), cause: context.cause.title)
        if let refusal = refusal(for: automation) {
            run.outcome = .skipped
            run.endedAt = run.startedAt
            run.error = refusal
            store.record(run)
            return run
        }
        if let blocker = launcher.blocker(for: automation) {
            run.outcome = .skipped
            run.endedAt = run.startedAt
            run.error = blocker.reason
            store.record(run)
            return run
        }
        store.record(run)
        do {
            let launch = try await launcher.launch(automation, prompt: context.prompt(for: automation),
                                                   branch: automation.branch(at: run.startedAt, calendar: clock.calendar()))
            run.apply(launch)
            store.record(run)
            watchWaiting(of: run, launch: launch)
            Task { [weak self, launcher] in
                let ending = await launcher.ending(of: launch)
                self?.finish(run, ending: ending)
            }
        } catch {
            run.apply((error as? AutomationLaunchError)?.launch)
            return finish(run, ending: .failed(error.localizedDescription))
        }
        return run
    }

    private func refusal(for automation: Automation, queued: Int = 0) -> String? {
        if store.activeRun(of: automation.id) != nil {
            return String(localized: "Skipped: the previous run of this automation is still going. Wait for it, or close its terminal to end it.")
        }
        let limit = runLimit()
        if limit.isFull(working: store.activeRunCount, waiting: store.waitingRunCount, queued: queued) {
            return limit.countsWaitingRuns
                ? String(localized: "Skipped: \(limit.slots) automations are already running or waiting for your approval, which is the limit. It runs again at its next trigger.")
                : String(localized: "Skipped: \(limit.slots) automations are already running, which is the limit. It runs again at its next trigger.")
        }
        return nil
    }

    @discardableResult private func finish(_ run: AutomationRun, ending: AutomationEnding) -> AutomationRun {
        waitWatchers.removeValue(forKey: run.id)?.cancel()
        var run = run
        run.endedAt = clock.now()
        switch ending {
        case .finished:
            run.outcome = .finished
        case .failed(let message):
            run.outcome = .failed
            run.error = message
            if let automation = store.automation(run.automationID) { report(message, for: automation) }
        }
        store.record(run)
        return run
    }

    private func watchWaiting(of run: AutomationRun, launch: AutomationLaunch) {
        waitWatchers[run.id] = Task { [weak self, launcher] in
            var current: AgentWait?
            while !Task.isCancelled {
                let wait = launcher.wait(of: launch)
                guard let self else { return }
                if wait != current {
                    current = wait
                    self.setWaiting(wait, run: run, launch: launch)
                }
                await launcher.waitChange(of: launch)
            }
        }
    }

    private func setWaiting(_ wait: AgentWait?, run: AutomationRun, launch: AutomationLaunch) {
        let since = wait == nil ? nil : store.history(of: run.automationID).first { $0.id == run.id }?.waitingSince ?? clock.now()
        store.markWaiting(run.id, of: run.automationID, since: since)
        guard let wait, let automation = store.automation(run.automationID) else { return }
        announceWaiting(String(localized: "“\(automation.name)” is waiting for your approval"),
                        AgentNotificationContent.clipped(wait.request) ?? String(localized: "Open its terminal to approve or answer. The run stays paused until you do."),
                        launch.terminalID)
    }

    private func report(_ message: String, for automation: Automation) {
        notify(String(localized: "The automation “\(automation.name)” failed"), message)
    }

    private func fireDueSchedules() {
        let now = clock.now()
        let calendar = clock.calendar()
        blocks = blocks.filter { id, _ in store.automations.contains { $0.id == id && $0.isEnabled } }
        for automation in store.automations where automation.isEnabled {
            let blocker = launcher.blocker(for: automation)
            noteProblem(of: automation, blocker: blocker, now: now)
            if let blocker {
                if blocks[automation.id] == nil { blocks[automation.id] = (now, blocker.reason) }
                continue
            }
            let block = blocks.removeValue(forKey: automation.id)
            guard automation.trigger.isSchedule else { continue }
            let context: AutomationRunContext?
            switch AutomationPlan.schedule(for: automation, now: now, calendar: calendar) {
            case .idle, .wait: continue
            case .skipMissed(let date):
                context = nil
                store.record(AutomationRun(automationID: automation.id, startedAt: now, endedAt: now, outcome: .skipped,
                                           cause: AutomationRunContext.Cause.schedule(date).title,
                                           error: Self.missedMessage(cause: missedCause(of: automation, at: date, block: block))))
            case .run(let date): context = AutomationRunContext(cause: .schedule(date))
            case .catchUp(let date): context = AutomationRunContext(cause: .missedSchedule(date))
            }
            store.updateProgress(of: automation.id) { $0.progress.lastFire = now }
            guard let context, let fired = store.automation(automation.id) else { continue }
            Task { await run(fired, context: context) }
        }
    }

    private enum MissedCause {
        case blocked(String)
        case previousRun
        case unknown
    }

    private func missedCause(of automation: Automation, at date: Date, block: (since: Date, reason: String)?) -> MissedCause {
        if let block, date >= block.since { return .blocked(block.reason) }
        let wasRunning = store.history(of: automation.id).contains { run in
            run.outcome != .skipped && run.startedAt <= date && (run.endedAt ?? .distantFuture) > date
        }
        return wasRunning ? .previousRun : .unknown
    }

    private static func missedMessage(cause: MissedCause) -> String {
        let advice = String(localized: "Turn on catch-up in the automation to run it once after a missed time.")
        switch cause {
        case .blocked(let reason): return String(localized: "Skipped: it couldn’t run at that time. \(reason) \(advice)")
        case .previousRun: return String(localized: "Skipped: the previous run of this automation was still going at that time. \(advice)")
        case .unknown: return String(localized: "Skipped: the Mac was asleep or Heka was closed at that time. \(advice)")
        }
    }

    private func noteProblem(of automation: Automation, blocker: AutomationBlocker?, now: Date) {
        switch blocker {
        case .broken(let reason):
            guard automation.progress.problem != reason else { return }
            store.updateProgress(of: automation.id) { $0.progress.problem = reason }
            store.record(AutomationRun(automationID: automation.id, startedAt: now, endedAt: now, outcome: .failed,
                                       cause: String(localized: "Check before running"), error: reason))
            report(reason, for: automation)
        case .paused:
            break
        case nil:
            guard automation.trigger.isSchedule, automation.progress.problem != nil else { return }
            store.updateProgress(of: automation.id) { $0.progress.problem = nil }
        }
    }

    private func plan() -> Plan {
        var plan = Plan()
        let now = clock.now()
        let calendar = clock.calendar()
        for automation in store.automations where automation.isEnabled {
            if let blocker = launcher.blocker(for: automation) {
                plan.blockers[automation.id] = blocker
            } else if !automation.trigger.isSchedule {
                if let repository = launcher.repository(of: automation) { plan.repositories.insert(repository) }
            } else if case .wait(let date) = AutomationPlan.schedule(for: automation, now: now, calendar: calendar) {
                plan.nextRuns[automation.id] = date
            }
        }
        return plan
    }

    private func startDuePolls(in repositories: Set<String>) {
        let now = clock.now()
        polls = polls.filter { repositories.contains($0.key) || $0.value.isRunning }
        for repository in repositories {
            var poll = polls[repository] ?? Poll(next: now)
            if !poll.isRunning, poll.next <= now {
                poll.isRunning = true
                startPoll(of: repository)
            }
            polls[repository] = poll
        }
    }

    private func watchers(of repository: String) -> [Automation] {
        store.automations.filter { automation in
            automation.isEnabled && !automation.trigger.isSchedule && launcher.blocker(for: automation) == nil
                && launcher.repository(of: automation) == repository
        }
    }

    private func startPoll(of repository: String) {
        var seen = Set<AutomationTrigger>()
        let triggers = watchers(of: repository).map(\.trigger).filter { seen.insert($0).inserted }
        Task { [fetchEvents] in
            var results: [AutomationTrigger: Result<[AutomationOccurrence], Error>] = [:]
            for trigger in triggers {
                do { results[trigger] = .success(try await fetchEvents(repository, trigger)) }
                catch { results[trigger] = .failure(error) }
            }
            finishPoll(of: repository, results: results)
        }
    }

    private func finishPoll(of repository: String, results: [AutomationTrigger: Result<[AutomationOccurrence], Error>]) {
        guard isStarted, var poll = polls[repository] else { return }
        let now = clock.now()
        let failed = results.values.contains { if case .failure = $0 { true } else { false } }
        poll.failures = failed ? poll.failures + 1 : 0
        poll.next = now.addingTimeInterval(min(Self.pollInterval * pow(2, Double(min(poll.failures, 10))), Self.maximumPollInterval))
        poll.isRunning = false
        polls[repository] = poll
        var queued = 0
        for automation in watchers(of: repository) {
            switch results[automation.trigger] {
            case .success(let occurrences):
                let fresh = automation.unseen(occurrences)
                if !fresh.isEmpty, refusal(for: automation, queued: queued) != nil { continue }
                store.updateProgress(of: automation.id) {
                    $0.progress.problem = nil
                    $0.markSeen(fresh)
                }
                guard !fresh.isEmpty, let fired = store.automation(automation.id) else { continue }
                queued += 1
                Task { await run(fired, context: AutomationRunContext(cause: .events(fresh))) }
            case .failure(let error):
                let minutes = Int((poll.next.timeIntervalSince(now) / 60).rounded())
                let message = String(localized: "Couldn’t check the repository for events: \(error.localizedDescription) Heka tries again in \(minutes) minutes.")
                let problem = error.localizedDescription
                guard automation.progress.problem != problem else { continue }
                store.updateProgress(of: automation.id) { $0.progress.problem = problem }
                store.record(AutomationRun(automationID: automation.id, startedAt: now, endedAt: now, outcome: .failed,
                                           cause: String(localized: "Repository check"), error: message))
                report(message, for: automation)
            case nil:
                continue
            }
        }
        rearm()
    }
}
