import AppKit
import ClueMapCore
import SwiftUI

/// Uses the live draft and native card layout, never a bitmap or saved model.
struct CardEditorPreview: View {
    @ObservedObject private var localization = AppLocalization.shared
    let card: ClueCard
    let assets: AssetRepository
    let linkPreviews: LinkPreviewStore?
    @State private var detailsExpanded: Bool
    @State private var scaleMode: ScaleMode = .fit

    private enum ScaleMode: Hashable { case fit, actual }
    private enum Metrics { static let padding: CGFloat = 18 }

    init(card: ClueCard, assets: AssetRepository, linkPreviews: LinkPreviewStore? = nil) {
        self.card = card
        self.assets = assets
        self.linkPreviews = linkPreviews
        _detailsExpanded = State(initialValue: card.isDetailsExpanded)
    }

    private var previewCard: ClueCard {
        var value = ClueCardGeometry.displayCard(card)
        value.isDetailsExpanded = detailsExpanded && ClueCardGeometry.hasDetails(card)
        return value
    }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(L10n.text("Preview")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    scalePicker
                }
                HStack { scalePicker; Spacer(minLength: 0) }
            }.padding(.horizontal, 12).frame(height: 46)
            Divider()
            GeometryReader { proxy in
                let scale = renderScale(for: proxy.size.width)
                let width = max(proxy.size.width, CGFloat(previewCard.width) * scale + Metrics.padding * 2)
                ScrollView([.horizontal, .vertical]) {
                    ClueCardView(card: previewCard, selected: false, assets: assets,
                        edit: {}, toggleDetails: { detailsExpanded.toggle() },
                        openLink: { rawURL in
                            if let url = AppStore.previewURL(rawURL) { NSWorkspace.shared.open(url) }
                        }, openImage: { _ in }, linkPreviews: linkPreviews)
                        .environment(\.clueMapRenderScale, scale)
                        .environment(\.clueMapCardSection, .whole)
                        .accessibilityIdentifier("clue-map-editor-preview-card-" + card.id.uuidString)
                        .padding(Metrics.padding)
                        .frame(width: width, alignment: .top)
                }.frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.45))
        .accessibilityIdentifier("clue-map-editor-preview")
    }

    private func renderScale(for width: CGFloat) -> CGFloat {
        let cardWidth = ClueCardGeometry.displayWidth(for: card)
        guard scaleMode == .fit, width.isFinite, cardWidth.isFinite, cardWidth > 0 else { return 1 }
        return min(1, max(0.05, (width - Metrics.padding * 2) / cardWidth))
    }

    private var scalePicker: some View {
        Picker(L10n.text("Preview scale"), selection: $scaleMode) {
            Text(L10n.text("Fit")).tag(ScaleMode.fit)
            Text("100%").tag(ScaleMode.actual)
        }.pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(width: 105)
            .accessibilityIdentifier("clue-map-editor-preview-scale")
    }
}
