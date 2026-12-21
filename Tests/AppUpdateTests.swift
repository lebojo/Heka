import Foundation

enum AppUpdateTests {
    private struct FeedFailure: LocalizedError {
        var errorDescription: String? { "offline" }
    }

    private actor FakeFeed: AppUpdateFeed {
        var release: AppUpdateRelease?
        var requests = 0

        func publish(_ release: AppUpdateRelease?) { self.release = release }

        func latestRelease() async throws -> AppUpdateRelease {
            requests += 1
            guard let release else { throw FeedFailure() }
            return release
        }
    }

    @MainActor private final class FakeNotifier: AppUpdateNotifying {
        var isAllowed = true
        var posted: [String] = []

        func notify(_ release: AppUpdateRelease, currentVersion: String) async -> Bool {
            guard isAllowed else { return false }
            posted.append(release.tag)
            return true
        }
    }

    @MainActor private final class Clock {
        var date = Date(timeIntervalSince1970: 1_800_000_000)

        func advance(hours: Double) { date += hours * 60 * 60 }
    }

    @MainActor static func run() async throws {
        try versionTests()
        try releaseTests()
        try bundleVersionTests()
        try await storeTests()
        try await agentTests()
    }

    @MainActor private static func agentTests() async throws {
        try CoreTests.require(ConversationAgent.allCases.map(\.updateCommand)
                                == [["claude", "update"], ["codex", "update"], ["copilot", "update"], ["opencode", "upgrade"]],
                              "Each agent updates with its own updater")
        try CoreTests.require(ConversationAgent.isUpdating(["claude", "update"]) && ConversationAgent.isUpdating(["node", "/bin/copilot", "update"])
                                && !ConversationAgent.isUpdating(["claude"]) && !ConversationAgent.isUpdating(["claude", "--resume", "id"])
                                && !ConversationAgent.isUpdating(["claude", "--", "update"]) && !ConversationAgent.isUpdating(["copilot", "-i", "upgrade"]),
                              "A running updater isn't an agent session")
        let suite = "heka-agent-updates-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = Clock()
        let updates = AppUpdateAgents(defaults: defaults, fetch: { _ in Data(#"{"version":"2.1.354"}"#.utf8) }, now: { clock.date })
        await updates.checkIfDue(.claude)
        try CoreTests.require(updates.availableVersion(of: .claude, installed: "2.1.332") == "2.1.354"
                                && updates.availableVersion(of: .claude, installed: "2.1.354") == nil
                                && updates.availableVersion(of: .claude, installed: nil) == nil
                                && updates.availableVersion(of: .codex, installed: "0.1.0") == nil,
                              "Only an older, known agent version has an update")
        let offline = AppUpdateAgents(defaults: defaults, fetch: { _ in throw FeedFailure() }, now: { clock.date })
        clock.advance(hours: 25)
        await offline.checkIfDue(.claude)
        try CoreTests.require(offline.availableVersion(of: .claude, installed: "2.1.332") == "2.1.354",
                              "A failed check keeps the last known version")
        offline.dismiss(.claude, version: "2.1.354")
        try CoreTests.require(AppUpdateAgents(defaults: defaults).availableVersion(of: .claude, installed: "2.1.332") == nil,
                              "A dismissed version stays dismissed")
        print("PASS agent update notices")
    }

    private static func release(_ tag: String) -> AppUpdateRelease {
        AppUpdateRelease(tag: tag, url: URL(string: "https://github.com/lebojo/Heka/releases/tag/\(tag)")!)
    }

    private static func version(_ text: String) -> AppUpdateVersion { AppUpdateVersion(text)! }

    private static func versionTests() throws {
        try CoreTests.require(version("0.13.1") > version("0.13.0") && version("0.10.0") > version("0.9.9")
                                && version("1.0") > version("0.99.99"),
                              "Versions compare numerically, component by component")
        try CoreTests.require(version("v0.13.1") == version("0.13.1") && version("0.13") == version("0.13.0"),
                              "A v prefix and missing trailing zeros don't change a version")
        try CoreTests.require(version("0.14.0-beta.1") < version("0.14.0") && version("0.14.0-beta.2") < version("0.14.0-beta.10")
                                && version("0.14.0-beta.1") > version("0.13.1"),
                              "A pre-release comes before its release and after the previous one")
        try CoreTests.require(AppUpdateVersion("") == nil && AppUpdateVersion("abc") == nil && AppUpdateVersion("1..2") == nil
                                && AppUpdateVersion("v") == nil,
                              "Text that isn't a version is refused")
        try CoreTests.require(version("v0.13.1").description == "0.13.1" && version("0.14.0-beta.1").description == "0.14.0-beta.1",
                              "A version prints without its v prefix")
        print("PASS update version comparison")
    }

    private static func releaseTests() throws {
        let json = #"{"tag_name":"v0.13.1","html_url":"https://github.com/lebojo/Heka/releases/tag/v0.13.1","prerelease":false,"assets":[]}"#
        let decoded = try JSONDecoder().decode(AppUpdateRelease.self, from: Data(json.utf8))
        try CoreTests.require(decoded.tag == "v0.13.1" && decoded.name == "0.13.1"
                                && decoded.url.absoluteString == "https://github.com/lebojo/Heka/releases/tag/v0.13.1",
                              "A GitHub release decodes its tag and page")
        try CoreTests.require(decoded.isNewer(than: "0.13.0") && !decoded.isNewer(than: "0.13.1") && !decoded.isNewer(than: "0.14.0")
                                && !decoded.isNewer(than: ""),
                              "A release is an update only for an older, known version")
        print("PASS GitHub release decoding")
    }

    @MainActor private static func bundleVersionTests() throws {
        try CoreTests.require(AppUpdates.releaseVersion(in: ["HekaReleaseTag": "0.14.0-beta.1", "CFBundleShortVersionString": "0.14.0"]) == "0.14.0-beta.1"
                                && AppUpdates.releaseVersion(in: ["HekaReleaseTag": "v0.14.0", "CFBundleShortVersionString": "0.14.0"]) == "0.14.0",
                              "A release build reports the full tag it was built from")
        try CoreTests.require(AppUpdates.releaseVersion(in: ["HekaReleaseTag": "", "CFBundleShortVersionString": "0.14.0"]) == "0.14.0"
                                && AppUpdates.releaseVersion(in: ["HekaReleaseTag": "$(HEKA_RELEASE_TAG)", "CFBundleShortVersionString": "0.14.0"]) == "0.14.0"
                                && AppUpdates.releaseVersion(in: ["CFBundleShortVersionString": "0.14.0"]) == "0.14.0"
                                && AppUpdates.releaseVersion(in: [:]) == "",
                              "A local build without a release tag falls back to its marketing version")
        let final = release("0.14.0")
        try CoreTests.require(final.isNewer(than: AppUpdates.releaseVersion(in: ["HekaReleaseTag": "0.14.0-beta.2", "CFBundleShortVersionString": "0.14.0"]))
                                && !release("0.13.1").isNewer(than: "0.14.0-beta.2") && !final.isNewer(than: "0.14.0"),
                              "A beta build is offered its final release, not an older one")
        print("PASS release tag in the bundle")
    }

    @MainActor private static func storeTests() async throws {
        let suite = "Heka.AppUpdateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = FakeFeed()
        let notifier = FakeNotifier()
        let clock = Clock()
        let store = AppUpdates(currentVersion: "0.13.0", feed: feed, notifier: notifier, defaults: defaults, now: { clock.date })

        try CoreTests.require(store.isCheckDue && store.availableUpdate == nil, "A first launch checks for updates and shows nothing yet")

        await feed.publish(release("0.13.0"))
        await store.checkIfDue()
        try CoreTests.require(notifier.posted.isEmpty && store.availableUpdate == nil && !store.isCheckDue,
                              "No notification is posted when the app is up to date")

        await feed.publish(release("0.13.1"))
        clock.advance(hours: 23)
        await store.checkIfDue()
        var requests = await feed.requests
        try CoreTests.require(requests == 1 && notifier.posted.isEmpty,
                              "Checks are rate-limited to once a day")

        clock.advance(hours: 1)
        await store.checkIfDue()
        requests = await feed.requests
        try CoreTests.require(requests == 2 && notifier.posted == ["0.13.1"] && store.availableUpdate == release("0.13.1"),
                              "A new release posts a notification and shows the Settings banner")

        clock.advance(hours: 24)
        await store.checkIfDue()
        requests = await feed.requests
        try CoreTests.require(requests == 3 && notifier.posted == ["0.13.1"],
                              "The same release is announced only once")

        let relaunched = AppUpdates(currentVersion: "0.13.0", feed: feed, notifier: notifier, defaults: defaults, now: { clock.date })
        try CoreTests.require(relaunched.availableUpdate == release("0.13.1") && !relaunched.isCheckDue,
                              "The known release and the last check survive a relaunch")
        let updated = AppUpdates(currentVersion: "0.13.1", feed: feed, notifier: notifier, defaults: defaults, now: { clock.date })
        try CoreTests.require(updated.availableUpdate == nil, "The banner disappears once the app is updated")

        await feed.publish(nil)
        clock.advance(hours: 24)
        await store.checkIfDue()
        try CoreTests.require(store.isCheckDue && store.availableUpdate == release("0.13.1"),
                              "A failed check keeps the known release and is retried")

        await feed.publish(release("0.13.2"))
        notifier.isAllowed = false
        await store.checkIfDue()
        try CoreTests.require(notifier.posted == ["0.13.1"] && store.availableUpdate == release("0.13.2"),
                              "Refused notifications still update the banner")
        notifier.isAllowed = true
        clock.advance(hours: 24)
        await store.checkIfDue()
        try CoreTests.require(notifier.posted == ["0.13.1", "0.13.2"], "A refused notification is posted at the next check")

        await feed.publish(release("0.13.3"))
        let manualCheck = await store.checkNow()
        try CoreTests.require(manualCheck == .available(release("0.13.3")),
                              "A manual check ignores the rate limit")
        clock.advance(hours: 24)
        await store.checkIfDue()
        try CoreTests.require(notifier.posted == ["0.13.1", "0.13.2"], "A release found by a manual check isn't notified again")

        await feed.publish(nil)
        guard case .failed(let reason) = await store.checkNow() else { throw WorkspaceError(message: "FAIL: an offline manual check fails") }
        try CoreTests.require(reason == "offline", "A failed manual check reports its reason")

        clock.advance(hours: -48)
        try CoreTests.require(store.isCheckDue, "A clock moved backwards doesn't block checks")

        await feed.publish(release("0.14.0"))
        let beta = AppUpdates(currentVersion: "0.14.0-beta.1", feed: feed, notifier: notifier, defaults: defaults, now: { clock.date })
        let betaCheck = await beta.checkNow()
        try CoreTests.require(betaCheck == .available(release("0.14.0")) && beta.availableUpdate == release("0.14.0"),
                              "A beta build finds the final release of its version")
        print("PASS automatic update checks")
    }
}
