import SwiftUI

struct RichImageContent: View {
    @Environment(\.displayScale) private var displayScale

    let info: PreviewImageInfo
    let image: CGImage?
    let size: CGSize

    private var animatedFile: URL? {
        #if os(macOS)
        guard info.isAnimated, case .file(let url) = info.source else { return nil }
        return url
        #else
        return nil
        #endif
    }

    var body: some View {
        Group {
            if let animatedFile {
                #if os(macOS)
                RichAnimatedImage(url: animatedFile)
                #endif
            } else if let image {
                Image(decorative: image, scale: displayScale).resizable().interpolation(.high)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}
