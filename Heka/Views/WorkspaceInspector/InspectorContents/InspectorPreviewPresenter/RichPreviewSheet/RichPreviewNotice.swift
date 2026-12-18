import SwiftUI

struct RichPreviewNotice: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let symbol: String
    let url: URL?
    let source: any InspectorSource

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            if let url, source.canOpenLocalFiles {
                Button("Open in Default App") { source.openLocalFile(url) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
