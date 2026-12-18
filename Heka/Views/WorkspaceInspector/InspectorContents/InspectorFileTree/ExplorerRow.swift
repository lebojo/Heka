import QuickLook
import SwiftUI

struct ExplorerRow: View {
    @Environment(InspectorPreviews.self) private var previews

    @State private var expanded = false
    @State private var isHovering = false
    @State private var quickLook: URL?

    @FocusState private var isSplitFocused: Bool

    let entry: ExplorerEntry
    let refresh: Int
    let source: any InspectorSource

    var body: some View {
        Group {
            if entry.isDirectory {
                DisclosureGroup(isExpanded: $expanded) {
                    if expanded { ExplorerDirectory(url: entry.url, refresh: refresh, source: source) }
                } label: { Label(entry.name, systemImage: "folder").lineLimit(1).draggableFile(entry.url, isEnabled: source.canOpenLocalFiles) }
            } else {
                HStack(spacing: Spacing.s) {
                    Button { previews.open(entry.url) } label: {
                        Label(entry.name, systemImage: entry.isSymbolicLink ? "link" : "doc")
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).paneDragSource(.file(entry.url))
                    OpenInSplitButton(target: .file(entry.url))
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .focused($isSplitFocused).opacity(isHovering || isSplitFocused ? 1 : 0).allowsHitTesting(isHovering)
                }
            }
        }
        .font(.callout).help(entry.url.path)
        .quickLookPreview($quickLook)
        .onKeyPress(characters: ["y"], phases: .down) { press in
            guard press.modifiers == .command, !entry.isDirectory, source.canOpenLocalFiles else { return .ignored }
            quickLook = entry.url
            return .handled
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            if !entry.isDirectory { OpenInSplitButton(target: .file(entry.url)) }
            if source.canOpenLocalFiles {
                if !entry.isDirectory { Button("Quick Look") { quickLook = entry.url } }
                Button("Open with Default App") { source.openLocalFile(entry.url) }
                Button("Show in Finder") { source.revealLocalFile(entry.url) }
            }
        }
    }
}
