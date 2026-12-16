import Observation
import PDFKit

@MainActor @Observable final class RichPDFNavigator {
    enum Status {
        case loading
        case ready
        case locked
        case failed
    }

    private(set) var status = Status.loading
    private(set) var page = 1
    private(set) var count = 0

    @ObservationIgnored let view = PDFView()

    var canGoBack: Bool { view.canGoToPreviousPage }
    var canGoForward: Bool { view.canGoToNextPage }

    init() {
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
    }

    func load(_ url: URL) async {
        status = .loading
        guard let document = await Self.document(at: url) else { return status = .failed }
        guard !Task.isCancelled else { return }
        guard !document.isLocked else { return status = .locked }
        view.document = document
        count = document.pageCount
        status = count > 0 ? .ready : .failed
        updatePage()
    }

    func previous() {
        view.goToPreviousPage(nil)
        updatePage()
    }

    func next() {
        view.goToNextPage(nil)
        updatePage()
    }

    func updatePage() {
        page = view.currentPage.flatMap { view.document?.index(for: $0) }.map { $0 + 1 } ?? 1
    }

    func release() {
        view.document = nil
        count = 0
    }

    @concurrent private static func document(at url: URL) async -> sending PDFDocument? {
        PDFDocument(url: url)
    }
}
