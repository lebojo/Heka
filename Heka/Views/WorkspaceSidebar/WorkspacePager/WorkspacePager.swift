#if os(macOS)
import SwiftUI

struct WorkspacePager: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(WorkspaceStore.self) private var store
    @Environment(EnvironmentStore.self) private var environments
    @Environment(WorkspaceSlide.self) private var slide

    @State private var pager = SidebarPager()
    @State private var source = UUID()

    let page: SidebarPage

    private var order: [UUID] { environments.workspaces.map(\.id) }

    func body(content: Content) -> some View {
        ZStack {
            content.modifier(PagerLayer(pager: pager, role: .current))
            if let incoming = pager.incoming {
                WorkspacePeek(workspaceID: incoming, page: page).modifier(PagerLayer(pager: pager, role: .incoming))
            }
        }
        .clipped()
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { pager.width = $0 }
        .background {
            if environments.workspaces.count > 1 {
                SidebarSwipeMonitor(onBegin: beginSwipe, onDrag: { pager.drag(by: $0) }, onEnd: endSwipe)
            }
        }
        .onChange(of: slide.request) { _, request in
            guard let request, request.source != source else { return }
            Task { await follow(request) }
        }
        .onAppear { slide.mount() }
        .onDisappear { slide.unmount() }
    }

    private func beginSwipe() {
        pager.reducesMotion = reduceMotion
        pager.begin(order: order, active: environments.activeWorkspaceID)
    }

    private func endSwipe(_ velocity: CGFloat) {
        guard pager.phase == .dragging else { return }
        Task {
            let target = pager.release(velocity: velocity)
            if let target { slide.go(to: target, from: source, in: environments) }
            if reduceMotion, let target {
                await pager.slide(to: target, order: order, active: environments.activeWorkspaceID, reduceMotion: true)
            } else if !reduceMotion {
                await pager.finish()
            }
            if let target {
                guard slide.request?.source == source else { return pager.rest() }
                commit(target)
            } else {
                pager.rest()
            }
        }
    }

    private func follow(_ request: WorkspaceSlide.Request) async {
        await pager.slide(to: request.target, order: order, active: environments.activeWorkspaceID, reduceMotion: reduceMotion)
        guard slide.request == request else { return pager.rest() }
        commit(request.target)
    }

    private func commit(_ target: UUID) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if environments.activeWorkspaceID != target, environments.workspace(target) != nil {
                environments.activeWorkspaceID = target
                store.switchEnvironment(to: environments.activeWorkspaceID)
            }
            pager.rest()
        }
    }
}
#endif
