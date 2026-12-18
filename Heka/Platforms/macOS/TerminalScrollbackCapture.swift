import Foundation
import SwiftTerm

struct TerminalScrollbackCapture: @unchecked Sendable {
    let view: TerminalView

    nonisolated func encoded(lines: Int, savedAt: Date) -> Data? {
        guard let snapshot = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: lines), buffer: .normal) else { return nil }
        let uncolored = TerminalContentSnapshot(inputState: snapshot.inputState, bufferKind: .normal, dimensions: snapshot.dimensions,
                                                capturedRange: snapshot.capturedRange, liveTopRow: snapshot.liveTopRow, rows: snapshot.rows)
        return TerminalScrollback.encode(ansi: uncolored.ansiRepresentation(), columns: snapshot.dimensions.cols, rows: snapshot.dimensions.rows,
                                         savedAt: savedAt, maximumLines: lines)
    }
}

struct TerminalScrollbackJob: Sendable {
    let id: UUID
    let revision: Int
    let capture: TerminalScrollbackCapture
}

struct TerminalScrollbackOutcome: Sendable {
    var saved: [UUID: Int] = [:]
    var firstError: (any Error)?
}

extension TerminalScrollbackStore {
    @concurrent func persist(_ jobs: [TerminalScrollbackJob], lines: Int, removing: [UUID], keeping: Set<UUID>, restored: Set<UUID> = []) async -> TerminalScrollbackOutcome {
        let now = Date.now
        for id in removing { delete(id) }
        var outcome = TerminalScrollbackOutcome()
        await withTaskGroup(of: (TerminalScrollbackJob, (any Error)?).self) { group in
            for job in jobs {
                group.addTask {
                    do {
                        if let data = job.capture.encoded(lines: lines, savedAt: now) { try write(data, for: job.id) } else { delete(job.id) }
                        return (job, nil)
                    } catch { return (job, error) }
                }
            }
            for await (job, error) in group {
                if let error { outcome.firstError = outcome.firstError ?? error } else { outcome.saved[job.id] = job.revision }
            }
        }
        prune(keeping: keeping.union(jobs.map(\.id)))
        limitTotalSize(protecting: Set(outcome.saved.keys).union(restored))
        return outcome
    }
}
