import SwiftUI

struct GitChangeRow: View {
    @Environment(InspectorPreviews.self) private var previews

    let change: GitChange
    let root: String
    let scope: GitChangeScope
    let source: any InspectorSource

    private var kind: GitChangeKind { scope.kind(of: change) }

    var body: some View {
        HStack(spacing: Spacing.s) {
            Button {
                previews.diff(change, in: scope, at: root)
            } label: {
                HStack(spacing: Spacing.s) {
                    Label(change.name, systemImage: "doc").lineLimit(1).truncationMode(.middle)
                        .padding(.trailing, Spacing.s + Spacing.xs).frame(maxWidth: .infinity, alignment: .leading)
                    Text(kind.letter).font(.captionMono).foregroundStyle(kind.color)
                        .frame(width: Dimension.Inspector.statusColumnWidth).accessibilityLabel(Text(kind.title))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Show diff for \(change.path)")
            .paneDragSource(scope.paneTarget(for: change))
            if let target = scope.paneTarget(for: change) {
                OpenInSplitButton(target: target).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            if source.canWriteRepository, let action = scope.action(for: change) {
                GitActionButton(action: action, root: root, source: source)
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .accessibilityLabel(Text(action.accessibilityLabel(for: change.name)))
            }
        }
        .font(.callout)
    }
}
