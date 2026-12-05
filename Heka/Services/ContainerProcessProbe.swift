import Foundation
import Synchronization

struct ProcessSnapshotParser: Sendable {
    private struct Pending {
        let sequence: String
        let bootTime: TimeInterval
        let clockTicks: Int
        var entries: [Int32: ProcessSnapshot.Entry] = [:]
        var arguments: [Int32: [String]] = [:]
        var environment: [Int32: [String: String]] = [:]
        var openFiles: [Int32: [String]] = [:]
    }

    static let lineLimit = 1_048_576

    private var buffer = Data()
    private var pending: Pending?
    private var isSkippingLine = false

    mutating func consume(_ data: Data, at date: Date = .now) -> [ProcessSnapshot] {
        buffer.append(data)
        var snapshots: [ProcessSnapshot] = []
        while let newline = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            if isSkippingLine {
                isSkippingLine = false
            } else if let snapshot = read(line, at: date) {
                snapshots.append(snapshot)
            }
        }
        if buffer.count > Self.lineLimit {
            buffer.removeAll()
            isSkippingLine = true
        }
        return snapshots
    }

    static func parse(_ text: String, at date: Date = .now) -> [ProcessSnapshot] {
        var parser = ProcessSnapshotParser()
        return parser.consume(Data(text.utf8), at: date)
    }

    static func unescaped(_ field: Substring) -> String {
        guard field.contains("\\") else { return String(field) }
        var result = ""
        var escaping = false
        for character in field {
            if escaping {
                switch character {
                case "t": result.append("\t")
                case "n": result.append("\n")
                case "0": result.append("\0")
                default: result.append(character)
                }
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        if escaping { result.append("\\") }
        return result
    }

    private mutating func read(_ line: String, at date: Date) -> ProcessSnapshot? {
        if line.hasPrefix(ContainerProbeScript.beginMarker) {
            begin(line)
            return nil
        }
        if line.hasPrefix(ContainerProbeScript.endMarker) {
            defer { pending = nil }
            let sequence = line.dropFirst(ContainerProbeScript.endMarker.count).trimmingCharacters(in: .whitespaces)
            guard let pending, pending.sequence == sequence else { return nil }
            return snapshot(of: pending, at: date)
        }
        guard pending != nil else { return nil }
        record(line.split(separator: "\t", omittingEmptySubsequences: false))
        return nil
    }

    private mutating func begin(_ line: String) {
        let fields = line.dropFirst(ContainerProbeScript.beginMarker.count).split(separator: " ")
        guard fields.count >= 3, let bootTime = TimeInterval(fields[1]), let clockTicks = Int(fields[2]) else {
            pending = nil
            return
        }
        pending = Pending(sequence: String(fields[0]), bootTime: bootTime, clockTicks: clockTicks)
    }

    private mutating func record(_ fields: [Substring]) {
        guard fields.count >= 3, let pid = Int32(fields[1]), pid > 0 else { return }
        switch fields[0] {
        case "P":
            guard fields.count >= 9, let parent = Int32(fields[2]), let group = Int32(fields[3]), let terminalGroup = Int32(fields[4]),
                  let start = UInt64(fields[5]) else { return }
            let directory = Self.unescaped(fields[8])
            pending?.entries[pid] = ProcessSnapshot.Entry(pid: pid, parent: parent, group: group, terminalGroup: terminalGroup, startTicks: start,
                                                          terminal: Int64(fields[6]) ?? 0, name: Self.unescaped(fields[7]),
                                                          directory: directory.isEmpty ? nil : directory)
        case "A":
            var arguments = fields.dropFirst(2)
            if arguments.count > 1, arguments.last?.isEmpty == true { arguments = arguments.dropLast() }
            pending?.arguments[pid] = arguments.map(Self.unescaped)
        case "E":
            guard fields.count >= 4, !fields[2].isEmpty else { return }
            pending?.environment[pid, default: [:]][String(fields[2])] = Self.unescaped(fields[3])
        case "F":
            pending?.openFiles[pid, default: []].append(Self.unescaped(fields[2]))
        default:
            return
        }
    }

    private func snapshot(of pending: Pending, at date: Date) -> ProcessSnapshot {
        let entries = pending.entries.values.map { entry in
            var entry = entry
            entry.arguments = pending.arguments[entry.pid] ?? []
            entry.environment = pending.environment[entry.pid] ?? [:]
            entry.openFiles = pending.openFiles[entry.pid] ?? []
            return entry
        }
        return ProcessSnapshot(bootTime: pending.bootTime, clockTicks: pending.clockTicks, entries: entries, capturedAt: date)
    }
}

actor ContainerProcessProbe {
    typealias Launcher = @Sendable () throws -> RuntimeProcess

    struct Backoff: Sendable {
        var initial = Duration.seconds(1)
        var maximum = Duration.seconds(30)
    }

    private let launch: Launcher
    private let backoff: Backoff
    private let publish: @Sendable (ProcessSnapshot) -> Void
    private var loop: Task<Void, Never>?
    private var isStopped = false

    init(backoff: Backoff = Backoff(), launch: @escaping Launcher, publish: @escaping @Sendable (ProcessSnapshot) -> Void) {
        self.launch = launch
        self.backoff = backoff
        self.publish = publish
    }

    static func command(script: String = ContainerProbeScript.text) -> [String] {
        ["/bin/sh", "-c", script]
    }

    static func launcher(for target: EnvironmentTarget) -> Launcher {
        {
            let commandLine = try target.engine.execCommandLine(target.exec(command(), interactive: true))
            guard let executable = commandLine.first else { throw ContainerEngineError.invalidArgument(String(localized: "The command to run is empty.")) }
            return try RuntimeProcess(executable: RuntimeExecutable(path: executable, searchPath: nil), arguments: Array(commandLine.dropFirst()),
                                      directory: "/")
        }
    }

    var isRunning: Bool { loop != nil }

    func start() {
        guard loop == nil, !isStopped else { return }
        loop = Task { await run() }
    }

    func stop() async {
        isStopped = true
        guard let loop else { return }
        loop.cancel()
        await loop.value
        self.loop = nil
    }

    private func run() async {
        var delay = backoff.initial
        while !Task.isCancelled {
            if let process = try? launch() {
                if await read(process) { delay = backoff.initial }
                await process.stop(grace: .milliseconds(500))
            }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: delay)
            delay = min(delay * 2, backoff.maximum)
        }
    }

    private func read(_ process: RuntimeProcess) async -> Bool {
        var parser = ProcessSnapshotParser()
        var published = false
        for await chunk in process.output {
            for snapshot in parser.consume(chunk) {
                publish(snapshot)
                published = true
            }
        }
        return published
    }
}

