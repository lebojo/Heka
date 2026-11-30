import Foundation

extension Data {
    static let utf8ByteOrderMark = Data([0xEF, 0xBB, 0xBF])

    var startsWithUTF8ByteOrderMark: Bool { starts(with: Data.utf8ByteOrderMark) }
}
