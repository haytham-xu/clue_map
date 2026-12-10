import Foundation
import Testing
@testable import ClueMapCore

struct TextStyleModelTests {
    @Test func optionalTypographyRoundTripsForEveryAuthoredTextRole() throws {
        let header = TextStyle(family: "Avenir Next", size: 28, weight: .heavy, color: ConnectionColor(red: 0.8, green: 0.1, blue: 0.2))
        let body = TextStyle(size: 18, weight: .light)
        let local = [TextColorRange(location: 1, length: 2, color: ConnectionColor(red: 0.2, green: 0.4, blue: 0.8))]
        let reference = TextStyle(family: "Menlo", size: 12)
        let card = ClueCard(header: "Clue", content: [ContentBlock(kind: .text, text: "Body", textStyle: body, textColorRanges: local),
            ContentBlock(kind: .link, text: "Source", url: "https://example.com", textStyle: header)],
            details: [ContentBlock(kind: .markdown, text: "**Details**", textStyle: body)],
            position: MapPoint(x: -20, y: 30), width: 230, height: 160, references: "Source notes", isNote: true,
            automaticallySizesWidth: false, headerTextStyle: header, referencesTextStyle: reference)
        let frame = ClueFrame(title: "Category", position: MapPoint(x: -60, y: -70), width: 500, height: 320,
            shape: .diamond, text: "Center text", titlePosition: .bottomCenter, titlePlacement: .inside,
            titleTextStyle: header, textStyle: body, textColorRanges: local)
        let board = ClueBoard(name: "Typography", cards: [card], references: "Board sources", frames: [frame], referencesTextStyle: reference)
        let document = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
        let result = try JSONDecoder().decode(WorkspaceDocument.self, from: JSONEncoder().encode(document))
        #expect(result == document && result.boards[0].cards[0].hasValidTextStyles)
        #expect(result.boards[0].cards[0].content[0].textColorRanges == local)
        #expect(try JSONDecoder().decode(TextStyle.self, from: JSONEncoder().encode(TextStyle())) == TextStyle())
        for weight in TextFontWeight.allCases {
            #expect(try JSONDecoder().decode(TextStyle.self, from: JSONEncoder().encode(TextStyle(weight: weight))).weight == weight)
        }
    }

    @Test func selectedColorRangesReplaceSelectionAndUseUTF16Coordinates() {
        let red = ConnectionColor(red: 1, green: 0, blue: 0)
        let blue = ConnectionColor(red: 0, green: 0, blue: 1)
        let original = [TextColorRange(location: 0, length: 6, color: red)]
        let selected = TextColorRange.replacing(original, selection: NSRange(location: 2, length: 2), with: blue, utf16Length: 6)
        #expect(selected == [
            TextColorRange(location: 0, length: 2, color: red),
            TextColorRange(location: 2, length: 2, color: blue),
            TextColorRange(location: 4, length: 2, color: red)
        ])
        #expect(TextColorRange.replacing(selected, selection: NSRange(location: 2, length: 2), with: nil, utf16Length: 6) == [
            TextColorRange(location: 0, length: 2, color: red), TextColorRange(location: 4, length: 2, color: red)
        ])
        let emoji = "A😀B"
        #expect(ClueCard.validColorRanges([TextColorRange(location: 1, length: 2, color: blue)], for: emoji))
        #expect(!ClueCard.validColorRanges([TextColorRange(location: 1, length: 4, color: blue)], for: emoji))
    }

    @Test func legacySchemaEighteenKeepsCardAlignmentDefaultsAndCurrentSchemaIsNineteen() throws {
        #expect(WorkspaceDocument.currentSchemaVersion == 19)
        let legacy = WorkspaceDocument(schemaVersion: 18, boards: [ClueBoard(name: "Legacy",
            cards: [ClueCard(header: "Title", content: [ContentBlock(kind: .text, text: "Body")])])])
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])
        var boards = try #require(object["boards"] as? [[String: Any]])
        var cards = try #require(boards[0]["cards"] as? [[String: Any]])
        var content = try #require(cards[0]["content"] as? [[String: Any]])
        content[0].removeValue(forKey: "textHorizontalAlignment")
        content[0].removeValue(forKey: "textVerticalAlignment")
        content[0].removeValue(forKey: "height")
        cards[0]["content"] = content; boards[0]["cards"] = cards; object["boards"] = boards
        let decoded = try JSONDecoder().decode(WorkspaceDocument.self,
            from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.boards[0].cards[0].content[0].textStyle?.color == nil)
        #expect(decoded.boards[0].cards[0].content[0].textColorRanges.isEmpty)
        #expect(decoded.boards[0].cards[0].content[0].textHorizontalAlignment == .left)
        #expect(decoded.boards[0].cards[0].content[0].textVerticalAlignment == .top)
        #expect(decoded.boards[0].cards[0].content[0].height == nil)
    }

    @Test func eachBlockAlignmentAndHeightRoundTripAndInvalidHeightIsRejected() throws {
        let block = ContentBlock(kind: .text, text: "Aligned", textHorizontalAlignment: .right,
            textVerticalAlignment: .bottom, height: 180)
        let decoded = try JSONDecoder().decode(ContentBlock.self, from: JSONEncoder().encode(block))
        #expect(decoded == block)
        var invalid = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(block)) as? [String: Any])
        invalid["height"] = 0
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ContentBlock.self, from: JSONSerialization.data(withJSONObject: invalid))
        }
    }

    @Test func frameColorRangesUseValidatedUTF16Coordinates() throws {
        let text = "A😀B"
        let frame = ClueFrame(shape: .roundedRectangle, text: text,
            fillColor: ConnectionColor(red: 0.8, green: 0.7, blue: 0.6),
            textColorRanges: [TextColorRange(location: 1, length: 2, color: ConnectionColor(red: 0.2, green: 0.4, blue: 0.8))])
        let encoded = try JSONEncoder().encode(frame)
        let decoded = try JSONDecoder().decode(ClueFrame.self, from: encoded)
        #expect(decoded == frame)
        #expect(ClueCard.validColorRanges(decoded.textColorRanges, for: text))
        var invalid = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        invalid["textColorRanges"] = [["location": 1, "length": 4,
            "color": ["red": 0.2, "green": 0.4, "blue": 0.8]]]
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ClueFrame.self, from: JSONSerialization.data(withJSONObject: invalid))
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
