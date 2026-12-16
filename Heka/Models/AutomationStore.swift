import Foundation
import Observation

@MainActor @Observable final class AutomationStore {
    private(set) var automations: [Automation] = []
    var bots: [Bot] = []
    var runs: [UUID: [AutomationRun]] = [:]
    private(set) var persistenceError: String?
    private(set) var loadError: String?
    private(set) var hasUnsavedChanges = false
    private(set) var interruptedAtLaunch: [AutomationRun] = []
    @ObservationIgnored private var revision: UInt64 = 0
    @ObservationIgnored private var persistedRevision: UInt64 = 0
    @ObservationIgnored private var failedRevision: UInt64 = 0
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    private let writer: AutomationWriter
    private(set) var canSave = true
    let fileURL: URL

    init(fileURL: URL = AutomationDisk.fileURL, now: Date = .now) {
        self.fileURL = fileURL
        writer = AutomationWriter(fileURL: fileURL)
        do { adopt(try AutomationDisk.load(from: fileURL), now: now) }
        catch {
            canSave = false
            loadError = String(localized: "Couldn’t read the automations, so none of them runs. The original file was preserved: \(fileURL.path)\n\(error.localizedDescription)")
        }
    }

    var isReadOnly: Bool { !canSave }

    var activeRunCount: Int { runs.values.reduce(0) { $0 + $1.count { $0.outcome == .running && $0.waitingSince == nil } } }

    var runningTerminals: Set<UUID> {
        let announced = Set(automations.map(\.id))
        return Set(runs.flatMap { entry in
            entry.value.filter { $0.outcome == .running && (announced.contains(entry.key) || $0.waitingSince != nil) }.compactMap(\.terminalID)
        })
    }

    var waitingTerminals: Set<UUID> {
        Set(runs.values.joined().filter { $0.outcome == .running && $0.waitingSince != nil }.compactMap(\.terminalID))
    }

    private var file: AutomationFile {
        AutomationFile(automations: automations, bots: bots, runs: (automations.map(\.id) + bots.map(\.id)).flatMap { runs[$0] ?? [] })
    }

    func retryLoading(now: Date = .now) {
        guard isReadOnly else { return }
        do {
            let file = try AutomationDisk.load(from: fileURL)
            canSave = true
            adopt(file, now: now)
            loadError = nil
        } catch {
            loadError = String(localized: "The automations are still unreadable, so none of them runs. The original file is kept: \(fileURL.path)\n\(error.localizedDescription)")
        }
    }

    func automation(_ id: UUID) -> Automation? {
        automations.first { $0.id == id }
    }

    func automation(matching reference: String) -> Automation? {
        if let id = UUID(uuidString: reference) { return automation(id) }
        return automations.first { $0.name.caseInsensitiveCompare(reference) == .orderedSame }
    }

    func history(of id: UUID) -> [AutomationRun] {
        runs[id] ?? []
    }

    func activeRun(of id: UUID) -> AutomationRun? {
        runs[id]?.last { $0.outcome == .running }
    }

    func markWaiting(_ runID: UUID, of automationID: UUID, since date: Date?) {
        guard canSave, var history = runs[automationID], let index = history.firstIndex(where: { $0.id == runID && $0.outcome == .running }),
              history[index].waitingSince != date else { return }
        history[index].waitingSince = date
        runs[automationID] = history
        save()
    }

    @discardableResult func add(_ automation: Automation, projects: [UUID], now: Date = .now) throws -> Automation {
        try requireWritable()
        guard self.automation(automation.id) == nil else { throw WorkspaceError(message: String(localized: "This automation already exists.")) }
        var added = try automation.validated(among: automations, projects: projects)
        added.createdAt = now
        added.activeSince = now
        added.progress = AutomationProgress()
        automations.append(added)
        save()
        return added
    }

    @discardableResult func update(_ automation: Automation, projects: [UUID], now: Date = .now) throws -> Automation {
        try requireWritable()
        guard let index = automations.firstIndex(where: { $0.id == automation.id }) else { throw Self.notFound }
        let current = automations[index]
        var updated = try automation.validated(among: automations, projects: projects)
        updated.createdAt = current.createdAt
        updated.activeSince = current.activeSince
        updated.createdBy = current.createdBy
        updated.progress = current.progress
        if (updated.isEnabled && !current.isEnabled) || updated.trigger != current.trigger || updated.projectID != current.projectID {
            updated.activeSince = now
            updated.progress = AutomationProgress()
        }
        guard updated != current else { return current }
        automations[index] = updated
        save()
        return updated
    }

    func setEnabled(_ id: UUID, _ isEnabled: Bool, now: Date = .now) throws {
        try requireWritable()
        guard let index = automations.firstIndex(where: { $0.id == id }) else { throw Self.notFound }
        guard automations[index].isEnabled != isEnabled else { return }
        automations[index].isEnabled = isEnabled
        if isEnabled {
            automations[index].activeSince = now
            automations[index].progress = AutomationProgress()
        }
        save()
    }

