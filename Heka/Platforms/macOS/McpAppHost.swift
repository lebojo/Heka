import Observation

@MainActor @Observable final class McpAppHost {
    static let hiddenLifetime: Duration = .seconds(30)

    private(set) var page: McpAppPage?

    @ObservationIgnored private let runtime: @MainActor () -> (any McpAppRuntime)?
    @ObservationIgnored private var release: Task<Void, Never>?

    init(runtime: @escaping @MainActor () -> (any McpAppRuntime)?) {
        self.runtime = runtime
    }

    func page(for reference: McpAppReference) -> McpAppPage? {
        page?.reference == reference ? page : nil
    }

    func open(_ reference: McpAppReference, isDark: Bool) {
        show(reference)
        guard page?.reference != reference else { return }
        page?.close()
        let opened = McpAppPage(reference: reference, runtime: runtime)
        page = opened
        opened.open(isDark: isDark)
    }

    func close(_ reference: McpAppReference) {
        guard page?.reference == reference else { return }
        closeAll()
    }

    func closeAll() {
        release?.cancel()
        release = nil
        page?.close()
        page = nil
    }

    func show(_ reference: McpAppReference) {
        guard page?.reference == reference else { return }
        release?.cancel()
        release = nil
    }

    func hide(_ reference: McpAppReference) {
        guard page?.reference == reference else { return }
        release?.cancel()
        release = Task { [weak self] in
            try? await Task.sleep(for: Self.hiddenLifetime)
            guard !Task.isCancelled else { return }
            self?.close(reference)
        }
    }
}
