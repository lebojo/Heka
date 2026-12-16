#if os(macOS)
import SwiftUI

struct GoToLinePopover: View {
    @Environment(\.dismiss) private var dismiss

    @State private var number = ""
    @State private var isInvalid = false

    @FocusState private var isFocused: Bool

    let buffer: EditorBuffer

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            TextField("Line number", text: $number)
                .focused($isFocused)
                .onSubmit(go)
                .frame(width: 140)
            if isInvalid {
                Text("Enter a line between 1 and \(buffer.lineCount).").font(.caption).foregroundStyle(Color.danger)
            }
        }
        .padding()
        .onAppear { isFocused = true }
    }

    private func go() {
        guard let line = Int(number.trimmingCharacters(in: .whitespaces)), buffer.goToLine(line) else {
            isInvalid = true
            return
        }
        dismiss()
    }
}
#endif
