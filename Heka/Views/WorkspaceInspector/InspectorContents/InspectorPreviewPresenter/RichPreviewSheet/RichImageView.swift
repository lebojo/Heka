import SwiftUI

struct RichImageView: View {
    @Environment(\.displayScale) private var displayScale

    @State private var info: PreviewImageInfo?
    @State private var image: CGImage?
    @State private var failure: String?
    @State private var container = CGSize.zero
    @State private var pinchStart: CGFloat?

    @Binding var zoom: RichImageZoom
    @Binding var dimensions: String?

    let url: URL
    let revision: Int

    private var scale: CGFloat {
        guard let info else { return 1 }
        switch zoom {
        case .fit: return info.fitScale(in: container, displayScale: displayScale)
        case .scaled(let value): return value
        }
    }

    private var shownSize: CGSize {
        guard let info else { return .zero }
        let size = info.pointSize(scale: displayScale)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private var decoding: Decoding? {
        guard let info, container.width > 0 else { return nil }
        return Decoding(info: info, dimension: PreviewImageInfo.decodedDimension(for: Int(max(shownSize.width, shownSize.height) * displayScale)), revision: revision)
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = pinchStart ?? scale
                pinchStart = start
                zoom = .scaled(min(max(start * value.magnification, RichImageZoom.range.lowerBound), RichImageZoom.range.upperBound))
            }
            .onEnded { _ in pinchStart = nil }
    }

    var body: some View {
        Group {
            if let failure {
                ContentUnavailableView("Can’t Show This Image", systemImage: "photo.badge.exclamationmark", description: Text(failure))
            } else if let info {
                ScrollView([.horizontal, .vertical]) {
                    RichImageContent(info: info, image: image, size: shownSize)
                        .id(revision)
                        .frame(minWidth: container.width, minHeight: container.height)
                }
                .accessibilityLabel(Text(verbatim: "\(url.lastPathComponent), \(info.formattedDimensions)"))
                .accessibilityHint(Text("Double-click to switch between fit and actual size."))
                .overlay(alignment: .bottom) {
                    if info.isLargerThanDecodeLimit, let decoding, decoding.dimension >= PreviewImageInfo.maximumDecodedDimension {
                        Text("This image is \(info.formattedDimensions) pixels. Heka shows it downsampled to \(PreviewImageInfo.maximumDecodedDimension) pixels to stay light: Open it in its app to see every pixel.")
                            .font(.caption).padding(Spacing.s).background(.regularMaterial, in: .rect(cornerRadius: Radius.m)).padding(Spacing.m)
                    }
                }
                .onTapGesture(count: 2) { zoom = zoom == .fit ? .scaled(1) : .fit }
                .gesture(pinch)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .onGeometryChange(for: CGSize.self, of: \.size) { container = $0 }
        .task(id: revision) { await loadInfo() }
        .task(id: decoding) { await decode() }
    }

    private struct Decoding: Equatable {
        let info: PreviewImageInfo
        let dimension: Int
        let revision: Int
    }

    private func loadInfo() async {
        failure = nil
        do {
            let loaded = try await RichPreviewService.imageInfo(url)
            guard !Task.isCancelled else { return }
            info = loaded
            dimensions = loaded.formattedDimensions
        } catch is CancellationError {
            return
        } catch {
            failure = error.localizedDescription
            info = nil
            image = nil
            dimensions = nil
        }
    }

    private func decode() async {
        guard let decoding, !decoding.info.isAnimated else { return image = nil }
        do {
            let decoded = try await RichPreviewService.decode(decoding.info.source, maxPixelSize: decoding.dimension)
            guard !Task.isCancelled else { return }
            image = decoded
        } catch is CancellationError {
            return
        } catch {
            failure = error.localizedDescription
        }
    }
}
