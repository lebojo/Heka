import SwiftUI
import Textual

struct MarkdownImageLoader: AttachmentLoader {
    static let maximumPixelSize = 1_600
    nonisolated(unsafe) private static let cache: NSCache<NSString, MarkdownCachedImage> = {
        let cache = NSCache<NSString, MarkdownCachedImage>()
        cache.totalCostLimit = 96 * 1_048_576
        return cache
    }()

    let scope: MarkdownImageScope?
    let loadsRemote: Bool

    func attachment(for url: URL, text: String, environment: ColorEnvironmentValues) async throws -> AnyAttachment {
        guard let scope else { throw URLError(.cancelled) }
        switch scope.target(for: url) {
        case .local(let file):
            let stamp = await RichPreviewService.stamp(of: file)
            let key = "\(file.path)|\(stamp?.byteCount ?? -1)|\(stamp?.modified?.timeIntervalSince1970 ?? 0)"
            return await image(key: key, from: { try await RichPreviewService.imageInfo(file) }, alt: text)
        case .remote(let address) where loadsRemote:
            return await image(key: address.absoluteString, from: { try await RichPreviewService.download(address) }, alt: text)
        case .remote: return placeholder(text, reason: String(localized: "Remote image not loaded"))
        case .outside: return placeholder(text, reason: String(localized: "Image outside this folder"))
        case .unsupported: return placeholder(text, reason: String(localized: "Unsupported image address"))
        }
    }

    private func image(key: String, from load: () async throws -> PreviewImageInfo, alt: String) async -> AnyAttachment {
        if let cached = Self.cache.object(forKey: key as NSString) {
            return AnyAttachment(MarkdownImageAttachment(image: cached.image, alt: alt) as any Textual.Attachment)
        }
        do {
            let info = try await load()
            let image = try await RichPreviewService.decode(info.source, maxPixelSize: Self.maximumPixelSize)
            Self.cache.setObject(MarkdownCachedImage(image), forKey: key as NSString, cost: image.bytesPerRow * image.height)
            return AnyAttachment(MarkdownImageAttachment(image: image, alt: alt) as any Textual.Attachment)
        } catch is CancellationError {
            return placeholder(alt, reason: String(localized: "Image not loaded"))
        } catch {
            return placeholder(alt, reason: error.localizedDescription)
        }
    }

    private func placeholder(_ alt: String, reason: String) -> AnyAttachment {
        AnyAttachment(MarkdownImagePlaceholder(alt: alt, reason: reason) as any Textual.Attachment)
    }
}

final class MarkdownCachedImage: Sendable {
    let image: CGImage

    init(_ image: CGImage) { self.image = image }
}

struct MarkdownImageAttachment: Attachment {
    private let id = UUID()

    let image: CGImage
    let alt: String

    var description: String { alt }

    var body: some View {
        Image(decorative: image, scale: 1).resizable().interpolation(.high).accessibilityLabel(alt)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, in environment: TextEnvironmentValues) -> CGSize {
        let size = CGSize(width: image.width, height: image.height)
        let width = min(proposal.width ?? size.width, size.width)
        return CGSize(width: width, height: width * size.height / size.width)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct MarkdownImagePlaceholder: Attachment {
    let alt: String
    let reason: String

    var description: String { alt }

    var body: some View {
        Label(alt.isEmpty ? reason : "\(alt) · \(reason)", systemImage: "photo")
            .font(.caption)
            .foregroundStyle(Color.textSecondary)
            .padding(Spacing.s)
            .background(Color.fill.opacity(0.4), in: RoundedRectangle(cornerRadius: Radius.s))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, in environment: TextEnvironmentValues) -> CGSize {
        CGSize(width: min(proposal.width ?? 320, 320), height: 32)
    }
}
