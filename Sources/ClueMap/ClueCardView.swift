import AppKit
import ClueMapCore
import SwiftUI

private struct ClueMapRenderScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
enum ClueMapCardSection: Equatable { case whole, shell, details }
enum CardDetailsDisplayMode: Equatable { case perCard, none }
private struct ClueMapCardSectionKey: EnvironmentKey { static let defaultValue = ClueMapCardSection.whole }
extension EnvironmentValues {
    var clueMapRenderScale: CGFloat {
        get { self[ClueMapRenderScaleKey.self] }
        set { self[ClueMapRenderScaleKey.self] = newValue }
    }
    var clueMapCardSection: ClueMapCardSection {
        get { self[ClueMapCardSectionKey.self] }
        set { self[ClueMapCardSectionKey.self] = newValue }
    }
}

struct ClueCardView: View {
    @ObservedObject private var localization = AppLocalization.shared
    let card: ClueCard
    let selected: Bool
    let assets: AssetRepository
    let edit: () -> Void
    let toggleDetails: () -> Void
    let openLink: (String) -> Void
    let openImage: (String) -> Void
    var linkPreviews: LinkPreviewStore? = nil
    var detailsDisplayMode: CardDetailsDisplayMode = .perCard
    @Environment(\.clueMapRenderScale) private var scale
    @Environment(\.clueMapCardSection) private var section

    private var contentBlocks: [ContentBlock] { ClueCardGeometry.visibleBlocks(card.content) }
    private var detailsBlocks: [ContentBlock] { ClueCardGeometry.visibleBlocks(card.details) }
    private var hasHeader: Bool { ClueCardGeometry.hasHeader(card) }
    private var hasDetails: Bool { ClueCardGeometry.hasDetails(card) }
    private var showsDisclosure: Bool { detailsDisplayMode != .none && hasDetails }
    private var showsDetailsPanel: Bool {
        detailsDisplayMode != .none && ClueCardGeometry.showsDetailsPanel(card)
    }
    private var cornerRadius: CGFloat { min(MapTheme.cardCorner, max(0, CGFloat(card.width) / 2)) * scale }
    private var mediaOnly: Bool { ClueCardGeometry.isMediaOnly(card) }
    private var fixedShellHeight: CGFloat? {
        ClueCardGeometry.fixedShellHeight(card, includesDetailsDisclosure: showsDisclosure).map { $0 * scale }
    }
    private var contentPadding: CGFloat { (mediaOnly ? MapTheme.imageCardPadding : MapTheme.cardPadding) * scale }
    /// Extra manual height belongs to the Content area, leaving the disclosure
    /// at the shell's bottom rather than blank space after it. Full text may
    /// still grow beyond this minimum.
    private var minimumContentHeight: CGFloat {
        guard let height = card.height else { return 0 }
        let header = ClueCardGeometry.headerHeight(card)
        let details: CGFloat = showsDisclosure ? 34 : 0
        let separators: CGFloat = (hasHeader && !contentBlocks.isEmpty ? 0.7 : 0)
            + (showsDisclosure && (hasHeader || !contentBlocks.isEmpty) ? 0.7 : 0)
        return max(0, max(ClueCardGeometry.minimumHeight(card, includesDetailsDisclosure: showsDisclosure),
                          CGFloat(height)) - header - details - separators) * scale
    }
    private var manualContentHeight: CGFloat? {
        fixedShellHeight.map { height in
            let header = ClueCardGeometry.headerHeight(card) * scale
            let details = showsDisclosure ? 34 * scale : 0
            let separators = (hasHeader ? 0.7 : 0) + (showsDisclosure ? 0.7 : 0)
            return max(24 * scale, height - header - details - separators * scale)
        }
    }

    var body: some View {
        switch section {
        case .shell: shell
        case .details: detailsPanel
        case .whole:
            VStack(spacing: ClueCardGeometry.detailsGap * scale) {
                shell
                if showsDetailsPanel { detailsPanel }
            }
        }
    }

