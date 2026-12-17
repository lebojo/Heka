import Foundation

enum WebAddress {
    enum Failure: LocalizedError, Equatable {
        case empty
        case tooLong
        case notAnAddress(String)
        case localFile
        case unsupportedScheme(String)

        var errorDescription: String? {
            switch self {
            case .empty: String(localized: "Type an address, such as localhost:3000 or example.com.")
            case .tooLong: String(localized: "This address is longer than \(WebAddress.maximumLength) characters.")
            case .notAnAddress(let text): String(localized: "“\(text)” isn’t a web address. Type a host such as localhost:3000 or example.com, or a full http:// or https:// URL. The browser pane doesn’t search the web.")
            case .localFile: String(localized: "The browser pane doesn’t open local files. Use http://localhost with a dev server, or open the file in the file preview.")
            case .unsupportedScheme(let scheme): String(localized: "The browser pane opens http and https addresses only, not “\(scheme):”.")
            }
        }
    }

    static let maximumLength = 2048

    static func normalize(_ input: String) throws -> URL {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.empty }
        guard text.count <= maximumLength else { throw Failure.tooLong }
        guard !text.contains(where: { $0.isWhitespace || $0.isNewline }) else { throw Failure.notAnAddress(String(text.prefix(80))) }
        if let scheme = scheme(of: text) {
            if scheme == "file" { throw Failure.localFile }
            guard scheme == "http" || scheme == "https", text.dropFirst(scheme.count).hasPrefix("://") else { throw Failure.unsupportedScheme(scheme) }
            return try validated(text, original: text)
        }
        let authority = text.prefix { !"/?#".contains($0) }
        guard let components = URLComponents(string: "http://" + authority), let host = components.host, !host.isEmpty else {
            throw Failure.notAnAddress(text)
        }
        let isNamed = host.contains(".") || isLoopback(host) || components.port != nil || host.contains(":")
        guard isNamed else { throw Failure.notAnAddress(text) }
        return try validated((isLoopback(host) ? "http://" : "https://") + text, original: text)
    }

    private static func scheme(of text: String) -> String? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let name = text[..<colon]
        guard let first = name.first, first.isASCII, first.isLetter, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }) else { return nil }
        let rest = text[text.index(after: colon)...]
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        let isPort = !digits.isEmpty && (rest.dropFirst(digits.count).first.map { "/?#".contains($0) } ?? true)
        return isPort ? nil : name.lowercased()
    }

    static func persistable(_ address: String) -> String {
        guard var components = URLComponents(string: address), components.host != nil else { return address }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        return components.string ?? address
    }

    static func isTrustedLoopback(_ host: String, resolved: [String] = []) -> Bool {
        guard isLoopback(host) else { return false }
        let name = host.lowercased()
        guard name.hasSuffix(".localhost") else { return true }
        return !resolved.isEmpty && resolved.allSatisfy(isLoopback)
    }

    static func isLoopback(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        let isIPv4Loopback = octets.count == 4 && octets[0] == "127" && octets.allSatisfy { UInt8($0) != nil }
        return host == "localhost" || host.hasSuffix(".localhost") || host == "::1" || isIPv4Loopback
    }

    static func title(of address: String) -> String {
        guard !address.isEmpty else { return String(localized: "Browser") }
        return URL(string: address)?.host(percentEncoded: false) ?? address
    }

    private static func validated(_ text: String, original: String) throws -> URL {
        guard let components = URLComponents(string: text), let scheme = components.scheme, ["http", "https"].contains(scheme.lowercased()),
              let host = components.host, !host.isEmpty, let url = components.url else { throw Failure.notAnAddress(original) }
        return url
    }
}
