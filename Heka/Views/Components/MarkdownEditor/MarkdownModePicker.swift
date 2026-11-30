import SwiftUI

struct MarkdownModePicker: View {
    @Binding var mode: MarkdownEditorMode

    var body: some View {
        Picker("Markdown Mode", selection: $mode) {
            ForEach(MarkdownEditorMode.allCases) { item in
                Label(item.title, systemImage: item.symbol).help(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}
