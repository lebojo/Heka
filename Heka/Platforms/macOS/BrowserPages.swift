import WebKit

@MainActor final class BrowserPages {
    static let shared = BrowserPages()
    static let hiddenLifetime: Duration = .seconds(60)

    private static let storeIdentifier = UUID(uuidString: "8E5B7C1A-4D52-4C0B-9A7E-2F6C1B3D5E90")!
    private static let dataStore = WKWebsiteDataStore(forIdentifier: storeIdentifier)

    private var pages: [UUID: BrowserPage] = [:]

    var liveCount: Int { pages.values.filter(\.isLive).count }

    func page(for paneID: UUID) -> BrowserPage {
        if let page = pages[paneID] { return page }
        let page = BrowserPage(paneID: paneID)
        pages[paneID] = page
        return page
    }

    func existing(_ paneID: UUID) -> BrowserPage? { pages[paneID] }

    func remove(_ paneID: UUID) {
        pages.removeValue(forKey: paneID)?.release()
    }

    func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = Self.dataStore
        return configuration
    }

    static func clearBrowsingData() async {
        await dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
}
