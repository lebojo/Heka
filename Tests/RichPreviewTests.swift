import Foundation
import ImageIO
import UniformTypeIdentifiers

@main enum RichPreviewTests {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw NSError(domain: "FAIL: " + message, code: 1) }
    }

    static func main() async throws {
        setbuf(stdout, nil)
        if CommandLine.arguments.count == 3 { return try await bench(mode: CommandLine.arguments[1], path: CommandLine.arguments[2]) }
        try classification()
        try routing()
        try remoteHosts()
        try resolvedHosts()
        try sizeCaps()
        try paths()
        try await images()
        try markdownScope()
        print("ALL PASS rich previews")
    }

    static func kind(_ identifier: String, text: Bool = false) -> RichPreviewKind? {
        UTType(identifier).flatMap { RichPreviewKind(type: $0, looksLikeText: text) }
    }

    static func remoteHosts() throws {
        for host in ["localhost", "127.0.0.1", "10.1.2.3", "192.168.0.9", "172.16.0.1", "172.31.255.1", "169.254.169.254", "0.0.0.0", "100.64.0.1", "[::1]", "::1", "fe80::1", "fd00::1",
                     "::ffff:127.0.0.1", "127.1", "0x7f.0.0.1", "0177.0.0.1", "0:0:0:0:0:0:0:1", "intranet", "printer.local", "api.internal", "", "64:ff9b::7f00:1", "2002:7f00:1::1", "198.18.0.1", "224.0.0.1"] {
            try require(RemoteImageHost.isPrivate(host), "\(host) is private")
        }
        for host in ["example.com", "8.8.8.8", "172.32.0.1", "100.128.0.1", "2606:4700::1111", "cdn.githubusercontent.com"] {
            try require(!RemoteImageHost.isPrivate(host), "\(host) is public")
        }
    }

    static func resolvedHosts() throws {
        try require(RichPreviewService.resolvesToPrivateAddress("localhost") && RichPreviewService.resolvesToPrivateAddress("127.0.0.1"), "A name that resolves to loopback is private")
        try require(!RichPreviewService.resolvesToPrivateAddress("no-such-host.invalid"), "An unresolvable name is left to fail on its own")
    }

    static func routing() throws {
        let table: [(markdown: Bool, rich: RichPreviewKind?, canEdit: Bool, route: FileOpenRoute, name: String)] = [
            (true, nil, true, .markdown, "Markdown stays in the Markdown editor"),
            (true, nil, false, .markdown, "Markdown on a read-only source"),
            (false, .image, true, .rich, "Image"), (false, .pdf, true, .rich, "PDF"), (false, .video, false, .rich, "Media"),
            (false, .document, true, .rich, "Quick Look document"),
            (false, nil, true, .editor, "Other UTF-8 text goes to the code editor"),
            (false, nil, false, .text, "Read-only source shows the text preview"),
        ]
        for row in table {
            try require(FileOpenRoute.decide(isMarkdown: row.markdown, rich: row.rich, canEdit: row.canEdit) == row.route, row.name)
        }
    }

    static func classification() throws {
        try require(kind("public.png") == .image && kind("public.jpeg") == .image && kind("com.compuserve.gif") == .image
                    && kind("public.heic") == .image && kind("com.microsoft.bmp") == .image && kind("public.tiff") == .image, "Images")
        try require(kind("org.webmproject.webp") == .image && kind("com.microsoft.ico") == .image, "WebP and ICO")
        try require(kind("com.adobe.pdf") == .pdf, "PDF")
        try require(kind("public.mp3") == .audio && kind("public.mpeg-4-audio") == .audio && kind("com.apple.m4a-audio") == .audio, "Audio")
        try require(kind("public.mpeg-4") == .video && kind("com.apple.quicktime-movie") == .video, "Video")
        try require(kind("public.svg-image") == .document, "SVG goes to Quick Look")
        try require(kind("org.openxmlformats.wordprocessingml.document") == .document && kind("com.apple.iwork.pages.pages") == .document,
                    "Office documents go to Quick Look")
        try require(kind("public.swift-source") == nil && kind("public.json") == nil && kind("public.plain-text") == nil
                    && kind("net.daringfireball.markdown") == nil && kind("public.xml") == nil, "Text types stay text")
        try require(kind("public.zip-archive") == nil && kind("public.data") == nil && kind("public.unix-executable") == nil, "Binary types are not previewed")
        try require(kind("public.mpeg-2-transport-stream") == .video, "A transport stream is video")
        try require(kind("public.mpeg-2-transport-stream", text: true) == nil, "A .ts file that holds text is TypeScript")
        try require(UTType(filenameExtension: "heka-unknown-ext").flatMap { RichPreviewKind(type: $0, looksLikeText: false) } == nil, "Unknown types are not previewed")
        try require(RichPreviewService.kind(forPathExtension: "PNG") == .image && RichPreviewService.kind(forPathExtension: "swift") == nil, "Extensions map through UTType")

        try require(RichPreviewKind.looksLikeText(Data("héllo\n".utf8)), "UTF-8 text")
        try require(RichPreviewKind.looksLikeText(Data("é".utf8).dropLast()), "A multibyte character cut by the sniff window is still text")
        try require(!RichPreviewKind.looksLikeText(Data([0x47, 0x40, 0x00, 0x10])), "A NUL byte means binary")
        try require(!RichPreviewKind.looksLikeText(Data([0xFF, 0xFE, 0xFD, 0xFC, 0xFB])), "Invalid UTF-8 is binary")
        print("PASS classification")
    }

    static func sizeCaps() throws {
        let megabyte: Int64 = 1_048_576
        try require(RichPreviewKind.image.accepts(byteCount: 256 * megabyte) && !RichPreviewKind.image.accepts(byteCount: 256 * megabyte + 1), "Image cap is 256 MB")
        try require(RichPreviewKind.video.accepts(byteCount: 4_096 * megabyte) && !RichPreviewKind.video.accepts(byteCount: 4_096 * megabyte + 1), "Video cap is 4 GB")
        try require(RichPreviewKind.pdf.accepts(byteCount: 0), "Empty files pass the cap")
        let tooLarge = RichPreviewError.tooLarge(size: "300 MB", limit: "256 MB")
        try require(tooLarge.errorDescription?.contains("300 MB") == true && tooLarge.errorDescription?.contains("256 MB") == true, "The cap message names both sizes")
        try require(PreviewImageInfo.decodedDimension(for: 10) == 256 && PreviewImageInfo.decodedDimension(for: 700) == 1_024
                    && PreviewImageInfo.decodedDimension(for: 100_000) == 4_096, "Decode sizes are bucketed and capped")
        let info = PreviewImageInfo(source: .data(Data()), pixelWidth: 2_000, pixelHeight: 1_000, frameCount: 1)
        try require(info.fitScale(in: CGSize(width: 500, height: 500), displayScale: 2) == 0.5 && info.fitScale(in: CGSize(width: 5_000, height: 5_000), displayScale: 2) == 1
                    && info.fitScale(in: .zero, displayScale: 2) == 1, "Fit never upscales and survives an empty container")
        print("PASS size caps")
    }

    static func paths() throws {
        let identity = EnvironmentPathMap.identity
        let one = DroppedPaths.mentions(of: [URL(filePath: "/w/tree/Sources/a.swift")], worktree: "/w/tree", pathMap: identity, prefix: "@")
        try require(one.text == "@Sources/a.swift " && one.notice == nil, "A file inside the worktree is relative")
        let outside = DroppedPaths.mentions(of: [URL(filePath: "/Users/me/Desktop/shot.png")], worktree: "/w/tree", pathMap: identity, prefix: "")
        try require(outside.text == "/Users/me/Desktop/shot.png ", "A file outside keeps its absolute path, without prefix for Claude")
        let spaced = DroppedPaths.mentions(of: [URL(filePath: "/w/tree/My Notes/it's \"x\".md")], worktree: "/w/tree", pathMap: identity, prefix: "@")
        try require(spaced.text == #"@"My Notes/it's \"x\".md" "#, "Spaces and quotes are quoted: \(spaced.text)")
        let accents = DroppedPaths.mentions(of: [URL(filePath: "/w/tree/café/日本.txt")], worktree: "/w/tree", pathMap: identity, prefix: "@")
        try require(accents.text == "@café/日本.txt ", "Non-ASCII stays as is")
        let several = DroppedPaths.mentions(of: [URL(filePath: "/w/tree/a"), URL(filePath: "/w/tree/b c")], worktree: "/w/tree", pathMap: identity, prefix: "")
        try require(several.text == #"a "b c" "#, "Several items are space separated")
        try require(DroppedPaths.mentions(of: [], worktree: "/w", pathMap: identity, prefix: "").text.isEmpty, "Nothing dropped inserts nothing")

        let guest = EnvironmentPathMap(hostHome: "/Users/me/.heka/envs/a/home", volumes: [(containerPath: "/mnt/shared", hostPath: "/Users/me/shared")])
        let inGuest = DroppedPaths.mentions(of: [URL(filePath: "/Users/me/.heka/envs/a/home/work/tree/x.txt")], worktree: "/Users/me/.heka/envs/a/home/work/tree",
                                            pathMap: guest, prefix: "@")
        try require(inGuest.text == "@x.txt ", "The relative path is the same in a container")
        let guestAbsolute = DroppedPaths.mentions(of: [URL(filePath: "/Users/me/shared/data set.csv")], worktree: "/Users/me/.heka/envs/a/home/work/tree", pathMap: guest, prefix: "")
        try require(guestAbsolute.text == #""/mnt/shared/data set.csv" "#, "A shared volume item is inserted with its guest path: \(guestAbsolute.text)")
        let unreachable = DroppedPaths.mentions(of: [URL(filePath: "/Users/me/Desktop/a.txt"), URL(filePath: "/Users/me/shared/ok.txt")],
                                                worktree: "/Users/me/.heka/envs/a/home/work/tree", pathMap: guest, prefix: "")
        try require(unreachable.text == "/mnt/shared/ok.txt " && unreachable.unreachable == ["a.txt"] && unreachable.notice?.contains("a.txt") == true,
                    "A file the container can’t see is reported and the others are kept")
        let refused = DroppedPaths.mentions(of: [URL(filePath: "/w/tree/a\nb")], worktree: "/w/tree", pathMap: identity, prefix: "")
        try require(refused.text.isEmpty && refused.unsafe.count == 1 && refused.notice != nil, "Control characters are refused")
        try require(DroppedPaths.mentions(of: [URL(string: "https://example.com/a.png")!], worktree: "/w", pathMap: identity, prefix: "").text.isEmpty, "Web URLs are ignored")

        let shell = DroppedPaths.shellArguments(for: [URL(filePath: "/w/it's here/-rf"), URL(filePath: "/w/plain.txt"), URL(filePath: "/w/$(rm -rf ~)"),
                                                      URL(filePath: "/w/~x"), URL(filePath: "/w/semi;colon&amp")], pathMap: identity)
        try require(shell.text == #"'/w/it'\''s here/-rf' /w/plain.txt '/w/$(rm -rf ~)' '/w/~x' '/w/semi;colon&amp' "#, "Shell quoting: \(shell.text)")
        try require(DroppedPaths.shellQuoted("-rf") == "'-rf'" && DroppedPaths.shellQuoted("~") == "'~'" && DroppedPaths.shellQuoted("") == "''", "Leading dash, tilde and empty are quoted")
        try require(shell.text.last == " ", "The typed paths end with a space and never a newline")
        try require(one.appended(to: "Look at") == "Look at @Sources/a.swift " && one.appended(to: "") == "@Sources/a.swift " && one.appended(to: "x ") == "x @Sources/a.swift "
                    && DroppedPaths(text: "", unreachable: [], unsafe: []).appended(to: "keep") == "keep", "Appending keeps the draft text")
        print("PASS dropped paths")
    }

    static func markdownScope() throws {
        let fileManager = FileManager.default
        let base = URL(filePath: NSTemporaryDirectory()).appending(path: "heka-rich-\(UUID().uuidString)")
        let root = base.appending(path: "tree")
        try fileManager.createDirectory(at: root.appending(path: "docs/img"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: base.appending(path: "secret"), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }
        try Data([1]).write(to: root.appending(path: "docs/img/a b.png"))
        try Data([1]).write(to: root.appending(path: "logo.png"))
        try Data([1]).write(to: base.appending(path: "secret/key.png"))
        try fileManager.createSymbolicLink(at: root.appending(path: "docs/leak.png"), withDestinationURL: base.appending(path: "secret/key.png"))
        try fileManager.createSymbolicLink(at: root.appending(path: "docs/inside.png"), withDestinationURL: root.appending(path: "logo.png"))
        let resolvedRoot = root.resolvingSymlinksInPath()
        let scope = MarkdownImageScope(document: resolvedRoot.appending(path: "docs/README.md"), root: resolvedRoot)
        func target(_ reference: String) -> MarkdownImageScope.Target { scope.target(for: URL(string: reference)!) }
        try require(target("img/a%20b.png") == .local(resolvedRoot.appending(path: "docs/img/a b.png")), "A relative image with an escaped space resolves")
        try require(target("./img/../img/a%20b.png") == .local(resolvedRoot.appending(path: "docs/img/a b.png")), "Dot segments are normalized")
        try require(target("../logo.png") == .local(resolvedRoot.appending(path: "logo.png")), "Going up inside the worktree is allowed")
        try require(target("../../secret/key.png") == .outside && target("../../../../../../etc/passwd") == .outside, "Traversal out of the worktree is refused")
        try require(target("/etc/passwd") == .local(resolvedRoot.appending(path: "etc/passwd")), "An absolute path is read from the worktree root, never from the disk root")
        try require(target("/logo.png") == .local(resolvedRoot.appending(path: "logo.png")), "A root-relative image resolves from the worktree root")
        try require(target("file:///etc/hosts") == .outside, "A file URL outside is refused")
        try require(target("leak.png") == .outside, "A symlink leading outside the worktree is refused")
        try require(target("inside.png") != .outside, "A symlink that stays inside is fine")
        try require(target("%2e%2e/%2e%2e/secret/key.png") == .outside, "Escaped traversal is refused")
        try require(target("https://example.com/a.png") == .remote(URL(string: "https://example.com/a.png")!), "A web image is remote")
        try require(target("http://example.com/a.png") != .outside && target("ftp://example.com/a.png") == .unsupported && target("data:image/png;base64,AAAA") == .unsupported
                    && target("//example.com/a.png") == .unsupported && target("javascript:alert(1)") == .unsupported, "Other schemes are unsupported")
        let loose = MarkdownImageScope(document: resolvedRoot.appending(path: "docs/README.md"), root: nil)
        try require(loose.root.path == resolvedRoot.appending(path: "docs").path && loose.target(for: URL(string: "../logo.png")!) == .outside, "Without a worktree the document folder is the limit")

        try require(MarkdownImageScope.hasRemoteImages(in: "text ![a](https://x.io/a.png) more") && MarkdownImageScope.hasRemoteImages(in: "![](HTTP://x.io/a.png)")
                    && !MarkdownImageScope.hasRemoteImages(in: "[link](https://x.io) and ![local](a.png)") && !MarkdownImageScope.hasRemoteImages(in: ""), "Remote image detection")
        try require(MarkdownImageScope.hasRemoteImages(in: "![logo][1]\n\n[1]: https://x.io/logo.png") && !MarkdownImageScope.hasRemoteImages(in: "![logo][1]\n\n[1]: logo.png")
                    && !MarkdownImageScope.hasRemoteImages(in: "[link][1]\n\n[1]: https://x.io"), "Reference-style remote images are detected")
        print("PASS markdown image scope")
    }

    static func makeImage(width: Int, height: Int, type: UTType, frames: Int = 1, to url: URL) throws {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, frames, nil) else { throw NSError(domain: "destination", code: 1) }
        for frame in 0..<frames {
            for step in 0..<16 {
                context.setFillColor(CGColor(red: CGFloat(step) / 16, green: CGFloat(frame) / 4, blue: 0.5, alpha: 1))
                context.fill(CGRect(x: 0, y: height * step / 16, width: width, height: height / 16 + 1))
            }
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        }
        guard CGImageDestinationFinalize(destination) else { throw NSError(domain: "finalize", code: 1) }
    }

    static func peakMemory() -> Int {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return usage.ru_maxrss / 1_048_576
    }

    static func run(_ mode: String, _ file: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: CommandLine.arguments[0])
        process.arguments = [mode, file.path]
        try process.run()
        process.waitUntilExit()
        try require(process.terminationStatus == 0, "Benchmark \(mode) ran")
    }

    static func bench(mode: String, path: String) async throws {
        let url = URL(filePath: path), clock = ContinuousClock()
        let time = try await clock.measure {
            switch mode {
            case "info": _ = try await RichPreviewService.imageInfo(url)
            case "thumbnail": _ = try await RichPreviewService.decode(.file(url), maxPixelSize: 1_024)
            default:
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                      let data = image.dataProvider?.data else { throw RichPreviewError.undecodable }
                _ = CFDataGetLength(data)
            }
        }
        print("  BENCH \(mode): \(time), peak RSS \(peakMemory()) MB")
    }

    static func images() async throws {
        let base = URL(filePath: NSTemporaryDirectory()).appending(path: "heka-rich-images-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let png = base.appending(path: "big.png"), gif = base.appending(path: "anim.gif"), corrupt = base.appending(path: "bad.png")
        try makeImage(width: 8_000, height: 6_000, type: .png, to: png)
        try makeImage(width: 40, height: 30, type: .gif, frames: 3, to: gif)
        try Data("not an image".utf8).write(to: corrupt)

        let info = try await RichPreviewService.imageInfo(png)
        try require(info.pixelWidth == 8_000 && info.pixelHeight == 6_000 && info.frameCount == 1 && !info.isAnimated && info.formattedDimensions == "8000 × 6000", "Dimensions are read without decoding")
        let animated = try await RichPreviewService.imageInfo(gif)
        try require(animated.frameCount == 3 && animated.isAnimated, "A GIF reports its frames")
        let large = PreviewImageInfo(source: .data(Data()), pixelWidth: 4_000, pixelHeight: 4_000, frameCount: 5)
        try require(!large.isAnimated, "A huge animation is shown as a still")

        do { _ = try await RichPreviewService.imageInfo(corrupt); throw NSError(domain: "FAIL: corrupt image accepted", code: 1) }
        catch let error as RichPreviewError { try require(error == .undecodable, "A corrupt image is reported as undecodable") }
        do { _ = try await RichPreviewService.imageInfo(base.appending(path: "gone.png")); throw NSError(domain: "FAIL: missing image accepted", code: 1) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain { try require(error.code == NSFileReadNoSuchFileError, "A missing file reports no such file") }
        do { _ = try await RichPreviewService.imageInfo(base); throw NSError(domain: "FAIL: folder accepted", code: 1) }
        catch let error as RichPreviewError { try require(error == .notRegularFile, "A folder is not an image") }

        let preview = try await RichPreviewService.preview(of: png)
        try require(preview?.kind == .image && preview?.stamp.byteCount ?? 0 > 0, "A PNG is classified as an image")
        try Data("export const a = 1\n".utf8).write(to: base.appending(path: "mod.ts"))
        let source = base.appending(path: "a.swift")
        try Data("let a = 1\n".utf8).write(to: source)
        try FileManager.default.createSymbolicLink(at: base.appending(path: "link.png"), withDestinationURL: png)
        let typescript = try await RichPreviewService.preview(of: base.appending(path: "mod.ts"))
        let swift = try await RichPreviewService.preview(of: source)
        let link = try await RichPreviewService.preview(of: base.appending(path: "link.png"))
        try require(typescript == nil && swift == nil, "Text files, even with a video extension, stay in the text preview")
        try require(link == nil, "A symbolic link is refused like in the text preview")
        let stamp = await RichPreviewService.stamp(of: png)
        let missing = await RichPreviewService.stamp(of: base.appending(path: "gone.png"))
        try require(stamp?.byteCount == preview?.stamp.byteCount && missing == nil, "The stamp follows the file and disappears with it")

        let clock = ContinuousClock()
        let thumbnail = try await RichPreviewService.decode(info.source, maxPixelSize: 1_024)
        try require(max(thumbnail.width, thumbnail.height) == 1_024, "The thumbnail is bounded by the requested size")
        let clamped = try await RichPreviewService.decode(info.source, maxPixelSize: 100_000)
        try require(max(clamped.width, clamped.height) == PreviewImageInfo.maximumDecodedDimension, "A huge request is capped at 4096 pixels")
        let infoTime = try await clock.measure { _ = try await RichPreviewService.imageInfo(png) }
        print("BENCH 8000x6000 PNG (\(try png.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) bytes): info \(infoTime)")
        for mode in ["info", "thumbnail", "full"] { try run(mode, png) }
        print("PASS images")
    }
}
