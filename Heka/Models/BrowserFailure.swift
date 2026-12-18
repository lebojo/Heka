import Foundation

enum BrowserFailure: Equatable, Sendable {
    case refused(host: String)
    case dns(host: String)
    case offline
    case timedOut(host: String)
    case tls(host: String, detail: String)
    case authenticationRequired(host: String)
    case crashed
    case other(String)

    private static let interruptedWebKitCodes: Set<Int> = [102]

    init?(_ error: any Error, url: URL?) {
        let error = error as NSError
        let host = url?.host(percentEncoded: false) ?? ""
        let authority = url?.port.map { "\(host):\($0)" } ?? host
        guard error.domain == NSURLErrorDomain else {
            guard !(error.domain == "WebKitErrorDomain" && Self.interruptedWebKitCodes.contains(error.code)) else { return nil }
            self = .other(error.localizedDescription)
            return
        }
        switch error.code {
        case NSURLErrorCancelled: return nil
        case NSURLErrorUserCancelledAuthentication, NSURLErrorUserAuthenticationRequired: self = .authenticationRequired(host: authority)
        case NSURLErrorCannotConnectToHost: self = .refused(host: authority)
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: self = .dns(host: host)
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff: self = .offline
        case NSURLErrorTimedOut: self = .timedOut(host: authority)
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected,
             NSURLErrorClientCertificateRequired:
            self = .tls(host: host, detail: error.localizedDescription)
        default: self = .other(error.localizedDescription)
        }
    }

    var summary: String {
        switch self {
        case .refused(let host): String(localized: "No server is answering on \(host).")
        case .dns(let host): String(localized: "The host \(host) was not found.")
        case .offline: String(localized: "The Mac is offline.")
        case .timedOut(let host): String(localized: "\(host) did not answer in time.")
        case .tls(let host, let detail): String(localized: "The connection to \(host) isn’t secure: \(detail)")
        case .authenticationRequired(let host): String(localized: "\(host) needs a username and password.")
        case .crashed: String(localized: "The page process crashed.")
        case .other(let message): message
        }
    }

    var isAuthenticationRequired: Bool {
        if case .authenticationRequired = self { true } else { false }
    }

    var isRefused: Bool {
        if case .refused = self { true } else { false }
    }
}
