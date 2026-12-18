#if os(macOS)
import Darwin
import Foundation
import os

enum LanguageServerRegistry {
    struct Entry: Codable, Equatable, Sendable {
        let pid: Int32
        let started: Int64
        var owner: Int32?
    }

    static let defaultsKey = "languageServerProcesses"

    private static let didReap = OSAllocatedUnfairLock(initialState: false)

    static func register(_ pid: Int32, defaults: UserDefaults = .standard) {
        guard let started = startTime(of: pid) else { return }
        update(defaults) { entries in
            entries.removeAll { startTime(of: $0.pid) != $0.started }
            entries.append(Entry(pid: pid, started: started, owner: getpid()))
        }
    }

    static func unregister(_ pid: Int32, defaults: UserDefaults = .standard) {
        update(defaults) { $0.removeAll { $0.pid == pid } }
    }

    static func killAll(grace: Duration = .milliseconds(500), defaults: UserDefaults = .standard) {
        let alive = entries(defaults).filter { startTime(of: $0.pid) == $0.started && $0.owner == getpid() }
        alive.forEach { kill($0.pid, SIGTERM) }
        wait(until: alive, grace: grace)
        alive.filter { startTime(of: $0.pid) == $0.started }.forEach { kill($0.pid, SIGKILL) }
        update(defaults) { entries in entries.removeAll { $0.owner == getpid() } }
    }

    static func reapOrphansOnce(defaults: UserDefaults = .standard) {
        guard didReap.withLock({ let first = !$0; $0 = true; return first }) else { return }
        reapOrphans(defaults: defaults)
    }

    static func reapOrphans(grace: Duration = .milliseconds(500), defaults: UserDefaults = .standard) {
        let orphans = entries(defaults).filter { entry in
            guard let info = bsdInfo(of: entry.pid) else { return false }
            return Int64(info.pbi_start_tvsec) == entry.started && info.pbi_ppid == 1
        }
        orphans.forEach { kill($0.pid, SIGTERM) }
        wait(until: orphans, grace: grace)
        orphans.filter { startTime(of: $0.pid) == $0.started }.forEach { kill($0.pid, SIGKILL) }
        update(defaults) { entries in entries.removeAll { entry in orphans.contains(entry) || startTime(of: entry.pid) != entry.started } }
    }

    static func entries(_ defaults: UserDefaults = .standard) -> [Entry] {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    static func startTime(of pid: Int32) -> Int64? {
        bsdInfo(of: pid).flatMap { $0.pbi_status == UInt32(SZOMB) ? nil : Int64($0.pbi_start_tvsec) }
    }

    private static func bsdInfo(of pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private static func wait(until entries: [Entry], grace: Duration) {
        let deadline = ContinuousClock.now + grace
        while ContinuousClock.now < deadline, entries.contains(where: { startTime(of: $0.pid) == $0.started }) {
            usleep(20_000)
        }
    }

    private static func update(_ defaults: UserDefaults, _ change: (inout [Entry]) -> Void) {
        var current = entries(defaults)
        change(&current)
        if current.isEmpty { defaults.removeObject(forKey: defaultsKey) } else { defaults.set(try? JSONEncoder().encode(current), forKey: defaultsKey) }
    }
}
#endif
