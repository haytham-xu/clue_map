import AppKit
import ClueMapCore
import SwiftUI

@MainActor
enum BoardImportMeasurement {
    static func size(of card: ClueCard, assets: AssetRepository) throws -> CGSize {
        let display = ClueCardGeometry.displayCard(card)
        let view = ClueCardView(card: display, selected: false, assets: assets, edit: {}, toggleDetails: {},
            openLink: { _ in }, openImage: { _ in })
            .environment(\.clueMapCardSection, .shell)
            .frame(width: display.width)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: display.width, height: 200)
        host.layoutSubtreeIfNeeded()
        let height = max(ClueCardGeometry.minimumHeight(display), host.fittingSize.height, display.height ?? 0)
        guard height.isFinite, height > 0 else { throw BoardExchangeError("Could not measure an imported Card. Nothing was imported.") }
        return CGSize(width: display.width, height: height + 32)
    }

    static func size(of frame: ClueFrame) -> CGSize {
        let font = TextStyleResolver.nativeFont(frame.textStyle, size: 16)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        let height = (frame.text as NSString).boundingRect(
            with: CGSize(width: max(1, frame.width - 32), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: paragraph]).height
        return CGSize(width: frame.width, height: max(frame.height, ceil(height) + 32))
    }
}