final class ContainerProcessProbes: Sendable {
    typealias MakeLauncher = @Sendable (EnvironmentTarget) -> ContainerProcessProbe.Launcher

    static let shared = ContainerProcessProbes()

    private struct Running {
        let containerName: String
        let probe: ContainerProcessProbe
    }

    private struct State {
        var running: [UUID: Running] = [:]
        var snapshots: [UUID: ProcessSnapshot] = [:]
    }

    private let state = Mutex(State())
    private let makeLauncher: MakeLauncher
    private let backoff: ContainerProcessProbe.Backoff

    init(backoff: ContainerProcessProbe.Backoff = .init(), makeLauncher: @escaping MakeLauncher = ContainerProcessProbe.launcher(for:)) {
        self.makeLauncher = makeLauncher
        self.backoff = backoff
    }

    var environmentIDs: Set<UUID> { state.withLock { Set($0.running.keys) } }

    func snapshot(for id: UUID, at date: Date = .now) -> ProcessSnapshot? {
        state.withLock { $0.snapshots[id] }.flatMap { $0.isFresh(at: date) ? $0 : nil }
    }

    func publish(_ snapshot: ProcessSnapshot, for id: UUID) {
        state.withLock { state in
            guard state.running[id] != nil else { return }
            state.snapshots[id] = snapshot
        }
    }

    func retain(_ targets: [EnvironmentTarget]) {
        let wanted = Dictionary(targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let (started, stopped) = state.withLock { state -> ([ContainerProcessProbe], [ContainerProcessProbe]) in
            var stopped: [ContainerProcessProbe] = []
            for (id, running) in state.running where wanted[id]?.containerName != running.containerName {
                stopped.append(running.probe)
                state.running[id] = nil
                state.snapshots[id] = nil
            }
            var started: [ContainerProcessProbe] = []
            for (id, target) in wanted where state.running[id] == nil {
                let probe = ContainerProcessProbe(backoff: backoff, launch: makeLauncher(target)) { [weak self] snapshot in
                    self?.publish(snapshot, for: id)
                }
                state.running[id] = Running(containerName: target.containerName, probe: probe)
                started.append(probe)
            }
            return (started, stopped)
        }
        for probe in stopped { Task { await probe.stop() } }
        for probe in started { Task { await probe.start() } }
    }

    func stopAll() async {
        let probes = state.withLock { state in
            defer { state = State() }
            return state.running.values.map(\.probe)
        }
        for probe in probes { await probe.stop() }
    }
}

struct GuestTerminal: Sendable {
    let table: ContainerProcessTable
    let root: Int32

    init?(snapshot: ProcessSnapshot?, marker: ContainerLaunch.Marker, pathMap: EnvironmentPathMap) {
        guard let snapshot, let root = snapshot.root(marked: marker.key, value: marker.value, launch: marker.launch) else { return nil }
        table = ContainerProcessTable(snapshot: snapshot, pathMap: pathMap)
        self.root = root
    }

    var arguments: [String] { table.arguments(of: root) }
    var foregroundGroup: Int32? { table.foregroundGroup(ofTerminalOf: root) }
    var isRootInForeground: Bool { foregroundGroup == root }
    var hostDirectory: String? { table.hostDirectory(of: root) }

    var groups: Set<Int32> {
        Set([table.processGroup(of: root), foregroundGroup].compactMap { $0 }.filter { $0 > 1 })
    }
}
