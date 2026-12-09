import AppKit
import AVKit
import ClueMapCore
import SwiftUI

/// Local native playback with standard controls. Assigning a player prepares
/// the first frame; playback begins only when the user presses Play.
struct VideoPreview: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    let assetID: String
    let assets: AssetRepository

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = false
        view.setAccessibilityLabel(L10n.text("Video"))
        view.setAccessibilityIdentifier("clue-map-video-" + assetID)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        let identity = assets.directoryURL.absoluteString + assetID
        guard context.coordinator.identity != identity else { return }
        view.player?.pause()
        context.coordinator.identity = identity
        view.player = (try? assets.url(for: assetID)).map { AVPlayer(url: $0) }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        view.player?.pause()
        view.player = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var identity: String? }
}
