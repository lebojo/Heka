import Foundation

enum DictationStartRetry {
    struct ConfigurationChanged: Error {}

    static func run(_ attempt: (_ isRetry: Bool) throws -> Void, beforeRetry: () -> Void) throws {
        do { try attempt(false) } catch {
            beforeRetry()
            try attempt(true)
        }
    }
}
