import AppKit
import ClueMapCore
import SwiftUI

/// A reading document over the live draft; canvas dimensions and disclosure
/// never constrain its text, media, or supporting details.
struct NotesContentPreview: View {
    @ObservedObject private var localization = AppLocalization.shared
    let card: ClueCard
    let assets: AssetRepository
    var linkPreviews: LinkPreviewStore? = nil

    private enum Metrics {
        static let horizontalPadding: CGFloat = 22
        static let verticalPadding: CGFloat = 26
        static let maximumReadingWidth: CGFloat = 820
    }

    private var contentBlocks: [ContentBlock] { ClueCardGeometry.visibleBlocks(card.content) }
    private var detailsBlocks: [ContentBlock] { ClueCardGeometry.visibleBlocks(card.details) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.text("Preview")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
            }.padding(.horizontal, 16).frame(height: 46)
            Divider()
            GeometryReader { proxy in
                let readingWidth = min(Metrics.maximumReadingWidth, max(1, proxy.size.width - Metrics.horizontalPadding * 2))
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 24) {
                        if ClueCardGeometry.hasHeader(card) {
                            Text(verbatim: card.header).font(TextStyleResolver.swiftUIFont(card.headerTextStyle, size: 26, weight: .semibold))
                                .foregroundStyle(TextStyleResolver.color(card.headerTextStyle?.color) ?? .primary)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("clue-map-note-preview-title-" + card.id.uuidString)
                        }
                        if !contentBlocks.isEmpty { documentBlocks(contentBlocks, readingWidth: readingWidth) }
                        if !detailsBlocks.isEmpty {
                            VStack(alignment: .leading, spacing: 18) {
                                Divider()
                                Text(L10n.text("Details")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                                    .accessibilityIdentifier("clue-map-note-preview-details-heading")
                                documentBlocks(detailsBlocks, readingWidth: readingWidth)
                            }.accessibilityIdentifier("clue-map-note-preview-details")
                        }
                    }
                    .frame(width: readingWidth, alignment: .topLeading)
                    .padding(.horizontal, Metrics.horizontalPadding).padding(.vertical, Metrics.verticalPadding)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .environment(\.clueMapRenderScale, 1)
        .accessibilityIdentifier("clue-map-note-content-preview")
    }

    private func documentBlocks(_ blocks: [ContentBlock], readingWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(blocks) { block in
                documentBlock(block, readingWidth: readingWidth)
                    .frame(maxWidth: .infinity, minHeight: CGFloat(block.height ?? 0),
                           alignment: blockAlignment(block))
                    .accessibilityIdentifier("clue-map-note-preview-block-" + block.id.uuidString)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func documentBlock(_ block: ContentBlock, readingWidth: CGFloat) -> some View {
        switch block.kind {
        case .text:
            Text(TextStyleResolver.attributedText(block.text, ranges: block.textColorRanges,
                base: block.textStyle?.color.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
                    ?? NSColor.labelColor))
                .font(TextStyleResolver.swiftUIFont(block.textStyle, size: 15)).lineSpacing(5)
                .multilineTextAlignment(textAlignment(block.textHorizontalAlignment))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: blockAlignment(block))
        case .markdown:
            MarkdownBlockView(source: block.text, fontSize: 15, textStyle: block.textStyle,
                horizontalAlignment: block.textHorizontalAlignment).foregroundStyle(.primary)
        case .code:
            CodeBlockView(source: block.text, fontSize: 15, textStyle: block.textStyle,
                          colorRanges: block.textColorRanges, horizontalAlignment: block.textHorizontalAlignment)
        case .link:
            if block.linkDisplayMode == .preview, let linkPreviews {
                LinkPreviewView(block: block, assets: assets, linkPreviews: linkPreviews, openLink: openLink)
            } else {
                Button { openLink(block.url) } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "link").font(.system(size: 13)).padding(.top, 2)
                        Text(verbatim: block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.text("Link") : block.text)
                            .font(TextStyleResolver.swiftUIFont(block.textStyle, size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(TextStyleResolver.color(block.textStyle?.color) ?? Color.accentColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.up.right").font(.system(size: 10)).foregroundStyle(.tertiary)
                    }.foregroundStyle(Color.accentColor)
                }.buttonStyle(.plain).accessibilityIdentifier("clue-map-link-" + block.id.uuidString)
            }
        case .image:
            if let assetID = block.assetID {
                AssetThumbnail(assetID: assetID, assets: assets, height: mediaHeight(for: readingWidth), contentInset: 0)
                    .allowsHitTesting(false).accessibilityLabel(L10n.text("Image"))
            }
        case .video:
            if let assetID = block.assetID {
                VideoPreview(assetID: assetID, assets: assets).frame(height: mediaHeight(for: readingWidth))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func mediaHeight(for width: CGFloat) -> CGFloat { min(420, max(140, width * 0.65)) }

    private func blockAlignment(_ block: ContentBlock) -> Alignment {
        let horizontal: HorizontalAlignment
        switch block.textHorizontalAlignment {
        case .left: horizontal = .leading
        case .center: horizontal = .center
        case .right: horizontal = .trailing
        }
        let vertical: VerticalAlignment
        switch block.textVerticalAlignment {
        case .top: vertical = .top
        case .center: vertical = .center
        case .bottom: vertical = .bottom
        }
        return Alignment(horizontal: horizontal, vertical: vertical)
    }

    private func textAlignment(_ value: FrameTextHorizontalAlignment) -> TextAlignment {
        switch value { case .left: .leading; case .center: .center; case .right: .trailing }
    }
    private func openLink(_ rawURL: String) {
        if let url = AppStore.previewURL(rawURL) { NSWorkspace.shared.open(url) }
    }
}
