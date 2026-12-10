import Foundation

/// Card IDs are unique within a Board. Notes across Boards need both IDs.
public struct NoteID: Hashable, Codable, Sendable, Identifiable {
    public let boardID: UUID
    public let cardID: UUID
    public var id: String { boardID.uuidString + "/" + cardID.uuidString }

    public init(boardID: UUID, cardID: UUID) {
        self.boardID = boardID
        self.cardID = cardID
    }
}

public enum NotesSortOrder: String, Codable, CaseIterable, Sendable {
    case boardOrder, title

    public var displayName: String {
        switch self { case .boardOrder: "Board order"; case .title: "Title" }
    }
}

public struct NoteListEntry: Identifiable, Equatable, Sendable {
    public let reference: NoteID
    public let boardName: String
    public let card: ClueCard
    public let title: String
    public let excerpt: String
    public var id: NoteID { reference }

    public init(reference: NoteID, boardName: String, card: ClueCard) {
        self.reference = reference
        self.boardName = boardName
        self.card = card
        title = NotesProjection.title(for: card)
        excerpt = NotesProjection.excerpt(for: card)
    }
}

/// A display-only projection. Search, ordering and fallback text never mutate
/// Cards, their positions, their sizes or the original Board/Card order.
public enum NotesProjection {
    public static func entries(workspace: WorkspaceDocument, boardID: UUID? = nil,
                               query: String = "", sort: NotesSortOrder = .boardOrder) -> [NoteListEntry] {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let entries = workspace.boards.filter { boardID == nil || $0.id == boardID }.flatMap { board in
            board.cards.compactMap { card -> NoteListEntry? in
                guard card.isNote else { return nil }
                guard matches(card, terms: terms) else { return nil }
                return NoteListEntry(reference: NoteID(boardID: board.id, cardID: card.id), boardName: board.name, card: card)
            }
        }
        guard sort == .title else { return entries }
        return entries.enumerated().sorted { first, second in
            let comparison = first.element.title.compare(second.element.title,
                options: [.caseInsensitive, .diacriticInsensitive, .numeric], locale: .current)
            return comparison == .orderedSame ? first.offset < second.offset : comparison == .orderedAscending
        }.map { $0.element }
    }

    public static func title(for card: ClueCard, fallback: String = "Untitled note") -> String {
        if let header = nonempty(card.header) { return compact(header) }
        let body = visibleBlocks(card.content)
        let candidates = body.isEmpty ? visibleBlocks(card.details) : body
        if let text = candidates.first(where: { $0.kind == .text || $0.kind == .markdown || $0.kind == .code }),
           let line = text.text.split(whereSeparator: { $0.isNewline }).first(where: { nonempty(String($0)) != nil }) {
            return String(compact(String(line)).prefix(100))
        }
        if let link = candidates.first(where: { $0.kind == .link }) {
            return nonempty(link.text).map(compact) ?? host(link.url) ?? "Link"
        }
        if let media = candidates.first(where: { $0.kind == .image || $0.kind == .video }) {
            return media.kind == .image ? "Image note" : "Video note"
        }
        return fallback
    }

    public static func excerpt(for card: ClueCard) -> String {
        let content = visibleBlocks(card.content)
        let candidates = content.isEmpty ? visibleBlocks(card.details) : content
        let pieces = candidates.compactMap { block -> String? in
            switch block.kind {
            case .text, .markdown, .code: return nonempty(block.text).map(compact)
            case .link: return nonempty(block.text).map(compact) ?? host(block.url) ?? "Link"
            case .image: return "Image"
            case .video: return "Video"
            }
        }
        return String(pieces.joined(separator: " · ").prefix(240))
    }

    static func matches(_ card: ClueCard, terms: [String]) -> Bool {
        let text = (card.content + card.details).flatMap { block -> [String] in
            switch block.kind {
            case .text, .markdown, .code: return [block.text]
            case .link: return [block.text, block.url]
            case .image, .video: return []
            }
        }
        let searchable = ([card.header] + text).joined(separator: " ")
        return terms.allSatisfy { term in
            searchable.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: .current) != nil
        }
    }

    private static func visibleBlocks(_ blocks: [ContentBlock]) -> [ContentBlock] {
        blocks.filter { block in
            switch block.kind {
            case .text, .markdown, .code: nonempty(block.text) != nil
            case .link: nonempty(block.text) != nil || nonempty(block.url) != nil
            case .image, .video: block.assetID != nil
            }
        }
    }

    private static func host(_ rawURL: String) -> String? {
        URLComponents(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host
    }

    private static func compact(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func nonempty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
