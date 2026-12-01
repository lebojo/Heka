import Foundation

enum ForgeDate {
    static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let date = (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        guard let date, date > Date(timeIntervalSince1970: 0) else { return nil }
        return date
    }

    static func duration(from start: String?, to end: String?) -> Duration? {
        guard let start = parse(start), let end = parse(end), end >= start else { return nil }
        return .seconds(end.timeIntervalSince(start).rounded())
    }
}
