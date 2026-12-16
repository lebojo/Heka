import Foundation

enum TextFileSaveFailure {
    static func message(for error: any Error, file: String) -> String {
        switch category(of: error) {
        case .diskFull:
            String(localized: "There is no space left on the disk, so “\(file)” wasn’t changed. Free some space, then save again. Your edits are still here.")
        case .permission:
            String(localized: "Heka isn’t allowed to write “\(file)” (it is read-only or protected). Change its permissions in the Finder, then save again. Your edits are still here.")
        case .missing:
            String(localized: "“\(file)” was moved or deleted since you opened it. Copy your edits before closing, or recreate the file and save again.")
        case .other:
            String(localized: "Couldn’t save “\(file)”: \(error.localizedDescription) Your edits are still here: try again, or copy them before closing.")
        }
    }

    enum Category: Equatable {
        case diskFull, permission, missing, other
    }

    static func category(of error: any Error) -> Category {
        let nsError = error as NSError
        let posix = nsError.domain == NSPOSIXErrorDomain ? nsError.code : (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap { $0.domain == NSPOSIXErrorDomain ? $0.code : nil }
        switch (nsError.domain == NSCocoaErrorDomain ? CocoaError.Code(rawValue: nsError.code) : nil, posix) {
        case (.fileWriteOutOfSpace?, _), (_, Int(ENOSPC)?), (_, Int(EDQUOT)?): return .diskFull
        case (.fileWriteNoPermission?, _), (.fileWriteVolumeReadOnly?, _), (_, Int(EACCES)?), (_, Int(EPERM)?), (_, Int(EROFS)?): return .permission
        case (.fileNoSuchFile?, _), (.fileReadNoSuchFile?, _), (_, Int(ENOENT)?): return .missing
        default: return .other
        }
    }
}
