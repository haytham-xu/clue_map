import Foundation
import Testing
import ClueMapCore

struct NotesProjectionTests {
    @Test func allNotesUsesCompositeOwnerIdentityAndBoardScope() throws {
        let sharedCardID = UUID()
        let a = ClueCard(id: sharedCardID, header: "First Board note", content: [ContentBlock(kind: .text, text: "Alpha context")],
                         position: MapPoint(x: -600, y: -80), width: 270, height: 210, isNote: true)
        let b = ClueCard(id: sharedCardID, header: "Second Board note", content: [ContentBlock(kind: .text, text: "Beta context")],
                         position: MapPoint(x: 900, y: 250), width: 520, height: 360, isNote: true)
        let first = ClueBoard(name: "Project A", cards: [a])
        let second = ClueBoard(name: "Project B", cards: [b])
        let workspace = WorkspaceDocument(selectedBoardID: first.id, boards: [first, second])
        let all = NotesProjection.entries(workspace: workspace)
        #expect(all.count == 2)
        #expect(Set(all.map { $0.id }).count == 2)
        #expect(all[0].reference == NoteID(boardID: first.id, cardID: sharedCardID))
        #expect(all[1].reference == NoteID(boardID: second.id, cardID: sharedCardID))
        #expect(all[0].card == a && all[1].card == b)
        #expect(all.map { $0.boardName } == ["Project A", "Project B"])
        #expect(NotesProjection.entries(workspace: workspace, boardID: second.id).map { $0.reference } == [all[1].reference])
        #expect(NotesProjection.entries(workspace: workspace, boardID: UUID()).isEmpty)
        #expect(try JSONDecoder().decode(NoteID.self, from: JSONEncoder().encode(all[1].reference)) == all[1].reference)
        #expect(workspace.boards == [first, second])
    }

    @Test func displayFallbacksKeepUntitledCardsAndMediaQuiet() {
        let imageID = UUID().uuidString.lowercased() + ".png"
        let text = ClueCard(header: "", content: [ContentBlock(kind: .text, text: "First idea followed by more context")])
        let namedLink = ClueCard(header: "", content: [ContentBlock(kind: .link, text: "API reference", url: "https://preview.example.test/private-path")])
        let bareLink = ClueCard(header: "", content: [ContentBlock(kind: .link, url: "https://preview.example.test/private-path")])
        let image = ClueCard(header: "", content: [ContentBlock(kind: .image, text: "original-name.png", assetID: imageID)])
        let video = ClueCard(header: "", content: [ContentBlock(kind: .video, text: "original-name.mov", assetID: UUID().uuidString.lowercased() + ".mov")])
        let empty = ClueCard(header: "")
        let cards = [text, namedLink, bareLink, image, video, empty].map { card in
            var note = card; note.isNote = true; return note
        }
        let board = ClueBoard(name: "Untitled material", cards: cards)
        let workspace = WorkspaceDocument(boards: [board])
        let entries = NotesProjection.entries(workspace: workspace)
        #expect(entries.map { $0.title } == ["First idea followed by more context", "API reference", "preview.example.test", "Image note", "Video note", "Untitled note"])
        #expect(entries[1].excerpt == "API reference")
        #expect(entries[2].excerpt == "preview.example.test")
        #expect(entries[3].excerpt == "Image" && entries[4].excerpt == "Video")
        #expect(entries[5].excerpt.isEmpty)
        #expect(entries.allSatisfy { !$0.title.contains("original-name") && !$0.excerpt.contains("original-name") })
        #expect(NotesProjection.entries(workspace: workspace, query: "original-name").isEmpty)
        #expect(NotesProjection.entries(workspace: workspace, query: imageID).isEmpty)
        #expect(workspace.boards[0].cards.allSatisfy { $0.header.isEmpty })
        #expect(workspace.boards[0].cards == cards)
    }

    @Test func textFallbackUsesFirstMeaningfulLineAndDetailsWhenContentIsEmpty() {
        let text = ClueCard(header: "", content: [ContentBlock(kind: .text, text: """

             First line of the note
            Second line of context
            """)])
        let details = ClueCard(header: "", details: [ContentBlock(kind: .text, text: "Supporting note")])
        #expect(NotesProjection.title(for: text) == "First line of the note")
        #expect(NotesProjection.excerpt(for: text) == "First line of the note Second line of context")
        #expect(NotesProjection.title(for: details) == "Supporting note")
        #expect(NotesProjection.excerpt(for: details) == "Supporting note")
        #expect(text.header.isEmpty && details.header.isEmpty)
    }

    @Test func searchCoversSavedLinksDetailsAndCaseDiacriticsWithoutFetching() {
        let first = ClueCard(header: "DRAFT decision", content: [ContentBlock(kind: .text, text: "Café discussion")],
                             details: [ContentBlock(kind: .text, text: "A proposal worth remembering")], isNote: true)
        let second = ClueCard(header: "Resource", content: [ContentBlock(kind: .link, text: "Architecture reference", url: "https://preview.example.test/context?topic=route")], isNote: true)
        let board = ClueBoard(name: "Project", cards: [first, second])
        let workspace = WorkspaceDocument(boards: [board])
        #expect(NotesProjection.entries(workspace: workspace, query: "draft proposal").map { $0.card.id } == [first.id])
        #expect(NotesProjection.entries(workspace: workspace, query: "CAFE").map { $0.card.id } == [first.id])
        #expect(NotesProjection.entries(workspace: workspace, query: "topic=route").map { $0.card.id } == [second.id])
        #expect(NotesProjection.entries(workspace: workspace, query: "architecture").map { $0.card.id } == [second.id])
        #expect(NotesProjection.entries(workspace: workspace, query: "draft route").isEmpty)
        #expect(NotesProjection.entries(workspace: workspace, query: "   ").count == 2)
        #expect(workspace.boards == [board])
    }

    @Test func titleSortIsNaturalStableAndDoesNotBecomeSpatialLayout() {
        let a = ClueCard(header: "Note 10", position: MapPoint(x: -500, y: 10), isNote: true)
        let b = ClueCard(header: "Note 2", position: MapPoint(x: 900, y: -300), isNote: true)
        let firstTwin = ClueCard(header: "Twin", position: MapPoint(x: 0, y: -500), isNote: true)
        let secondTwin = ClueCard(header: "Twin", position: MapPoint(x: -900, y: 600), isNote: true)
        let first = ClueBoard(name: "First", cards: [a, b, firstTwin])
        let second = ClueBoard(name: "Second", cards: [secondTwin])
        let workspace = WorkspaceDocument(boards: [first, second])
        let original = NotesProjection.entries(workspace: workspace)
        let sorted = NotesProjection.entries(workspace: workspace, sort: .title)
        #expect(original.map { $0.card.id } == [a.id, b.id, firstTwin.id, secondTwin.id])
        #expect(sorted.map { $0.card.id } == [b.id, a.id, firstTwin.id, secondTwin.id])
        #expect(workspace.boards == [first, second])
        #expect(workspace.boards[0].cards[0].position == MapPoint(x: -500, y: 10))
    }
}
