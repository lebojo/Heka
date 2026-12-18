import SwiftUI

struct UnifiedDiffRow: View {
    let line: GitDiffLine
    let changedRanges: [Range<Int>]
    let digits: Int
    let section: GitDiffSection
    let site: DiffNoteSite?

    var body: some View {
        VStack(spacing: 0) {
            if line.kind.isBanner {
                DiffBanner(line: line)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    DiffLineNumber(number: line.oldNumber, digits: digits)
                    DiffLineNumber(number: line.newNumber, digits: digits)
                    DiffCode(line: line, changedRanges: changedRanges)
                }
                .background(line.kind.background)
                #if os(macOS)
                .modifier(DiffNoteGutter(site: site, section: section, line: line))
                #endif
            }
            #if os(macOS)
            if let site, let anchor = site.anchor(for: line) {
                DiffNoteThread(site: site, anchors: [anchor])
            }
            #endif
        }
    }
}
