import SwiftUI

struct RemoteChecks: View {
    let model: InspectorStore
    let local: LocalGitSnapshot
    let source: any InspectorSource

    private var headSHA: String? { local.headSHA }

    var body: some View {
        RemoteSummary(model: model)
            #if os(macOS)
            .modifier(CheckFixPresenter(model: model, source: source))
            #endif
        if let remote = model.remote {
            if let pr = remote.changeRequest, remote.reviewThreads != nil || remote.reviewsError != nil, let review = model.review {
                Divider()
                ReviewThreadList(hosting: remote.hosting, threads: remote.reviewThreads ?? [], error: remote.reviewsError,
                                 root: local.root, bases: local.reviewBases(for: pr), review: review, source: source)
                if let notice = remote.omittedReviewThreadsNotice {
                    Text(notice).font(.caption).foregroundStyle(Color.textSecondary)
                }
            }
            if let pr = remote.changeRequest, let checks = pr.statusCheckRollup, !checks.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(remote.hosting.changeRequestChecksTitle).font(.sectionTitle)
                    if pr.headRefOid != headSHA {
                        Label { Text(remote.hosting.remoteCommitNotice) } icon: { Image(systemName: "info.circle") }
                            .font(.caption).foregroundStyle(Color.textSecondary)
                    }
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        ForEach(checks) { check in
                            HStack(spacing: Spacing.s) {
                                CheckRow(title: check.title, result: check.result, url: check.url, duration: check.duration)
                                #if os(macOS)
                                CheckFixButton(check: FailedCheck(check, commit: pr.headRefOid, in: remote), remote: remote, root: local.root, source: source)
                                #endif
                            }
                        }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(remote.hosting.runsTitle).font(.sectionTitle)
                if let headSHA { Text(String(headSHA.prefix(8))).font(.captionMono).foregroundStyle(Color.textSecondary) }
                if let error = remote.checksError {
                    InspectorNotice(title: remote.hosting.runsUnavailableTitle, error: error)
                } else if remote.runs.isEmpty {
                    Text(headSHA == nil ? "No commits in this repository." : remote.hosting.noRunsMessage)
                        .font(.callout).foregroundStyle(Color.textSecondary)
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    ForEach(remote.runs) { run in
                        HStack(spacing: Spacing.s) {
                            CheckRow(title: run.workflowName.isEmpty ? run.displayTitle : run.workflowName, result: run.result, url: run.url,
                                     duration: run.duration)
                            #if os(macOS)
                            CheckFixButton(check: FailedCheck(run, in: remote), remote: remote, root: local.root, source: source)
                            #endif
                        }
                    }
                }
            }
        }
    }
}
