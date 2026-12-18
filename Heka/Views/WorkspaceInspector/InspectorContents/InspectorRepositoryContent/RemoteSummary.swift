import SwiftUI

struct RemoteSummary: View {
    let model: InspectorStore

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(model.remote?.hosting.title ?? String(localized: "Remote Repository")).font(.sectionTitle)
            if let remote = model.remote {
                if let url = URL(string: remote.repository.url) { Link(remote.repository.nameWithOwner, destination: url).lineLimit(2) }
                if let pr = remote.changeRequest {
                    if let url = URL(string: pr.url) { Link("\(remote.hosting.changeRequestPrefix)\(pr.number) · \(pr.title)", destination: url).font(.callout) }
                    Text("\(pr.isDraft ? String(localized: "Draft") : pr.state) · \(pr.headRefName) → \(pr.baseRefName)")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                } else if let error = remote.changeRequestError {
                    InspectorNotice(title: remote.hosting.changeRequestUnavailableTitle, error: error)
                } else {
                    Text(remote.hosting.noChangeRequestMessage)
                        .font(.callout).foregroundStyle(Color.textSecondary)
                }
            } else if let error = model.remoteError {
                InspectorNotice(title: "Remote Repository Unavailable", error: error)
            } else { Text("Loading from GitHub or GitLab…").font(.callout).foregroundStyle(Color.textSecondary) }
        }
    }
}
