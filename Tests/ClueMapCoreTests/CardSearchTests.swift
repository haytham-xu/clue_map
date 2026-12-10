import Foundation
import Testing
import ClueMapCore

struct CardSearchTests {
    @Test func scopesRemainSeparateAndUseCompositeIdentityWithoutChangingStoredOrder() {
        let id = UUID()
        let first = ClueCard(id: id, header: "Café", content: [ContentBlock(kind: .code, text: "let needle = 1")],
            details: [ContentBlock(kind: .markdown, text: "## Supporting clue")])
        let second = ClueCard(id: id, header: "Other", content: [ContentBlock(kind: .link, text: "Needle",
            url: "https://example.test/needle#section")], isNote: true)
        let a = ClueBoard(name: "A", cards: [first])
        let b = ClueBoard(name: "B", cards: [second])
        let workspace = WorkspaceDocument(selectedBoardID: a.id, boards: [a, b])
        let all = CardSearch.results(workspace: workspace, query: "NEEDLE")
        #expect(all.map(\.reference) == [NoteID(boardID: a.id, cardID: id), NoteID(boardID: b.id, cardID: id)])
        #expect(Set(all.map(\.id)).count == 2 && all.map(\.boardName) == ["A", "B"])
        #expect(CardSearch.results(workspace: workspace, boardID: a.id, query: "needle").count == 1)
        #expect(CardSearch.results(workspace: workspace, boardID: UUID(), query: "needle").isEmpty)
        #expect(CardSearch.results(workspace: workspace, query: "cafe clue").map(\.reference) == [all[0].reference])
        #expect(CardSearch.results(workspace: workspace, query: "#section").map(\.reference) == [all[1].reference])
        #expect(CardSearch.results(workspace: workspace, query: "needle missing").isEmpty)
        #expect(CardSearch.results(workspace: workspace, query: "  \n").isEmpty)
        #expect(workspace.boards == [a, b])
    }

    @Test func untitledCodeAndDetailsAreSearchableButAssetNamesAndReferencesAreNot() {
        let code = ClueCard(header: "", content: [ContentBlock(kind: .code, text: "print(\"needle\")")])
        let details = ClueCard(header: "", details: [ContentBlock(kind: .text, text: "细节线索")])
        let media = ClueCard(header: "", content: [ContentBlock(kind: .image, text: "private-name.png", assetID: "asset.png")],
            references: "private-reference")
        let board = ClueBoard(name: "Do not search board names", cards: [code, details, media])
        let workspace = WorkspaceDocument(boards: [board])
        #expect(CardSearch.results(workspace: workspace, query: "needle").first?.title == code.content[0].text)
        #expect(CardSearch.results(workspace: workspace, query: "线索").first?.title == "细节线索")
        for query in ["private-name", "asset.png", "private-reference", "board names"] {
            #expect(CardSearch.results(workspace: workspace, query: query).isEmpty)
        }
    }
}
