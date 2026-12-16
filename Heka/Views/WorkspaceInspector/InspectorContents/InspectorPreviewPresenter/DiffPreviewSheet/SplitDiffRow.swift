import SwiftUI

struct SplitDiffRow: View {
    let row: GitDiffRow
    let changes: IntraLineDiff?
    let digits: Int
    let section: GitDiffSection
    let site: DiffNoteSite?

    private var anchors: [DiffNote.Anchor] {
        guard let site, case .pair(let old, let new) = row.content else { return [] }
        var result: [DiffNote.Anchor] = []
        for anchor in [old, new].compactMap({ $0 }).compactMap(site.anchor(for:)) where !result.contains(anchor) { result.append(anchor) }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            switch row.content {
            case .banner(let line):
                DiffBanner(line: line)
            case .pair(let old, let new):
                HStack(spacing: 0) {
                    SplitDiffSide(line: old, number: old?.oldNumber, changedRanges: changes?.old ?? [], digits: digits, section: section, site: site)
                    Divider()
                    SplitDiffSide(line: new, number: new?.newNumber, changedRanges: changes?.new ?? [], digits: digits, section: section, site: site)
                }.fixedSize(horizontal: false, vertical: true)
                #if os(macOS)
                if let site {
                    DiffNoteThread(site: site, anchors: anchors)
                }
                #endif
            }
        }
    }
}
