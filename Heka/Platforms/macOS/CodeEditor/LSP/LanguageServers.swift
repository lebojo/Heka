#if os(macOS)
import Foundation

@MainActor final class LanguageServers {
    static let shared = LanguageServers(grace: .seconds(3))

    private var clients: [String: LanguageServerClient] = [:]
    private var retirements: [String: Task<Void, Never>] = [:]

    private let grace: Duration
    private let launcher: any LanguageServerLaunching

    init(grace: Duration, launcher: any LanguageServerLaunching = ProcessLanguageServerLauncher()) {
        self.grace = grace
        self.launcher = launcher
    }

    func hasClient(for spec: LanguageServerSpec, root: URL) -> Bool {
        clients[Self.key(spec, root)] != nil
    }

    func client(for spec: LanguageServerSpec, root: URL) -> LanguageServerClient {
        let key = Self.key(spec, root)
        retirements.removeValue(forKey: key)?.cancel()
        if let client = clients[key] { return client }
        let client = LanguageServerClient(spec: spec, root: root, launcher: launcher)
        clients[key] = client
        return client
    }

    func release(_ client: LanguageServerClient) {
        guard client.isIdle, let key = clients.first(where: { $0.value === client })?.key else { return }
        retirements[key]?.cancel()
        let grace = grace
        retirements[key] = Task { [weak self] in
            try? await Task.sleep(for: grace)
            guard !Task.isCancelled, client.isIdle, let self else { return }
            retirements[key] = nil
            clients[key] = nil
            await client.shutdown()
        }
    }

    func terminateAll() {
        retirements.values.forEach { $0.cancel() }
        retirements.removeAll()
        clients.removeAll()
        LanguageServerRegistry.killAll()
    }

    private static func key(_ spec: LanguageServerSpec, _ root: URL) -> String { spec.id + "\u{0}" + root.path }
}
#endif
