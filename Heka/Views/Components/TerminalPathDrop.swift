import SwiftUI
import UniformTypeIdentifiers

struct TerminalPathDrop: DropDelegate {
    let receive: @MainActor ([URL]) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL]) && !info.hasItemsConforming(to: [.hekaTerminal])
    }

    func performDrop(info: DropInfo) -> Bool {
        let providers = info.itemProviders(for: [.fileURL])
        let receive = receive
        Task { @MainActor in
            var urls: [URL] = []
            for provider in providers {
                if let url = await Self.fileURL(of: provider) { urls.append(url) }
            }
            receive(urls)
        }
        return !providers.isEmpty
    }

    private static func fileURL(of provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }
}
