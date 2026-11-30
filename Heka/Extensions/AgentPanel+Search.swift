import Foundation

extension AgentPanel {
    func sections(matching query: String) -> [Section] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return sections }
        return sections.compactMap { section in
            var section = section
            section.items = section.items.filter { $0.matches(query) }
            return section.items.isEmpty ? nil : section
        }
    }
}

extension AgentPanel.Item {
    var isToggle: Bool { state == .on || state == .off }
    var isTappable: Bool { primaryAction != nil && !isToggle }

    func matches(_ query: String) -> Bool {
        ([title, subtitle ?? ""] + badges).contains { $0.localizedStandardContains(query) }
    }
}