    private var shell: some View {
        VStack(spacing: 0) {
            if hasHeader {
                HStack(spacing: 9 * scale) {
                    Circle().fill(MapTheme.accent.opacity(0.75)).frame(width: 6 * scale, height: 6 * scale)
                    Text(verbatim: card.header)
                        .font(TextStyleResolver.swiftUIFont(card.headerTextStyle, size: 14, weight: .semibold, scale: scale)).lineLimit(1)
                        .foregroundStyle(TextStyleResolver.color(card.headerTextStyle?.color) ?? .primary)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, MapTheme.cardPadding * scale).frame(height: ClueCardGeometry.headerHeight(card) * scale)
            }
            if !contentBlocks.isEmpty {
                if hasHeader { divider }
                contentBody
                    .frame(minHeight: minimumContentHeight, alignment: .top)
            } else if showsDisclosure, card.height != nil {
                Color.clear.frame(height: minimumContentHeight)
            }
            if showsDisclosure {
                if hasHeader || !contentBlocks.isEmpty { divider }
                disclosureRow
            }
        }
        .frame(width: CGFloat(card.width) * scale, height: fixedShellHeight, alignment: .top)
        .frame(minHeight: max(ClueCardGeometry.minimumHeight(card, includesDetailsDisclosure: showsDisclosure),
                              CGFloat(card.height ?? 0)) * scale, alignment: .top)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(selected ? MapTheme.accent.opacity(0.85) : Color.primary.opacity(0.11),
                              lineWidth: (selected ? 1.5 : (mediaOnly ? 0.5 : 0.8)) * scale)
        }
        .shadow(color: .black.opacity(selected ? 0.11 : 0.065), radius: (selected ? 12 : 7) * scale, x: 0, y: 3 * scale)
    }

    @ViewBuilder private var contentBody: some View {
        if let height = manualContentHeight, contentBlocks.count == 1, let block = contentBlocks.first,
           block.kind == .image || block.kind == .video {
            blockView(block, mediaHeight: max(scale, height - contentPadding * 2))
                .padding(contentPadding).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 12 * scale) {
                ForEach(contentBlocks) { block in blockView(block) }
            }.padding(contentPadding).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var detailsPanel: some View {
        VStack(alignment: .leading, spacing: 11 * scale) {
            ForEach(detailsBlocks) { block in blockView(block) }
        }
        .padding(MapTheme.cardPadding * scale)
        .frame(width: CGFloat(card.width) * scale, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(selected ? MapTheme.accent.opacity(0.85) : Color.primary.opacity(0.11), lineWidth: (selected ? 1.5 : 0.8) * scale)
        }
        .shadow(color: .black.opacity(0.065), radius: 7 * scale, x: 0, y: 3 * scale)
    }

    private var divider: some View { Color.primary.opacity(0.10).frame(height: 0.7 * scale) }
    private var disclosureRow: some View {
        ZStack {
            HStack(spacing: 7 * scale) {
                Image(systemName: card.isDetailsExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9 * scale, weight: .semibold)).frame(width: 12 * scale)
                Text(L10n.text("Details")).font(.system(size: 11 * scale, weight: .medium))
                if !detailsBlocks.isEmpty {
                    Text("\(detailsBlocks.count)").font(.system(size: 10 * scale)).foregroundStyle(.tertiary)
                }
                Spacer()
                Text(card.isDetailsExpanded ? L10n.text("Collapse") : L10n.text("Expand")).font(.system(size: 10 * scale)).foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary).padding(.horizontal, MapTheme.cardPadding * scale)
            .allowsHitTesting(false)
            NativeDisclosureHitTarget(cardID: card.id, expanded: card.isDetailsExpanded, action: toggleDetails)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(height: 34 * scale)
    }

    @ViewBuilder private func blockView(_ block: ContentBlock, mediaHeight: CGFloat? = nil) -> some View {
        Group {
            switch block.kind {
            case .text:
                if !block.text.isEmpty {
                    Text(TextStyleResolver.attributedText(block.text, ranges: block.textColorRanges,
                        base: block.textStyle?.color.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
                            ?? NSColor.labelColor.withAlphaComponent(0.80)))
                        .font(TextStyleResolver.swiftUIFont(block.textStyle, size: 13, scale: scale)).lineSpacing(4 * scale)
                        .multilineTextAlignment(paragraphAlignment(block.textHorizontalAlignment))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: blockAlignment(block))
                }
            case .markdown:
                MarkdownBlockView(source: block.text, fontSize: 13, scale: scale, textStyle: block.textStyle,
                    horizontalAlignment: block.textHorizontalAlignment).foregroundStyle(.primary.opacity(0.80))
            case .code:
                CodeBlockView(source: block.text, fontSize: 13, scale: scale, textStyle: block.textStyle,
                              colorRanges: block.textColorRanges, horizontalAlignment: block.textHorizontalAlignment)
            case .link:
                if block.linkDisplayMode == .preview, let linkPreviews {
                    LinkPreviewView(block: block, assets: assets, linkPreviews: linkPreviews, openLink: openLink)
                } else { PlainLinkBlockView(block: block, openLink: openLink) }
            case .image:
                if let assetID = block.assetID {
                    AssetThumbnail(assetID: assetID, assets: assets, height: mediaHeight ?? MapTheme.imageHeight * scale,
                                   contentInset: mediaOnly ? 0 : 3)
                        .allowsHitTesting(false).accessibilityLabel(L10n.text("Image"))
                }
            case .video:
                if let assetID = block.assetID {
                    VideoPreview(assetID: assetID, assets: assets)
                        .frame(height: mediaHeight ?? MapTheme.imageHeight * scale)
                        .clipShape(RoundedRectangle(cornerRadius: 8 * scale))
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: CGFloat(block.height ?? 0) * scale, alignment: blockAlignment(block))
    }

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

    private func paragraphAlignment(_ value: FrameTextHorizontalAlignment) -> TextAlignment {
        switch value { case .left: .leading; case .center: .center; case .right: .trailing }
    }
}

/// Native button receives the actual click before the hosting view can change
/// selection. The SwiftUI row supplies its visuals; this target supplies tracking.
private struct NativeDisclosureHitTarget: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    let cardID: UUID
    let expanded: Bool
    let action: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.pressed))
        button.isBordered = false
        button.isTransparent = true
        button.setButtonType(.momentaryPushIn)
        button.identifier = NSUserInterfaceItemIdentifier("clue-map-disclosure-\(cardID.uuidString)")
        updateNSView(button, context: context)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.setAccessibilityLabel(L10n.text(expanded ? "Collapse details" : "Expand details"))
        button.setAccessibilityIdentifier("clue-map-disclosure-\(cardID.uuidString)")
        button.setAccessibilityValue(L10n.text(expanded ? "Expand" : "Collapsed"))
        button.toolTip = L10n.text(expanded ? "Collapse details" : "Expand details")
    }
    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func pressed() { action() }
    }
}
