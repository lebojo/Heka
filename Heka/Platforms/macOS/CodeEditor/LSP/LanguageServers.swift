#if os(macOS)
import Foundation

@MainActor final class LanguageServers {
    static let shared = LanguageServers()

    private var clients: [String: LanguageServerClient] = [:]

    private init() {}

    func client(for spec: LanguageServerSpec, root: URL) -> LanguageServerClient {
        let key = spec.id + "\u{0}" + root.path
        if let client = clients[key] { return client }
        let client = LanguageServerClient(spec: spec, root: root)
        clients[key] = client
        return client
    }

    func terminateAll() {
        clients.removeAll()
        LanguageServerRegistry.killAll()
    }

    func release(_ client: LanguageServerClient) async {
        guard client.isIdle else { return }
        clients = clients.filter { $0.value !== client }
        await client.shutdown()
    }
}
#endif
