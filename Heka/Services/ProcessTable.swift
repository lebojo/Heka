import Darwin
import Foundation

struct ProcessCommandLine: Equatable, Sendable {
    var arguments: [String] = []
    var environment: [String] = []

    func value(of key: String) -> String? {
        let prefix = key + "="
        return environment.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }
}

protocol ProcessTable: Sendable {
    var pathMap: EnvironmentPathMap { get }
    func children(of pid: Int32) -> [Int32]
    func name(of pid: Int32) -> String?
    func commandLine(of pid: Int32, includingEnvironment: Bool) -> ProcessCommandLine
    func startDate(of pid: Int32) -> Date?
    func openFiles(of pid: Int32) -> [String]
    func directory(of pid: Int32) -> String?
    func processGroup(of pid: Int32) -> Int32?
    func foregroundGroup(ofTerminalOf pid: Int32) -> Int32?
    func isRunning(_ pid: Int32) -> Bool
    func executablePath(of pid: Int32) -> String?
}

extension ProcessTable {
    func executablePath(of pid: Int32) -> String? { nil }

    func arguments(of pid: Int32) -> [String] {
        commandLine(of: pid, includingEnvironment: false).arguments
    }

    func hostDirectory(of pid: Int32) -> String? {
        directory(of: pid).flatMap(pathMap.hostPath(forContainer:))
    }

    func hostOpenFiles(of pid: Int32) -> [String] {
        let files = openFiles(of: pid)
        return pathMap.isIdentity ? files : files.compactMap(pathMap.hostPath(forContainer:))
    }

    func hostEnvironmentPath(_ key: String, of pid: Int32) -> String? {
        guard let value = commandLine(of: pid, includingEnvironment: true).value(of: key), value.hasPrefix("/") else { return nil }
        return pathMap.hostPath(forContainer: value)
    }
}

struct HostProcessTable: ProcessTable {
    var pathMap: EnvironmentPathMap { .identity }

    func children(of pid: Int32) -> [Int32] {
        var buffer = [Int32](repeating: 0, count: 256)
        let bytes = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), &buffer, Int32(buffer.count * MemoryLayout<Int32>.size))
        guard bytes > 0 else { return [] }
        return buffer.prefix(Int(bytes) / MemoryLayout<Int32>.size).filter { $0 > 0 }
    }

    func executablePath(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    func name(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXCOMLEN) * 2 + 1)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    func commandLine(of pid: Int32, includingEnvironment: Bool) -> ProcessCommandLine {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return ProcessCommandLine() }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return ProcessCommandLine() }
        let count = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var strings: [String] = []
        while index < size, includingEnvironment || strings.count < count {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            guard index > start || strings.count < count else { break }
            strings.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return ProcessCommandLine(arguments: Array(strings.prefix(count)), environment: Array(strings.dropFirst(count)))
    }

    func startDate(of pid: Int32) -> Date? {
        guard let info = bsdInfo(of: pid) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }

    func openFiles(of pid: Int32) -> [String] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard filled > 0 else { return [] }
        return descriptors.prefix(Int(filled) / stride).compactMap { descriptor in
            guard descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
            return withUnsafePointer(to: &info.pvip.vip_path) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
        }
    }

    func directory(of pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafePointer(to: &info.pvi_cdir.vip_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                let path = String(cString: $0)
                return path.isEmpty ? nil : path
            }
        }
    }

    func processGroup(of pid: Int32) -> Int32? {
        let group = getpgid(pid)
        return group > 0 ? group : nil
    }

    func foregroundGroup(ofTerminalOf pid: Int32) -> Int32? {
        guard let info = bsdInfo(of: pid), info.e_tpgid > 0 else { return nil }
        return Int32(bitPattern: info.e_tpgid)
    }

    func isRunning(_ pid: Int32) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }

    private func bsdInfo(of pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }
}

enum TerminalProcessDirectory {
    static func read(pid: Int32) -> String? {
        HostProcessTable().directory(of: pid)
    }
}

