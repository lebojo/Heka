import Foundation

struct AppUpdateGitHubFeed: AppUpdateFeed {
    enum FeedError: LocalizedError {
        case unexpectedStatus(Int)

        var errorDescription: String? {
            switch self {
            case .unexpectedStatus(let status): String(localized: "GitHub answered with status \(status).")
            }
        }
    }

    private let endpoint = URL(string: "https://api.github.com/repos/lebojo/Heka/releases/latest")!

    func latestRelease() async throws -> AppUpdateRelease {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw FeedError.unexpectedStatus(status) }
        return try JSONDecoder().decode(AppUpdateRelease.self, from: data)
    }
}
