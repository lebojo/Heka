import Observation
import SwiftUI

struct McpAppAccess {
    let host: McpAppHost
    let owner: ObjectIdentifier
    let runtime: @MainActor () -> (any McpAppRuntime)?
}

extension EnvironmentValues {
    @Entry var mcpApps: McpAppAccess?
}

@MainActor @Observable final class McpAppHost {
    static let hiddenLifetime: Duration = .seconds(30)

    private(set) var page: McpAppPage?

    static let maximumDismissed = 64

    @ObservationIgnored private var owner: ObjectIdentifier?
    @ObservationIgnored private var dismissed: Set<McpAppReference> = []
    @ObservationIgnored private var release: Task<Void, Never>?

    func page(for reference: McpAppReference) -> McpAppPage? {
        page?.reference == reference ? page : nil
    }

    func open(_ reference: McpAppReference, access: McpAppAccess, isDark: Bool) {
        show(reference)
        dismissed.remove(reference)
        guard page?.reference != reference else { return }
        page?.close()
        let opened = McpAppPage(reference: reference, runtime: access.runtime)
        owner = access.owner
        page = opened
        opened.open(isDark: isDark)
    }

    func isDismissed(_ reference: McpAppReference) -> Bool {
        dismissed.contains(reference)
    }

    func dismiss(_ reference: McpAppReference) {
        if dismissed.count >= Self.maximumDismissed { dismissed = [] }
        dismissed.insert(reference)
        close(reference)
    }

    func close(_ reference: McpAppReference) {
        guard page?.reference == reference else { return }
        closeAll()
    }

    func closeAll(ownedBy chat: ObjectIdentifier) {
        guard owner == chat else { return }
        closeAll()
    }

    func closeAll() {
        release?.cancel()
        release = nil
        page?.close()
        page = nil
        owner = nil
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
