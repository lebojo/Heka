#if os(macOS)
import SwiftUI

struct CheckFixButton: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(InspectorStore.self) private var model

    let check: FailedCheck?
    let remote: RemoteSnapshot
    let root: String
    let source: any InspectorSource

    var body: some View {
        if let check, let review = model.review, source.canWriteRepository {
            Button("Fix with \(settings.agentLaunch.agent.title)…", systemImage: "wand.and.sparkles") { open(check, in: review) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Send this failing check and the end of its log to an agent")
        }
    }

    private func open(_ check: FailedCheck, in review: ReviewSession) {
        review.fixChecks([check], template: settings.prompts.checkFix, agent: settings.agentLaunch.agent) { [source, remote, root] check in
            try await source.failingLog(of: check, in: remote, at: root)
        }
    }
}
#endif