struct ProcessSnapshot: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        var pid: Int32
        var parent: Int32
        var group: Int32
        var terminalGroup: Int32
        var startTicks: UInt64
        var terminal: Int64 = 0
        var name: String
        var directory: String? = nil
        var arguments: [String] = []
        var environment: [String: String] = [:]
        var openFiles: [String] = []
    }

    static let freshness: TimeInterval = 5

    let bootTime: TimeInterval
    let clockTicks: Int
    let entries: [Int32: Entry]
    let capturedAt: Date
    private let childrenByParent: [Int32: [Int32]]

    init(bootTime: TimeInterval, clockTicks: Int, entries: [Entry], capturedAt: Date = .now) {
        self.bootTime = bootTime
        self.clockTicks = clockTicks > 0 ? clockTicks : 100
        let byPID = Dictionary(entries.map { ($0.pid, $0) }, uniquingKeysWith: { _, last in last })
        self.entries = byPID
        self.capturedAt = capturedAt
        childrenByParent = Dictionary(grouping: byPID.values.sorted { $0.pid < $1.pid }, by: \.parent).mapValues { $0.map(\.pid) }
    }

    func isFresh(at date: Date = .now) -> Bool {
        date.timeIntervalSince(capturedAt) < Self.freshness
    }

    func children(of pid: Int32) -> [Int32] {
        childrenByParent[pid] ?? []
    }

    func startDate(of pid: Int32) -> Date? {
        guard let entry = entries[pid] else { return nil }
        return Date(timeIntervalSince1970: bootTime + TimeInterval(entry.startTicks) / TimeInterval(clockTicks))
    }

    func root(marked key: String, value: String, launch: String? = nil) -> Int32? {
        let roots = entries.values.filter { $0.environment[key] == value && entries[$0.parent]?.environment[key] != value }
        guard let launch else { return roots.min(by: Self.isEarlier)?.pid }
        let launchKey = ContainerLaunch.launchMarker
        let launched = entries.values.filter {
            $0.environment[key] == value && $0.environment[launchKey] == launch && entries[$0.parent]?.environment[launchKey] != launch
        }
        if let root = launched.min(by: Self.isEarlier) { return root.pid }
        return roots.filter { $0.environment[launchKey] == nil && $0.terminal != 0 }.max(by: Self.isEarlier)?.pid
    }

    private static func isEarlier(_ first: Entry, _ second: Entry) -> Bool {
        first.startTicks == second.startTicks ? first.pid < second.pid : first.startTicks < second.startTicks
    }
}

struct ContainerProcessTable: ProcessTable {
    let snapshot: ProcessSnapshot
    let pathMap: EnvironmentPathMap

    func children(of pid: Int32) -> [Int32] { snapshot.children(of: pid) }

    func name(of pid: Int32) -> String? { snapshot.entries[pid]?.name }

    func commandLine(of pid: Int32, includingEnvironment: Bool) -> ProcessCommandLine {
        guard let entry = snapshot.entries[pid] else { return ProcessCommandLine() }
        let environment = includingEnvironment ? entry.environment.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value } : []
        return ProcessCommandLine(arguments: entry.arguments, environment: environment)
    }

    func startDate(of pid: Int32) -> Date? { snapshot.startDate(of: pid) }

    func openFiles(of pid: Int32) -> [String] { snapshot.entries[pid]?.openFiles ?? [] }

    func directory(of pid: Int32) -> String? { snapshot.entries[pid]?.directory }

    func processGroup(of pid: Int32) -> Int32? {
        snapshot.entries[pid].flatMap { $0.group > 0 ? $0.group : nil }
    }

    func foregroundGroup(ofTerminalOf pid: Int32) -> Int32? {
        snapshot.entries[pid].flatMap { $0.terminalGroup > 0 ? $0.terminalGroup : nil }
    }

    func isRunning(_ pid: Int32) -> Bool { snapshot.entries[pid] != nil }
}
