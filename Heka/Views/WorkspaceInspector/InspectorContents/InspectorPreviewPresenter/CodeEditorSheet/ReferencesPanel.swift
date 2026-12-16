#if os(macOS)
import SwiftUI

struct ReferencesPanel: View {
    let title: LocalizedStringKey
    let rows: [ReferenceRow]
    let omitted: Int
    let select: (ReferenceRow) -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Close References", systemImage: "xmark", action: close).labelStyle(.iconOnly).buttonStyle(.plain)
            }
            .padding(.horizontal).padding(.vertical, Spacing.s)
            Divider()
            List(rows) { row in
                Button { select(row) } label: {
                    HStack(spacing: Spacing.m) {
                        Text("\(row.displayPath):\(row.line)").font(.callout).foregroundStyle(Color.textSecondary).lineLimit(1).truncationMode(.head)
                        Text(row.snippet).font(.code).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            if omitted > 0 {
                Text("\(omitted) more results aren’t shown.").font(.caption).foregroundStyle(Color.textSecondary).padding(Spacing.s)
            }
        }
        .frame(height: 200)
    }
}
#endif
