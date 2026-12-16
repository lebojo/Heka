import CoreGraphics
import Foundation
import UniformTypeIdentifiers

enum RichPreviewKind: String, Codable, Sendable {
    case image
    case pdf
    case audio
    case video
    case document

    static let sniffedLength = 4_096

    init?(type: UTType, looksLikeText: Bool) {
        if type.conforms(to: .svg) { self = .document }
        else if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .pdf) { self = .pdf }
        else if looksLikeText || type.isDynamic || type.conforms(to: .text) { return nil }
        else if type.conforms(to: .audio) { self = .audio }
        else if type.conforms(to: .audiovisualContent) { self = .video }
        else if type.conforms(to: .content) { self = .document }
        else { return nil }
    }

    var needsContentSniff: Bool { self == .audio || self == .video || self == .document }

    static func looksLikeText(_ head: Data) -> Bool {
        guard !head.contains(0) else { return false }
        if String(data: head, encoding: .utf8) != nil { return true }
        return (1...3).contains { String(data: head.dropLast($0), encoding: .utf8) != nil }
    }

    var byteLimit: Int64 {
        switch self {
        case .image, .pdf, .document: 256 * 1_048_576
        case .audio, .video: 4_096 * 1_048_576
        }
    }

    var accessibilityName: String {
        switch self {
        case .image: String(localized: "Image")
        case .pdf: String(localized: "PDF document")
        case .audio: String(localized: "Audio")
        case .video: String(localized: "Video")
        case .document: String(localized: "Document")
        }
    }

    var symbol: String {
        switch self {
        case .image: "photo"
        case .pdf: "doc.richtext"
        case .audio: "waveform"
        case .video: "film"
        case .document: "doc.viewfinder"
        }
    }
}

struct RichFilePreview: Identifiable, Sendable {
    struct Stamp: Equatable, Sendable {
        let byteCount: Int64
        let modified: Date?
    }

    var id = UUID()
    let url: URL
    let kind: RichPreviewKind
    let stamp: Stamp

    var title: String { url.lastPathComponent }
}

extension RichPreviewKind {
    func accepts(byteCount: Int64) -> Bool { byteCount <= byteLimit }

    var formattedLimit: String { byteLimit.formatted(.byteCount(style: .file)) }
}

enum PreviewImageSource: Hashable, Sendable {
    case file(URL)
    case data(Data)

    var byteCount: Int {
        switch self {
        case .file(let url): (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        case .data(let data): data.count
        }
    }
}

enum RichImageZoom: Equatable, Sendable {
    static let range: ClosedRange<CGFloat> = 0.05...16

    case fit
    case scaled(CGFloat)
}

struct PreviewImageInfo: Hashable, Sendable {
    static let maximumDecodedDimension = 4_096
    static let animationPixelLimit = 4_000_000
    static let animationByteLimit = 32 * 1_048_576

    let source: PreviewImageSource
    let pixelWidth: Int
    let pixelHeight: Int
    let frameCount: Int

    var isLargerThanDecodeLimit: Bool { max(pixelWidth, pixelHeight) > Self.maximumDecodedDimension }
    var isAnimated: Bool { frameCount > 1 && pixelWidth * pixelHeight <= Self.animationPixelLimit }
    var formattedDimensions: String { "\(pixelWidth) × \(pixelHeight)" }

    func fitScale(in container: CGSize, displayScale: CGFloat) -> CGFloat {
        let size = pointSize(scale: displayScale)
        guard container.width > 0, container.height > 0 else { return 1 }
        return min(container.width / size.width, container.height / size.height, 1)
    }

    func pointSize(scale: CGFloat) -> CGSize {
        CGSize(width: CGFloat(pixelWidth) / scale, height: CGFloat(pixelHeight) / scale)
    }

    static func decodedDimension(for requested: Int) -> Int {
        var dimension = 256
        while dimension < requested && dimension < maximumDecodedDimension { dimension *= 2 }
        return dimension
    }
}

enum RichPreviewError: LocalizedError, Equatable {
    case notRegularFile
    case tooLarge(size: String, limit: String)
    case undecodable
    case missing
    case privateAddress

    var errorDescription: String? {
        switch self {
        case .notRegularFile: String(localized: "This file can’t be previewed. Use the Finder to open it.")
        case .tooLarge(let size, let limit): String(localized: "This file is \(size). Heka previews files of this kind up to \(limit).")
        case .undecodable: String(localized: "This file is damaged or in a format the system can’t decode.")
        case .missing: String(localized: "This file was moved or deleted.")
        case .privateAddress: String(localized: "Heka doesn’t load images from this computer or a private network address. Open the image in your browser instead.")
        }
    }
}

enum RemoteImageHost {
    static func isPrivate(_ host: String) -> Bool {
        let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        if name.isEmpty || name == "localhost" || name.hasSuffix(".localhost") || name.hasSuffix(".local") || name.hasSuffix(".internal") || !name.contains(".") && !name.contains(":") {
            return true
        }
        if name.contains(":") { return isPrivateIPv6(name) }
        let octets = name.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else { return false }
        return isPrivateIPv4(octets)
    }

    private static func isPrivateIPv4(_ octets: [Int]) -> Bool {
        switch (octets[0], octets[1]) {
        case (0, _), (10, _), (127, _), (169, 254), (192, 168): true
        case (172, 16...31), (100, 64...127): true
        default: false
        }
    }

    private static func isPrivateIPv6(_ name: String) -> Bool {
        if name == "::" || name == "::1" { return true }
        if name.hasPrefix("::ffff:") {
            let tail = name.dropFirst(7)
            let octets = tail.split(separator: ".").compactMap { Int($0) }
            return octets.count == 4 ? isPrivateIPv4(octets) : true
        }
        guard let first = name.split(separator: ":", omittingEmptySubsequences: false).first, let group = Int(first, radix: 16) else { return false }
        return group & 0xFE00 == 0xFC00 || group & 0xFFC0 == 0xFE80
    }
}
