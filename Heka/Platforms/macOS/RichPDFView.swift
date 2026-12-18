import PDFKit
import SwiftUI

struct RichPDFView: NSViewRepresentable {
    let navigator: RichPDFNavigator

    func makeNSView(context: Context) -> PDFView { navigator.view }

    func updateNSView(_ view: PDFView, context: Context) {}

    static func dismantleNSView(_ view: PDFView, coordinator: ()) {
        view.document = nil
    }
}
