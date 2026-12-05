import Foundation

extension SharedVolume {
    func accessSummary(in environments: [HekaEnvironment]) -> String {
        let entries = environments.compactMap { environment -> String? in
            guard let access = access[environment.id] else { return nil }
            guard !environment.isMain, access.isReadOnly else { return environment.name }
            return String(localized: "\(environment.name) (read only)")
        }
        return entries.isEmpty ? String(localized: "No access") : entries.formatted(.list(type: .and, width: .narrow))
    }
}
