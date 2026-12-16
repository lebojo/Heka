import Foundation

struct LineIndex: Sendable {
    private(set) var starts: [Int] = [0]

    var count: Int { starts.count }

    init(_ text: NSString) {
        let length = text.length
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
}
