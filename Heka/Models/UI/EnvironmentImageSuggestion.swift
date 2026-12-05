import Foundation

enum EnvironmentImageSuggestion: String, CaseIterable, Identifiable, Sendable {
    case debian = "docker.io/library/debian:bookworm-slim"
    case ubuntu = "docker.io/library/ubuntu:24.04"
    case alpine = "docker.io/library/alpine:3.20"

    var id: Self { self }
    var reference: String { rawValue }

    var title: String {
        switch self {
        case .debian: String(localized: "Debian 12 (slim)")
        case .ubuntu: String(localized: "Ubuntu 24.04 LTS")
        case .alpine: String(localized: "Alpine Linux 3.20")
        }
    }
}
