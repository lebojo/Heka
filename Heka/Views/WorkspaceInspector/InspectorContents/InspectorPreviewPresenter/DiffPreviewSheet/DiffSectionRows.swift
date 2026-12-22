import SwiftUI

struct DiffSectionRows: View {
    let section: GitDiffSection
    let layout: DiffLayout
    let digits: Int
    let highlightsChanges: Bool
    let focus: Int?
    let site: DiffNoteSite?

    var body: some View {
        switch layout {
        case .unified:
            ForEach(section.lines, id: \.[in: section.kind]) { line in
                UnifiedDiffRow(line: line, changedRanges: highlightsChanges ? section.changedRanges(of: line) : [], digits: digits,
                               section: section, site: site)
                    .modifier(DiffFocusHighlight(isActive: focus == line.id))
            }
        case .split:
            ForEach(section.rows, id: \.[in: section.kind]) { row in
                SplitDiffRow(row: row, changes: highlightsChanges ? section.changes(in: row) : nil, digits: digits,
                             section: section, site: site)
                    .modifier(DiffFocusHighlight(isActive: focus == row.id))
            }
        }
    }
}
