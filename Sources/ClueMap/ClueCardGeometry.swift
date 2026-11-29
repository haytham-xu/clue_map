import CoreGraphics
import ClueMapCore

/// Geometry shared by native drawing, hit targets and runtime verification.
/// Details are a separate panel; their height never contributes to an anchor.
enum ClueCardGeometry {
    static let detailsGap: CGFloat = 24
    static let minimumShellHeight: CGFloat = 44

    static func hasHeader(_ card: ClueCard) -> Bool {
        !card.header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func visibleBlocks(_ blocks: [ContentBlock]) -> [ContentBlock] {
        blocks.filter { block in
            switch block.kind {
            case .text: !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

    static func minimumHeight(_ card: ClueCard) -> CGFloat {
        let header: CGFloat = hasHeader(card) ? MapTheme.cardHeaderHeight : 0
        let details: CGFloat = hasDetails(card) ? 34 : 0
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