    @discardableResult func remove(_ id: UUID) throws -> Automation {
        try requireWritable()
        guard let index = automations.firstIndex(where: { $0.id == id }) else { throw Self.notFound }
        let removed = automations.remove(at: index)
        runs[id] = nil
        save()
        return removed
    }

    func updateProgress(of id: UUID, _ change: (inout Automation) -> Void) {
        guard canSave, let index = automations.firstIndex(where: { $0.id == id }) else { return }
        var changed = automations[index]
        change(&changed)
        guard changed.progress != automations[index].progress else { return }
        automations[index].progress = changed.progress
        save()
    }

    func record(_ run: AutomationRun) {
        guard canSave, automation(run.automationID) != nil || bot(run.automationID) != nil else { return }
        var history = runs[run.automationID] ?? []
        if let index = history.firstIndex(where: { $0.id == run.id }) {
            history[index] = run
        } else {
            history.append(run)
        }
        runs[run.automationID] = Self.bounded(history)
        save()
    }

    func committing<Result>(_ change: () throws -> Result) async throws -> Result {
        let previous = (automations, runs)
        let hadUnsavedChanges = hasUnsavedChanges
        let result = try change()
        let touchedRuns = Set(runs.keys).union(previous.1.keys).filter { runs[$0] != previous.1[$0] }
        let touchedAutomations = Set((previous.0 + automations).map(\.id)).filter { id in
            previous.0.first { $0.id == id } != automations.first { $0.id == id }
        }
        let produced = (automations, runs)
        do {
            try await flushPersistence()
        } catch {
            for key in touchedRuns where runs[key] == produced.1[key] { runs[key] = previous.1[key] }
            for id in touchedAutomations where automations.first(where: { $0.id == id }) == produced.0.first(where: { $0.id == id }) {
                restore(id, from: previous.0)
            }
            if automations == previous.0 && runs == previous.1 && !hadUnsavedChanges {
                revision += 1
                persistedRevision = revision
                hasUnsavedChanges = false
                persistenceError = nil
            } else {
                save()
            }
            throw WorkspaceError(message: String(localized: "Nothing was changed: Heka couldn’t write the automations file (\(fileURL.path)). \(error.localizedDescription)"))
        }
        return result
    }

    private func restore(_ id: UUID, from previous: [Automation]) {
        let before = previous.firstIndex { $0.id == id }
        let current = automations.firstIndex { $0.id == id }
        switch (before, current) {
        case (let before?, let current?): automations[current] = previous[before]
        case (let before?, nil): automations.insert(previous[before], at: min(before, automations.count))
        case (nil, let current?): automations.remove(at: current)
        case (nil, nil): break
        }
    }

    func flushPersistence() async throws {
        pendingSave?.cancel()
        pendingSave = nil
        try await persistSnapshot()
    }

    private static var notFound: WorkspaceError {
        WorkspaceError(message: String(localized: "Automation not found. It may have been deleted."))
    }

    private static func bounded(_ history: [AutomationRun]) -> [AutomationRun] {
        guard history.count > AutomationRun.historyLimit else { return history }
        var excess = history.count - AutomationRun.historyLimit
        return history.filter { run in
            guard excess > 0, run.outcome != .running else { return true }
            excess -= 1
            return false
        }
    }

    private func adopt(_ file: AutomationFile, now: Date) {
        automations = file.automations
        bots = file.bots
        var interrupted: [AutomationRun] = []
        let owners = Set(file.automations.map(\.id) + file.bots.map(\.id))
        runs = Dictionary(grouping: file.runs.filter { owners.contains($0.automationID) }, by: \.automationID)
            .mapValues { history in
                Self.bounded(history.map { run in
                    guard run.outcome == .running else { return run }
                    var run = run
                    run.outcome = .interrupted
                    run.waitingSince = nil
                    run.endedAt = now
                    run.error = String(localized: "Heka quit before this run ended. Open its terminal to see where the agent stopped. A request received by a bot is not answered again: send it again.")
                    interrupted.append(run)
                    return run
                })
            }
        interruptedAtLaunch = interrupted
        if !interrupted.isEmpty { save() }
    }

    func requireWritable() throws {
        guard canSave else {
            throw WorkspaceError(message: loadError ?? String(localized: "The automations can’t be changed because their file couldn’t be read."))
        }
    }

    func save() {
        guard canSave else { return }
        revision += 1
        hasUnsavedChanges = true
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            try? await self?.persistSnapshot()
        }
    }

    private func persistSnapshot() async throws {
        guard canSave, hasUnsavedChanges else { return }
        let requestedRevision = revision
        let snapshot = file
        do {
            try await writer.write(snapshot, revision: requestedRevision)
            persistedRevision = max(persistedRevision, requestedRevision)
            hasUnsavedChanges = revision > persistedRevision
            if requestedRevision >= failedRevision { persistenceError = nil }
        } catch {
            guard requestedRevision > persistedRevision else { return }
            failedRevision = max(failedRevision, requestedRevision)
            persistenceError = String(localized: "Unsaved automations: \(error.localizedDescription)")
            throw error
        }
    }
}
