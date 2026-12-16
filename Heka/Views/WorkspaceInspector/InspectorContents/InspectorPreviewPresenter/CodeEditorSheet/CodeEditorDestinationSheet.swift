#if os(macOS)
import SwiftUI

struct CodeEditorDestinationSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var preview: TextPreview?
    @State private var failure: String?

    let destination: EditorDestination
    let source: any InspectorSource

    var body: some View {
        Group {
            if let preview {
                CodeEditorSheet(preview: preview, source: source, location: (destination.line, destination.column), isReadOnly: destination.isReadOnly)
            } else {
                VStack(spacing: Spacing.l) {
                    if let failure {
                        Label("Couldn’t open \(destination.url.lastPathComponent)", systemImage: "exclamationmark.triangle").font(.headline)
                        Text(failure).foregroundStyle(Color.textSecondary).textSelection(.enabled)
                        Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                    } else {
                        ProgressView("Opening \(destination.url.lastPathComponent)…")
                    }
                }
                .padding(Spacing.xxl)
                .frame(minWidth: 360, minHeight: 160)
            }
        }
        .task {
            do {
                let content = try await source.editableTextContent(destination.url)
                preview = TextPreview(title: destination.url.lastPathComponent, content: content, url: destination.url)
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
#endif
