import Foundation

struct EnvironmentVariableDraft: Identifiable, Equatable, Sendable {
    let id = UUID()
    var name = ""
    var value = ""

    var isBlank: Bool { name.isEmpty && value.isEmpty }

    var isValid: Bool { isBlank || ContainerArguments.isValidVariableName(name) && !value.contains("\0") }

    static func drafts(from variables: [String: String]) -> [EnvironmentVariableDraft] {
        variables.sorted { $0.key < $1.key }.map { EnvironmentVariableDraft(name: $0.key, value: $0.value) }
    }

    static func variables(from drafts: [EnvironmentVariableDraft]) -> [String: String] {
        Dictionary(drafts.filter { !$0.isBlank }.map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last })
    }

    static func hasDuplicateNames(_ drafts: [EnvironmentVariableDraft]) -> Bool {
        let names = drafts.filter { !$0.isBlank }.map(\.name)
        return Set(names).count != names.count
    }
}
