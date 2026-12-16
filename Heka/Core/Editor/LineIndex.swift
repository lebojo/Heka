import Foundation

struct LineIndex: Sendable {
    private(set) var starts: [Int] = [0]
    private(set) var length = 0

    var count: Int { starts.count }

    init(_ text: NSString) {
        let length = text.length
        self.length = length
        var buffer = [unichar](repeating: 0, count: 4096)
        var offset = 0
        while offset < length {
            let chunk = min(buffer.count, length - offset)
            text.getCharacters(&buffer, range: NSRange(location: offset, length: chunk))
            for index in 0..<chunk where buffer[index] == 0x0A { starts.append(offset + index + 1) }
            offset += chunk
        }
    }

    func line(at offset: Int) -> Int {
        var low = 0, high = starts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= offset { low = middle } else { high = middle }
        }
        return low + 1
    }

    func offset(ofLine number: Int) -> Int? {
        starts.indices.contains(number - 1) ? starts[number - 1] : nil
    }

    mutating func replace(_ range: NSRange, with replacement: NSString) {
        let first = firstStart(after: range.location)
        let last = firstStart(after: range.upperBound)
        var inserted: [Int] = []
        for position in 0..<replacement.length where replacement.character(at: position) == 0x0A { inserted.append(range.location + position + 1) }
        let delta = replacement.length - range.length
        if delta != 0 { for index in last..<starts.count { starts[index] += delta } }
        starts.replaceSubrange(first..<last, with: inserted)
        length += delta
    }

    private func firstStart(after offset: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] > offset { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
