import CoreGraphics
import AppKit
import ClueMapCore

/// Geometry shared by native drawing, hit targets and runtime verification.
/// Details are a separate panel; their height never contributes to an anchor.
enum ClueCardGeometry {
    static let detailsGap: CGFloat = 24
    static let minimumShellHeight: CGFloat = 44
    static let maximumAutomaticWidth: CGFloat = 640
    private static let automaticTextWidthFactor: CGFloat = 18

    /// Render-only sizing leaves an intentional small/manual width untouched.
    /// Longer text uses a wider reading column before growing vertically.
    static func displayWidth(for card: ClueCard) -> CGFloat {
        guard card.automaticallySizesWidth else { return CGFloat(card.width) }
        let count = visibleBlocks(card.content).reduce(CGFloat.zero) { result, block in
            let factor = CGFloat(block.textStyle?.size ?? 13) / 13
            switch block.kind {
            case .text, .markdown, .code, .link: return result + CGFloat(block.text.count) * factor * factor
            case .image, .video: return result
            }
        }
        let readingWidth = sqrt(count) * automaticTextWidthFactor
        return max(CGFloat(card.width), min(maximumAutomaticWidth, readingWidth.rounded(.up)))
    }

    static func displayCard(_ card: ClueCard) -> ClueCard {
        var value = card
        value.width = Double(displayWidth(for: card))
        return value
    }

    static func hasNaturallySizedContent(_ card: ClueCard) -> Bool {
        let blocks = visibleBlocks(card.content)
        return !blocks.isEmpty && !(blocks.count == 1 && (blocks[0].kind == .image || blocks[0].kind == .video))
    }

    /// Header-only/manual and single-media shells do not need hosting feedback.
    /// A fractional manual height is preserved without intrinsic-size rounding.
    @MainActor static func fixedShellHeight(_ card: ClueCard, includesDetailsDisclosure: Bool = true) -> CGFloat? {
        guard !hasNaturallySizedContent(card) else { return nil }
        return card.height.map { max(minimumHeight(card, includesDetailsDisclosure: includesDetailsDisclosure), CGFloat($0)) }
            ?? (visibleBlocks(card.content).isEmpty ? minimumHeight(card, includesDetailsDisclosure: includesDetailsDisclosure) : nil)
    }

    static func hasHeader(_ card: ClueCard) -> Bool {
        !card.header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func visibleBlocks(_ blocks: [ContentBlock]) -> [ContentBlock] {
        blocks.filter { block in
            switch block.kind {
            case .text, .markdown, .code: !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .link: !block.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .image, .video: block.assetID != nil
            }
        }
    }

    static func hasDetails(_ card: ClueCard) -> Bool { !visibleBlocks(card.details).isEmpty }

    static func showsDetailsPanel(_ card: ClueCard) -> Bool { card.isDetailsExpanded && hasDetails(card) }

    static func isImageOnly(_ card: ClueCard) -> Bool {
        let content = visibleBlocks(card.content)
        return !hasHeader(card) && !content.isEmpty && content.allSatisfy { $0.kind == .image } && !hasDetails(card)
    }

    static func isMediaOnly(_ card: ClueCard) -> Bool {
        let content = visibleBlocks(card.content)
        return !hasHeader(card) && !content.isEmpty && content.allSatisfy { $0.kind == .image || $0.kind == .video } && !hasDetails(card)
    }

    @MainActor static func headerHeight(_ card: ClueCard) -> CGFloat {
        guard hasHeader(card) else { return 0 }
        guard card.headerTextStyle != nil else { return MapTheme.cardHeaderHeight }
        let font = TextStyleResolver.nativeFont(card.headerTextStyle, size: 14, weight: .semibold)
        return max(MapTheme.cardHeaderHeight, ceil(font.ascender - font.descender + font.leading + 24))
    }

    @MainActor static func minimumHeight(_ card: ClueCard, includesDetailsDisclosure: Bool = true) -> CGFloat {
        let header = headerHeight(card)
        let details: CGFloat = includesDetailsDisclosure && hasDetails(card) ? 34 : 0
        let body: CGFloat = visibleBlocks(card.content).isEmpty ? 0 : 40
        return max(minimumShellHeight, header + details + body)
    }

    static func portPoint(_ port: ConnectionPort, in shell: CGRect) -> CGPoint {
        switch port {
        case .top: CGPoint(x: shell.midX, y: shell.minY)
        case .right: CGPoint(x: shell.maxX, y: shell.midY)
        case .bottom: CGPoint(x: shell.midX, y: shell.maxY)
        case .left: CGPoint(x: shell.minX, y: shell.midY)
        }
    }

    static func cornerRadius(in rectangle: CGRect, scale: CGFloat = 1) -> CGFloat {
        max(0, min(MapTheme.cardCorner * scale, min(rectangle.width, rectangle.height) / 2))
    }

    static func detailsRect(below shell: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: shell.minX, y: shell.maxY + detailsGap, width: shell.width, height: height)
    }
}
