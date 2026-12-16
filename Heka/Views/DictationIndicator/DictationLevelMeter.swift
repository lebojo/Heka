import SwiftUI

struct DictationLevelMeter: View {
    @Environment(DictationController.self) private var dictation

    var body: some View {
        ProgressView(value: Double(dictation.level))
            .progressViewStyle(.linear)
            .tint(Color.danger)
            .accessibilityLabel("Input level")
    }
}
