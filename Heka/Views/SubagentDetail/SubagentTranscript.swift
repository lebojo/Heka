import SwiftUI

struct SubagentTranscript: View {
    @State private var transcript = SessionTranscript()

    let journal: URL
    let status: SubagentStatus

    var body: some View {
        Group {
            if transcript.source == .terminal {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                SessionTranscriptList(messages: transcript.messages, pending: [], approvals: [], source: transcript.source,
                                      isNative: false, canRespond: false, showsTypingIndicator: ChatActivity(subagent: status).showsIndicator)
            }
        }
        .background(Color.surface)
        .task(id: journal) {
            let monitor = AgentJournalMonitor(transcript: transcript)
            monitor.attach(AgentJournal(source: .claude, url: journal, isSubagent: true,
                                        pathMap: EnvironmentRouting.shared.pathMap(forHostPath: journal.path)))
            await Task.waitUntilCancelled()
            monitor.attach(nil)
        }
    }
}
