import Foundation

struct McpAppPolicy: Equatable, Sendable {
    static let maximumSourcesPerList = 32
    static let sharedHostSuffixes: Set<String> = [
        "github.io", "githubusercontent.com", "herokuapp.com", "vercel.app", "netlify.app", "pages.dev", "workers.dev", "web.app",
        "firebaseapp.com", "appspot.com", "cloudfront.net", "amazonaws.com", "azurewebsites.net", "blogspot.com", "glitch.me",
        "ngrok.io", "ngrok-free.app", "onrender.com", "fly.dev", "surge.sh", "windows.net", "r2.dev", "trycloudflare.com", "gitlab.io",
        "repl.co", "replit.app", "loca.lt", "supabase.co", "railway.app"
    ]
    static let knownPermissions = ["camera", "microphone", "geolocation", "clipboardWrite"]

    let contentSecurityPolicy: String
    let deniedPermissions: [String]
    let blockedSourceCount: Int

    init(resourceMeta: RuntimeJSON?) {
        let interface = resourceMeta?["ui"]
        let csp = interface?["csp"]
        var blocked = 0
        func sources(_ key: String) -> [String] {
            let requested = csp?[key]?.array?.compactMap(\.string) ?? []
            let accepted = requested.prefix(Self.maximumSourcesPerList).filter(Self.isValidSource)
            blocked += requested.count - accepted.count
            return Array(accepted)
        }
        let resources = sources("resourceDomains")
        let connections = sources("connectDomains")
        let frames = sources("frameDomains")
        let bases = sources("baseUriDomains")
        func list(_ base: [String], _ extra: [String]) -> String { (base + extra).joined(separator: " ") }
        contentSecurityPolicy = [
            "default-src 'none'",
            "script-src " + list(["'self'", "'unsafe-inline'"], resources),
            "style-src " + list(["'self'", "'unsafe-inline'"], resources),
            "img-src " + list(["'self'", "data:"], resources),
            "media-src " + list(["'self'", "data:"], resources),
            "font-src " + list(["'self'"], resources),
            "connect-src " + (connections.isEmpty ? "'none'" : list(["'self'"], connections)),
            "frame-src " + (frames.isEmpty ? "'none'" : list([], frames)),
            "base-uri " + (bases.isEmpty ? "'none'" : list([], bases)),
            "object-src 'none'",
            "form-action 'none'"
        ].joined(separator: "; ")
        deniedPermissions = Self.knownPermissions.filter { interface?["permissions"]?[$0] != nil }
        blockedSourceCount = blocked
    }

    static func isValidSource(_ source: String) -> Bool {
        guard source.utf8.count <= 255, let separator = source.range(of: "://") else { return false }
        guard ["https", "wss"].contains(String(source[..<separator.lowerBound])) else { return false }
        var authority = source[separator.upperBound...]
        if let colon = authority.lastIndex(of: ":") {
            let port = authority[authority.index(after: colon)...]
            guard (1...5).contains(port.utf8.count), port.utf8.allSatisfy({ (48...57).contains($0) }), (1...65_535).contains(Int(port) ?? 0) else { return false }
            authority = authority[..<colon]
        }
        let isWildcard = authority.hasPrefix("*.")
        if isWildcard { authority = authority.dropFirst(2) }
        let labels = authority.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy(isValidLabel), labels.last?.utf8.allSatisfy({ (48...57).contains($0) }) == false else { return false }
        return !isWildcard || !coversUnrelatedSites(labels)
    }

    private static func coversUnrelatedSites(_ labels: [Substring]) -> Bool {
        let lowered = labels.map { $0.lowercased() }
        if lowered.indices.contains(where: { sharedHostSuffixes.contains(lowered[$0...].joined(separator: ".")) }) { return true }
        return labels.count == 2 && labels[1].utf8.count == 2 && labels[0].utf8.count <= 3
    }

    private static func isValidLabel(_ label: Substring) -> Bool {
        guard (1...63).contains(label.utf8.count), label.first != "-", label.last != "-" else { return false }
        return label.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 }
    }
}
