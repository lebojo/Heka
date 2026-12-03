import Foundation
import Observation

@MainActor @Observable final class AppUpdates {
    private enum Key {
        static let lastCheck = "updates.lastCheck"
        static let latestRelease = "updates.latestRelease"
        static let notifiedTag = "updates.notifiedTag"
    }

    static let checkInterval: TimeInterval = 24 * 60 * 60
    static let pollInterval: Duration = .seconds(60 * 60)

    static var bundleVersion: String {
        releaseVersion(in: Bundle.main.infoDictionary ?? [:])
    }

    static func releaseVersion(in info: [String: Any]) -> String {
        if let tag = info["HekaReleaseTag"] as? String, let version = AppUpdateVersion(tag) { return version.description }
        return info["CFBundleShortVersionString"] as? String ?? ""
    }

    let currentVersion: String
    private(set) var latestRelease: AppUpdateRelease?
    private(set) var isChecking = false

    var availableUpdate: AppUpdateRelease? {
        latestRelease.flatMap { $0.isNewer(than: currentVersion) ? $0 : nil }
    }

    var isCheckDue: Bool {
        guard let lastCheck = defaults.object(forKey: Key.lastCheck) as? Date else { return true }
        let elapsed = now().timeIntervalSince(lastCheck)
        return elapsed >= Self.checkInterval || elapsed < 0
    }

    @ObservationIgnored private let feed: any AppUpdateFeed
    @ObservationIgnored private let notifier: any AppUpdateNotifying
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var monitoring: Task<Void, Never>?

    init(currentVersion: String = AppUpdates.bundleVersion, feed: any AppUpdateFeed, notifier: any AppUpdateNotifying,
         defaults: UserDefaults = .standard, now: @escaping @MainActor () -> Date = Date.init) {
        self.currentVersion = currentVersion
        self.feed = feed
        self.notifier = notifier
        self.defaults = defaults
        self.now = now
        latestRelease = defaults.data(forKey: Key.latestRelease).flatMap { try? JSONDecoder().decode(AppUpdateRelease.self, from: $0) }
    }

    func startMonitoring() {
        guard monitoring == nil else { return }
        monitoring = Task {
            while !Task.isCancelled {
                await checkIfDue()
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    func checkIfDue() async {
        guard isCheckDue, !isChecking, case .available(let release) = await check() else { return }
        guard defaults.string(forKey: Key.notifiedTag) != release.tag,
              await notifier.notify(release, currentVersion: currentVersion) else { return }
        defaults.set(release.tag, forKey: Key.notifiedTag)
    }

    func checkNow() async -> AppUpdateCheck {
        let result = await check()
        if case .available(let release) = result { defaults.set(release.tag, forKey: Key.notifiedTag) }
        return result
    }

    private func check() async -> AppUpdateCheck {
        isChecking = true
        defer { isChecking = false }
        do {
            let release = try await feed.latestRelease()
            remember(release)
            return release.isNewer(than: currentVersion) ? .available(release) : .upToDate
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func remember(_ release: AppUpdateRelease) {
        latestRelease = release
        defaults.set(now(), forKey: Key.lastCheck)
        if let data = try? JSONEncoder().encode(release) { defaults.set(data, forKey: Key.latestRelease) }
    }
}
