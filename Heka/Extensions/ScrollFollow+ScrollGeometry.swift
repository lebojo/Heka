import SwiftUI

extension ScrollFollow.Metrics {
    init(_ geometry: ScrollGeometry) {
        self.init(contentHeight: geometry.contentSize.height,
                  viewportHeight: geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom,
                  distanceFromTop: geometry.visibleRect.minY + geometry.contentInsets.top,
                  distanceFromBottom: geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY)
    }
}
