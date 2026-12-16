import AVKit
import SwiftUI

struct RichMediaPlayer: View {
    @State private var player: AVPlayer?
    @State private var failure: String?

    let url: URL
    let revision: Int

    var body: some View {
        Group {
            if let failure {
                ContentUnavailableView("Can’t Play This File", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else if let player {
                VideoPlayer(player: player)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: revision) { await load() }
        .onDisappear(perform: release)
    }

    private func load() async {
        release()
        failure = nil
        let asset = AVURLAsset(url: url)
        do {
            guard try await asset.load(.isPlayable) else { throw RichPreviewError.undecodable }
            guard !Task.isCancelled else { return }
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        } catch is CancellationError {
            return
        } catch {
            failure = error.localizedDescription
        }
    }

    private func release() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}
