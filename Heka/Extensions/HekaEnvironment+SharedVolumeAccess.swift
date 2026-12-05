import Foundation

extension HekaEnvironment {
    func effectiveAccess(_ choice: SharedVolumeAccess?) -> SharedVolumeAccess? {
        isMain && choice != nil ? .readWrite : choice
    }
}
