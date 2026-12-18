import Foundation
import ImageIO
import UniformTypeIdentifiers

enum RichPreviewService {
    static let downloadLimit = 8 * 1_048_576
    private static let animatedTypes: Set<String> = ["com.compuserve.gif", "public.png", "org.webmproject.webp", "public.heics"]
    private static let downloads: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }()

    static func kind(forPathExtension pathExtension: String) -> RichPreviewKind? {
        UTType(filenameExtension: pathExtension).flatMap { RichPreviewKind(type: $0, looksLikeText: false) }
    }

    @concurrent static func preview(of url: URL) async throws -> RichFilePreview? {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey, .fileSizeKey, .contentModificationDateKey])
        guard values.isRegularFile == true, let type = values.contentType, let kind = RichPreviewKind(type: type, looksLikeText: false) else { return nil }
        if kind.needsContentSniff, !type.conforms(to: .svg), RichPreviewKind.looksLikeText(try head(of: url)) { return nil }
        return RichFilePreview(url: url, kind: kind,
                               stamp: RichFilePreview.Stamp(byteCount: Int64(values.fileSize ?? 0), modified: values.contentModificationDate))
    }

    @concurrent static func stamp(of url: URL) async -> RichFilePreview.Stamp? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true else { return nil }
        return RichFilePreview.Stamp(byteCount: Int64(values.fileSize ?? 0), modified: values.contentModificationDate)
    }

    @concurrent static func imageInfo(_ url: URL) async throws -> PreviewImageInfo {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw RichPreviewError.notRegularFile }
        let size = Int64(values.fileSize ?? 0), limit = RichPreviewKind.image.byteLimit
        guard size <= limit else {
            throw RichPreviewError.tooLarge(size: size.formatted(.byteCount(style: .file)), limit: limit.formatted(.byteCount(style: .file)))
        }
        return try info(of: .file(url))
    }

    @concurrent static func decode(_ source: PreviewImageSource, maxPixelSize: Int) async throws -> CGImage {
        try thumbnail(of: source, maxPixelSize: maxPixelSize)
    }

    @concurrent static func download(_ url: URL) async throws -> PreviewImageInfo {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { throw URLError(.unsupportedURL) }
        guard !RemoteImageHost.isPrivate(url.host() ?? ""), !resolvesToPrivateAddress(url.host() ?? "") else { throw RichPreviewError.privateAddress }
        let (bytes, response) = try await downloads.bytes(from: url, delegate: PublicRedirects())
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else { throw URLError(.badServerResponse) }
        guard response.expectedContentLength <= Int64(downloadLimit) else { throw URLError(.dataLengthExceedsMaximum) }
        var data = [UInt8]()
        data.reserveCapacity(Int(min(max(response.expectedContentLength, 0), Int64(downloadLimit))))
        for try await byte in bytes {
            guard data.count < downloadLimit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try info(of: .data(Data(data)))
    }

    static func resolvesToPrivateAddress(_ host: String) -> Bool {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return false }
        defer { freeaddrinfo(first) }
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor {
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0,
               RemoteImageHost.isPrivate(String(cString: name)) { return true }
            cursor = entry.pointee.ai_next
        }
        return false
    }

    static func info(of source: PreviewImageSource) throws -> PreviewImageInfo {
        guard let imageSource = imageSource(for: source), CGImageSourceGetCount(imageSource) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw RichPreviewError.undecodable }
        let isRotated = (properties[kCGImagePropertyOrientation] as? Int).map { (5...8).contains($0) } ?? false
        let isAnimatedType = (CGImageSourceGetType(imageSource) as String?).map(animatedTypes.contains) ?? false
        let byteCount = source.byteCount
        let canAnimate = isAnimatedType && byteCount <= PreviewImageInfo.animationByteLimit
        return PreviewImageInfo(source: source, pixelWidth: isRotated ? height : width, pixelHeight: isRotated ? width : height,
                                frameCount: canAnimate ? CGImageSourceGetCount(imageSource) : 1)
    }

    static func thumbnail(of source: PreviewImageSource, maxPixelSize: Int) throws -> CGImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: min(max(1, maxPixelSize), PreviewImageInfo.maximumDecodedDimension)]
        guard let imageSource = imageSource(for: source),
              let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else { throw RichPreviewError.undecodable }
        return image
    }

    private static func imageSource(for source: PreviewImageSource) -> CGImageSource? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        switch source {
        case .file(let url): return CGImageSourceCreateWithURL(url as CFURL, options)
        case .data(let data): return CGImageSourceCreateWithData(data as CFData, options)
        }
    }

    private static func head(of url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: RichPreviewKind.sniffedLength) ?? Data()
    }
}

private final class PublicRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let isPublic = request.url?.host().map { !RemoteImageHost.isPrivate($0) && !RichPreviewService.resolvesToPrivateAddress($0) } ?? false
        completionHandler(isPublic ? request : nil)
    }
}
