import SwiftUI

struct UnsupportedPaneView: View {
    let pane: UnsupportedPane

    var body: some View {
        ContentUnavailableView("This pane type needs a newer version of Heka", systemImage: "questionmark.square.dashed",
                               description: Text("This “\(pane.kind)” pane was created by a newer version of Heka. It stays in your layout until you close it."))
    }
}
