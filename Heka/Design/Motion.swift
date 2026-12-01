import SwiftUI

enum Motion {
    static let standard = Animation.snappy(duration: 0.2)
    static let breathing = Animation.easeInOut(duration: 1.2)
    static let previewRefreshDelay = Duration.milliseconds(250)
    static let copyFeedback = Duration.milliseconds(1500)
    static let selectionLayoutRefresh = Duration.milliseconds(150)
}
