import SwiftUI

struct InspectorTabPicker: View {
    @Binding var tab: InspectorTab

    var body: some View {
        Picker("Right Panel View", selection: $tab) {
            ForEach(InspectorTab.allCases) { item in
                Label(item.title, systemImage: item.symbol)
                    .labelStyle(.iconOnly)
                    .help(item.title)
                    .accessibilityLabel(item.title)
                    .tag(item)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}
