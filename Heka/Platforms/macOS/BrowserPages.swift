import WebKit

@MainActor final class BrowserPages {
    static let shared = BrowserPages()
    static let hiddenLifetime: Duration = .seconds(60)

    private static let storeIdentifier = UUID(uuidString: "8E5B7C1A-4D52-4C0B-9A7E-2F6C1B3D5E90")!

    private var dataStore: WKWebsiteDataStore?
    private var pages: [UUID: BrowserPage] = [:]

    func page(for paneID: UUID) -> BrowserPage {
        if let page = pages[paneID] { return page }
        let page = BrowserPage(paneID: paneID)
        pages[paneID] = page
        return page
    }

    func existing(_ paneID: UUID) -> BrowserPage? { pages[paneID] }

    func remove(_ paneID: UUID) {
        pages.removeValue(forKey: paneID)?.release()
        trimIfIdle()
    }

    func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        let store = dataStore ?? WKWebsiteDataStore(forIdentifier: Self.storeIdentifier)
        dataStore = store
        configuration.websiteDataStore = store
        return configuration
    }

    func trimIfIdle() {
        if !pages.values.contains(where: \.isLive) { dataStore = nil }
    }

    func clearBrowsingData() async {
        let store = dataStore ?? WKWebsiteDataStore(forIdentifier: Self.storeIdentifier)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        trimIfIdle()
    }
}
