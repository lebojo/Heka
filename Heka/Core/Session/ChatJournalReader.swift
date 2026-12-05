import Foundation

actor ChatJournalReader<Decoder: ChatJournalDecoder> {
    private var fileID: UInt64?
    private var position: UInt64 = 0
    private var pending = Data()
    private var discarding = false
    private var decoder = Decoder()
    private let initialLimit: UInt64 = 2_097_152
    private let recordLimit = 16_777_216
    private let pathMap: EnvironmentPathMap

    init(pathMap: EnvironmentPathMap = .identity) {
        self.pathMap = pathMap
    }

    var options: AgentOptionsReport { decoder.options }

    func read(_ url: URL) -> [SessionMessage] {
        guard let file = pathMap.openFile(url.path) else { return decoder.messages }
        defer { try? file.close() }
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0 else { return decoder.messages }
        let size = UInt64(info.st_size), inode = UInt64(info.st_ino)
        if inode != fileID || size < position {
            fileID = inode
            position = size > initialLimit ? size - initialLimit : 0
            pending = Data()
            discarding = position > 0 && !Self.lineEnds(before: position, in: file)
            decoder = Decoder()
        }
        try? file.seek(toOffset: position)
        while position < size {
            guard let bytes = try? file.read(upToCount: Int(min(65_536, size - position))), !bytes.isEmpty else { break }
            position += UInt64(bytes.count)
            var searchStart = pending.endIndex
            pending.append(bytes)
            var lineStart = pending.startIndex
            while let end = pending[searchStart...].firstIndex(of: 10) {
                let line = Data(pending[lineStart..<end])
                let offset = position - UInt64(pending.endIndex - lineStart)
                if !discarding { decoder.consume(line, offset: offset) }
                discarding = false
                lineStart = pending.index(after: end)
                searchStart = lineStart
            }
            if lineStart > pending.startIndex { pending = Data(pending[lineStart...]) }
            if pending.count > recordLimit {
                if !discarding { decoder.consumeOversized(Data(pending.prefix(65_536))) }
                pending.removeAll(keepingCapacity: false)
                discarding = true
            }
        }
        decoder.trim()
        return decoder.messages
    }

    private static func lineEnds(before position: UInt64, in file: FileHandle) -> Bool {
        guard (try? file.seek(toOffset: position - 1)) != nil, let byte = try? file.read(upToCount: 1) else { return false }
        return byte.first == 10
    }
}
