import Foundation

struct BundleVersion: Comparable, CustomStringConvertible, Sendable {
    let marketing: String
    let build: String

    init(marketing: String, build: String) {
        self.marketing = marketing
        self.build = build
    }

    init?(executable path: String) {
        let info = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Info.plist")
        guard let dictionary = NSDictionary(contentsOf: info),
              let marketing = dictionary["CFBundleShortVersionString"] as? String else { return nil }
        self.init(marketing: marketing, build: dictionary["CFBundleVersion"] as? String ?? "")
    }

    var description: String { "\(marketing) (\(build))" }

    static func < (lhs: BundleVersion, rhs: BundleVersion) -> Bool {
        let marketing = lhs.marketing.compare(rhs.marketing, options: .numeric)
        guard marketing == .orderedSame else { return marketing == .orderedAscending }
        return lhs.build.compare(rhs.build, options: .numeric) == .orderedAscending
    }
}
