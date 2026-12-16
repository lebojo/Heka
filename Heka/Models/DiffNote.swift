import Foundation

struct DiffNote: Identifiable, Equatable, Sendable {
    struct Anchor: Hashable, Sendable {
        let path: String
        let section: GitDiffSection.Kind
        let side: ReviewSide
        var line: Int
    }

    let id: UUID
    var anchor: Anchor
    let text: String
    let quote: String
    var body: String
    var isOutdated = false

    var location: String { "\(anchor.path):\(anchor.line)" }
    var isMovable: Bool { !text.allSatisfy(\.isWhitespace) }
}

struct DiffNoteSet: Equatable, Sendable {
    private struct Position: Hashable {
        let side: ReviewSide
        let line: Int
    }

    private(set) var anchored: [DiffNote.Anchor: DiffNote] = [:]
    private(set) var outdated: [DiffNote] = []

    var count: Int { anchored.count + outdated.count }
    var isEmpty: Bool { anchored.isEmpty && outdated.isEmpty }
    var ordered: [DiffNote] {
        (anchored.values + outdated).sorted {
            ($0.anchor.path, $0.anchor.line, $0.id.uuidString) < ($1.anchor.path, $1.anchor.line, $1.id.uuidString)
        }
    }

    subscript(anchor: DiffNote.Anchor) -> DiffNote? { anchored[anchor] }

    mutating func save(_ body: String, at anchor: DiffNote.Anchor, text: String, quote: String) {
        if anchored[anchor] != nil {
            anchored[anchor]?.body = body
        } else {
            anchored[anchor] = DiffNote(id: UUID(), anchor: anchor, text: text, quote: quote, body: body)
        }
    }

    mutating func update(_ id: UUID, body: String) {
        if let index = outdated.firstIndex(where: { $0.id == id }) {
            outdated[index].body = body
        } else if let anchor = anchored.first(where: { $0.value.id == id })?.key {
            anchored[anchor]?.body = body
        }
    }

    mutating func remove(_ ids: Set<UUID>) {
        anchored = anchored.filter { !ids.contains($0.value.id) }
        outdated.removeAll { ids.contains($0.id) }
    }

    mutating func reanchor(path: String, sections: [GitDiffSection], covering kinds: Set<GitDiffSection.Kind>) {
        func isAffected(_ note: DiffNote) -> Bool { note.anchor.path == path && kinds.contains(note.anchor.section) }
        let affected = (anchored.values.filter(isAffected) + outdated.filter(isAffected))
            .sorted { ($0.anchor.line, $0.id.uuidString) < ($1.anchor.line, $1.id.uuidString) }
        guard !affected.isEmpty else { return }
        anchored = anchored.filter { !isAffected($0.value) }
        outdated.removeAll(where: isAffected)
        for (kind, notes) in Dictionary(grouping: affected, by: \.anchor.section).sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            place(notes, in: sections.first { $0.kind == kind }?.lines ?? [])
        }
    }

    private mutating func place(_ notes: [DiffNote], in lines: [GitDiffLine]) {
        let wantedPositions = Set(notes.map { Position(side: $0.anchor.side, line: $0.anchor.line) })
        let wantedTexts = Set(notes.lazy.filter(\.isMovable).map(\.text))
        var texts: [Position: String] = [:]
        var candidates: [String: [Position]] = [:]
        for line in lines {
            guard let position = line.notePosition.map({ Position(side: $0.side, line: $0.line) }) else { continue }
            if wantedPositions.contains(position) { texts[position] = line.text }
            if wantedTexts.contains(line.text) { candidates[line.text, default: []].append(position) }
        }
        var claimed: Set<Position> = []
        var moving: [DiffNote] = []
        for note in notes {
            let position = Position(side: note.anchor.side, line: note.anchor.line)
            if texts[position] == note.text, claimed.insert(position).inserted {
                settle(note, at: position.line)
            } else {
                moving.append(note)
            }
        }
        for note in moving {
            let nearest = candidates[note.text, default: []].lazy
                .filter { $0.side == note.anchor.side && !claimed.contains($0) }
                .min { abs($0.line - note.anchor.line) < abs($1.line - note.anchor.line) }
            if let nearest {
                claimed.insert(nearest)
                settle(note, at: nearest.line)
            } else {
                var lost = note
                lost.isOutdated = true
                outdated.append(lost)
            }
        }
    }

    private mutating func settle(_ note: DiffNote, at line: Int) {
        var settled = note
        settled.anchor.line = line
        settled.isOutdated = false
        anchored[settled.anchor] = settled
    }
}

extension GitDiffLine {
    var notePosition: (side: ReviewSide, line: Int)? {
        switch kind {
        case .deletion: oldNumber.map { (.old, $0) }
        case .addition, .context: newNumber.map { (.new, $0) }
        case .hunk, .meta: nil
        }
    }
}

extension GitDiffSection {
    static let noteQuoteContext = 3

    func noteQuote(endingAt lineID: Int) -> String {
        guard lines.indices.contains(lineID) else { return "" }
        var first = lineID
        while first > 0, lineID - first < Self.noteQuoteContext, !lines[first - 1].kind.isBanner { first -= 1 }
        return lines[first...lineID].map { line in
            switch line.kind {
            case .addition: "+" + line.text
            case .deletion: "-" + line.text
            case .context, .hunk, .meta: " " + line.text
            }
        }.joined(separator: "\n")
    }
}

extension GitChangeScope {
    var sectionKinds: Set<GitDiffSection.Kind> {
        switch self {
        case .staged: [.staged]
        case .unstaged: [.unstaged, .untracked]
        case .branch: [.committed]
        }
    }
}
