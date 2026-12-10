import AppKit
import ClueMapCore
import SwiftUI

/// A saved preview is native text and a small image; opening the URL belongs
/// to the browser. Both card sections and the editor share this presentation.
struct LinkPreviewView: View {
    @ObservedObject private var localization = AppLocalization.shared
    let block: ContentBlock
    let assets: AssetRepository
    @ObservedObject var linkPreviews: LinkPreviewStore
    let openLink: (String) -> Void
    var loadDelay: Duration = .zero
    @Environment(\.clueMapRenderScale) private var scale
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: NSImage?
    @State private var loadedThumbnailRequest: ThumbnailRequest?
    @State private var availableWidth: CGFloat = 0

    private var state: LinkPreviewState { linkPreviews.state(for: block.url) }
    private var showsThumbnail: Bool { availableWidth >= 220 * scale }
    private var thumbnailPixelSize: Int {
        let required = max(256, min(4096, Int((72 * scale * displayScale).rounded(.up))))
        var bucket = 256
        while bucket < required { bucket *= 2 }
        return bucket
    }
    private var thumbnailRequest: ThumbnailRequest {
        ThumbnailRequest(url: block.url, assetID: showsThumbnail ? state.snapshot?.imageAssetID : nil,
                         pixelSize: thumbnailPixelSize)
    }

    var body: some View {
        Group {
            if let snapshot = state.snapshot, hasContent(snapshot) { preview(snapshot) }
            else {
                VStack(alignment: .leading, spacing: 5 * scale) {
                    PlainLinkBlockView(block: block, openLink: { rawURL in
                        openLink(AppStore.previewURL(rawURL)?.absoluteString ?? rawURL)
                    })
                    if state.isLoading {
                        HStack(spacing: 6 * scale) {
                            ProgressView().controlSize(.mini).scaleEffect(scale)
                                .frame(width: 10 * scale, height: 10 * scale)
                            Text(L10n.text("Loading preview…")).font(.system(size: 10 * scale)).foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("clue-map-link-preview-loading-\(block.id.uuidString)")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in availableWidth = width }
            }
        }
        .task(id: block.url) {
            let existing = linkPreviews.state(for: block.url)
            guard existing.snapshot == nil, !existing.isLoading, existing.error == nil else { return }
            if loadDelay != .zero {
                do { try await Task.sleep(for: loadDelay) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await linkPreviews.load(block.url)
        }
        .task(id: thumbnailRequest) {
            let request = thumbnailRequest
            guard let id = request.assetID else { thumbnail = nil; loadedThumbnailRequest = nil; return }
            let image = await ThumbnailCache.shared.image(assetID: id, assets: assets, maxPixelSize: request.pixelSize)
            guard !Task.isCancelled else { return }
            thumbnail = image
            loadedThumbnailRequest = request
        }
    }

    private func hasContent(_ snapshot: LinkPreviewSnapshot) -> Bool {
        nonempty(snapshot.metadata.title) != nil || nonempty(snapshot.metadata.summary) != nil || snapshot.imageAssetID != nil
    }

    private func preview(_ snapshot: LinkPreviewSnapshot) -> some View {
        let title = nonempty(snapshot.metadata.title) ?? nonempty(block.text) ?? "Link"
        let source = nonempty(snapshot.metadata.siteName) ?? snapshot.metadata.resolvedURL.host
            ?? snapshot.metadata.originalURL.host
        return ZStack(alignment: .topLeading) {
            HStack(alignment: .top, spacing: 12 * scale) {
                VStack(alignment: .leading, spacing: 6 * scale) {
                    Text(title).font(TextStyleResolver.swiftUIFont(block.textStyle, size: 13, weight: .semibold, scale: scale))
                        .foregroundStyle(TextStyleResolver.color(block.textStyle?.color) ?? .primary).lineLimit(2).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("clue-map-link-preview-title-\(block.id.uuidString)")
                    if let summary = nonempty(snapshot.metadata.summary) {
                        Text(summary).font(TextStyleResolver.swiftUIFont(block.textStyle, size: 11, scale: scale, sizeMultiplier: 11 / 13)).foregroundStyle(.secondary)
                            .lineLimit(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("clue-map-link-preview-summary-\(block.id.uuidString)")
                    }
                    HStack(spacing: 5 * scale) {
                        Image(systemName: "globe").font(.system(size: 9 * scale))
                        if let source {
                            Text(source).font(TextStyleResolver.swiftUIFont(block.textStyle, size: 10, scale: scale, sizeMultiplier: 10 / 13)).lineLimit(1)
                                .accessibilityIdentifier("clue-map-link-preview-source-\(block.id.uuidString)")
                        }
                        Spacer(minLength: 3 * scale)
                        Image(systemName: "arrow.up.right").font(.system(size: 9 * scale))
                    }.foregroundStyle(.tertiary).padding(.top, 2 * scale)
                }.frame(maxWidth: .infinity, alignment: .leading)
            if showsThumbnail, loadedThumbnailRequest?.url == thumbnailRequest.url,
               loadedThumbnailRequest?.assetID == thumbnailRequest.assetID, let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 72 * scale, height: 72 * scale)
                        .clipped().clipShape(RoundedRectangle(cornerRadius: 6 * scale))
                        .accessibilityLabel(L10n.text("Page thumbnail"))
                        .accessibilityIdentifier("clue-map-link-preview-image-\(block.id.uuidString)")
                }
            }
            .padding(10 * scale).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 8 * scale))
            .allowsHitTesting(false)
            NativePreviewOpenTarget(blockID: block.id, label: "Open \(title) in browser") {
                openLink(AppStore.previewURL(block.url)?.absoluteString ?? block.url)
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func nonempty(_ string: String?) -> String? {
        guard let value = string?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private struct ThumbnailRequest: Equatable {
        let url: String
        let assetID: String?
        let pixelSize: Int
    }
}

struct PlainLinkBlockView: View {
    @ObservedObject private var localization = AppLocalization.shared
    let block: ContentBlock
    let openLink: (String) -> Void
    @Environment(\.clueMapRenderScale) private var scale

    var body: some View {
        Button { openLink(block.url) } label: {
            HStack(alignment: .top, spacing: 8 * scale) {
                Image(systemName: "link").font(.system(size: 11 * scale)).padding(.top, 2 * scale)
                Text(block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.text("Link") : block.text)
                    .font(TextStyleResolver.swiftUIFont(block.textStyle, size: 12, weight: .medium, scale: scale)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.system(size: 9 * scale)).foregroundStyle(.tertiary)
            }.foregroundStyle(TextStyleResolver.color(block.textStyle?.color) ?? Color.accentColor)
        }.buttonStyle(.plain).accessibilityIdentifier("clue-map-link-\(block.id.uuidString)")
    }
}

private struct NativePreviewOpenTarget: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    let blockID: UUID
    let label: String
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.pressed))
        button.isBordered = false
        button.isTransparent = true
        button.setButtonType(.momentaryPushIn)
        updateNSView(button, context: context)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        let identifier = "clue-map-link-preview-\(blockID.uuidString)"
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(label)
        button.setAccessibilityRole(.link)
        button.toolTip = "Open in browser"
    }
    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func pressed() { action() }
    }
}
