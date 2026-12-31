#if os(macOS)
import SwiftUI

struct SidebarSearchButton: View {
    @Binding var isSearching: Bool

    var body: some View {
        Button { isSearching.toggle() } label: {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(isSearching ? Color.accentColor : Color.primary)
                .frame(width: IconSize.l, height: IconSize.l)
        }
        .buttonStyle(.borderless)
        .help(Text("Filter Sidebar (\(ShortcutAction.filterSidebar.symbols))"))
        .accessibilityLabel("Filter Sidebar")
        .accessibilityAddTraits(isSearching ? .isSelected : [])
    }
}
#endif
