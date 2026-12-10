import Foundation

public struct CardSearchResult: Identifiable, Equatable, Sendable {
    public let reference: NoteID
    public let boardName: String
    public let title: String
    public let excerpt: String
    public var id: NoteID { reference }
}

public enum CardSearch {
    public static func results(workspace: WorkspaceDocument, boardID: UUID? = nil,
                               query: String) -> [CardSearchResult] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return [] }
        return workspace.boards.filter { boardID == nil || $0.id == boardID }.flatMap { board in
            board.cards.compactMap { card in
                guard NotesProjection.matches(card, terms: terms) else { return nil }
                return CardSearchResult(reference: NoteID(boardID: board.id, cardID: card.id),
                    boardName: board.name, title: NotesProjection.title(for: card, fallback: ""),
                    excerpt: NotesProjection.excerpt(for: card))
            }
        }
    }
}
