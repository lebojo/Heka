import Foundation

struct AppUpdateRelease: Codable, Equatable, Sendable {
    let tag: String
    let url: URL

    var name: String { AppUpdateVersion(tag)?.description ?? tag }

    private enum CodingKeys: String, CodingKey {
        case tag = "tag_name"
        case url = "html_url"
    }

    func isNewer(than currentVersion: String) -> Bool {
        guard let version = AppUpdateVersion(tag), let current = AppUpdateVersion(currentVersion) else { return false }
        return version > current
    }
}
