import Foundation
import Testing
@testable import ClueMapCore

struct TextStyleModelTests {
    @Test func optionalTypographyRoundTripsForEveryAuthoredTextRole() throws {
        let header = TextStyle(family: "Avenir Next", size: 28, weight: .heavy)
        let body = TextStyle(size: 18, weight: .light)
        let reference = TextStyle(family: "Menlo", size: 12)
        let card = ClueCard(header: "Clue", content: [ContentBlock(kind: .text, text: "Body", textStyle: body),
            ContentBlock(kind: .link, text: "Source", url: "https://example.com", textStyle: header)],
            details: [ContentBlock(kind: .markdown, text: "**Details**", textStyle: body)],
            position: MapPoint(x: -20, y: 30), width: 230, height: 160, references: "Source notes", isNote: true,
            automaticallySizesWidth: false, headerTextStyle: header, referencesTextStyle: reference)
        let frame = ClueFrame(title: "Category", position: MapPoint(x: -60, y: -70), width: 500, height: 320,
            shape: .diamond, text: "Center text", titlePosition: .bottomCenter, titlePlacement: .inside,
            titleTextStyle: header, textStyle: body)
        let board = ClueBoard(name: "Typography", cards: [card], references: "Board sources", frames: [frame], referencesTextStyle: reference)
        let document = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
        let result = try JSONDecoder().decode(WorkspaceDocument.self, from: JSONEncoder().encode(document))
        #expect(result == document && result.boards[0].cards[0].hasValidTextStyles)
        #expect(try JSONDecoder().decode(TextStyle.self, from: JSONEncoder().encode(TextStyle())) == TextStyle())
        for weight in TextFontWeight.allCases {
            #expect(try JSONDecoder().decode(TextStyle.self, from: JSONEncoder().encode(TextStyle(weight: weight))).weight == weight)
        }
    }

    @Test func schemaTwelveAddsOnlyInheritedTypographyAndKeepsOriginalBytes() async throws {
        let card = ClueCard(header: "Stored title", content: [ContentBlock(kind: .text, text: "Stored content")],
            details: [ContentBlock(kind: .markdown, text: "# Stored details")], position: MapPoint(x: -31, y: 58),
            width: 245, height: 230, references: "Card citations", isNote: true, automaticallySizesWidth: false)
        let frame = ClueFrame(title: "Stored Frame", text: "Stored text", titlePosition: .bottomRight, titlePlacement: .inside)
        let board = ClueBoard(name: "Stored board", cards: [card], references: "Board citations", frames: [frame])
        let legacy = WorkspaceDocument(schemaVersion: 12, selectedBoardID: board.id, boards: [board], mode: .notes)
        try await directory { root in
            let file = root.appendingPathComponent(WorkspaceRepository.documentFileName)
            let original = try JSONEncoder().encode(legacy)
            try original.write(to: file)
            let repository = WorkspaceRepository(directoryURL: root)
            let loaded = try #require(try await repository.load())
            var expected = legacy; expected.schemaVersion = WorkspaceDocument.currentSchemaVersion
            #expect(loaded == expected && loaded.schemaVersion == WorkspaceDocument.currentSchemaVersion)
            #expect(loaded.boards[0].referencesTextStyle == nil && loaded.boards[0].cards[0].headerTextStyle == nil)
            #expect(loaded.boards[0].frames[0].textStyle == nil && loaded.boards[0].cards[0].content[0].textStyle == nil)
            #expect(try Data(contentsOf: file) == original)
            try await repository.save(loaded)
            #expect(try await WorkspaceRepository(directoryURL: root).load() == loaded)
        }
    }

    @Test func malformedTypographyProtectsExistingFilesAndInvalidStylesNeverEncode() async throws {
        for style in [TextStyle(size: 0), TextStyle(size: .infinity), TextStyle(size: 513), TextStyle(family: " \n ")] {
            #expect(!style.isValid)
            #expect(throws: EncodingError.self) { try JSONEncoder().encode(style) }
        }
        for style in [["size": 0] as [String: Any], ["weight": "futureWeight"], ["family": " "]] {
            try await directory { root in
                let card = ClueCard(header: "Keep contents", references: "Keep citations")
                let board = ClueBoard(name: "Keep board", cards: [card])
                var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(WorkspaceDocument(selectedBoardID: board.id, boards: [board]))) as? [String: Any])
                var boards = try #require(json["boards"] as? [[String: Any]])
                var cards = try #require(boards[0]["cards"] as? [[String: Any]])
                cards[0]["headerTextStyle"] = style; boards[0]["cards"] = cards; json["boards"] = boards
                let original = try JSONSerialization.data(withJSONObject: json)
                let file = root.appendingPathComponent(WorkspaceRepository.documentFileName)
                try original.write(to: file)
                let repository = WorkspaceRepository(directoryURL: root)
                await #expect(throws: WorkspaceRepositoryError.self) { try await repository.load() }
                await #expect(throws: WorkspaceRepositoryError.protectedDocument) { try await repository.save(WorkspaceDocument()) }
                #expect(try Data(contentsOf: file) == original)
            }
        }
    }

    private func directory(_ work: (URL) async throws -> Void) async throws {
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let root = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await work(root)
    }
}
