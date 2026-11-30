import CryptoKit
import Foundation

enum RelayPreamble {
    enum Command: String, Sendable {
        case hello = "HELLO"
        case connect = "CONNECT"
        case join = "JOIN"
    }

    static let minimumPasswordLength = 16
    private static let version = "heka-relay/1"

    static func line(_ command: Command, id: String, password: String, date: Date = .now,
                     nonce: String = randomNonce()) -> Data {
        let timestamp = UInt64(max(0, date.timeIntervalSince1970))
        let signature = sign(command, id: id, timestamp: timestamp, nonce: nonce, password: password)
        return Data("\(command.rawValue) \(id) \(timestamp) \(nonce) \(signature)\n".utf8)
    }

    static func sign(_ command: Command, id: String, timestamp: UInt64, nonce: String, password: String) -> String {
        let message = Data("\(version) \(command.rawValue) \(id) \(timestamp) \(nonce)".utf8)
        let code = HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: Data(password.utf8)))
        return code.map { String(format: "%02x", $0) }.joined()
    }

    static func randomNonce() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }

    static func validated(_ password: String) throws -> String {
        let value = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= minimumPasswordLength else {
            throw RemoteError(message: String(localized: "The relay password must be at least 16 characters. Copy the one shown when the relay was installed."))
        }
        return value
    }
}
