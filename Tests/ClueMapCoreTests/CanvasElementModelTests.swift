import Foundation
import Testing
import ClueMapCore

struct CanvasElementModelTests {
    @Test func onlyOptedInCardsAppearAsNotesAndMarkdownRemainsSearchable() {
        let clue = ClueCard(header: "Canvas-only clue", content: [ContentBlock(kind: .text, text: "Hidden from Notes")])
        let source = "# Markdown note\n\nA **decision** with supporting context."
        let note = ClueCard(header: "", content: [ContentBlock(kind: .markdown, text: source)],
                            position: MapPoint(x: -240, y: 680), width: 470, height: 230, isNote: true)
        let board = ClueBoard(name: "Research", cards: [clue, note])
        let document = WorkspaceDocument(boards: [board])
        #expect(!clue.isNote && clue.automaticallySizesWidth)
        #expect(NotesProjection.entries(workspace: document).map { $0.card.id } == [note.id])
        #expect(NotesProjection.entries(workspace: document, query: "decision").first?.card == note)
        #expect(NotesProjection.entries(workspace: document, query: "Hidden").isEmpty)
        #expect(NotesProjection.title(for: note) == "# Markdown note")
        #expect(NotesProjection.excerpt(for: note).contains("decision"))
        #expect(document.boards[0] == board && note.content[0].text == source)
    }

    @Test func legacyCardsAndFramesPreserveWidthsContentAndFileBytesDuringMigration() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let card = ClueCard(header: "Existing clue", content: [ContentBlock(kind: .text, text: "Keep this text")],
                            position: MapPoint(x: -610, y: 210), width: 440, height: 240,
                            references: "Original source", automaticallySizesWidth: false)
        let frame = ClueFrame(title: "Existing rectangle", position: MapPoint(x: -800, y: -50))
        let board = ClueBoard(name: "Existing board", cards: [card], frames: [frame], layerOrder: [frame.id, card.id])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(
            WorkspaceDocument(schemaVersion: 10, selectedBoardID: board.id, boards: [board]))) as? [String: Any])
        var boards = try #require(json["boards"] as? [[String: Any]])
        var cards = try #require(boards[0]["cards"] as? [[String: Any]])
        for index in cards.indices {
            cards[index].removeValue(forKey: "isNote")
            cards[index].removeValue(forKey: "automaticallySizesWidth")
        }
        var frames = try #require(boards[0]["frames"] as? [[String: Any]])
        for index in frames.indices {
            for key in ["shape", "text", "fillColor", "fillOpacity"] { frames[index].removeValue(forKey: key) }
        }
        boards[0]["cards"] = cards; boards[0]["frames"] = frames
        boards[0].removeValue(forKey: "groups"); boards[0].removeValue(forKey: "layerOrder")
        json["boards"] = boards
        let original = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        let repository = WorkspaceRepository(directoryURL: directory)
        try original.write(to: repository.documentURL)
        let migrated = try #require(try await repository.load())
        #expect(migrated.schemaVersion == WorkspaceDocument.currentSchemaVersion)
        #expect(migrated.boards == [board])
        #expect(!migrated.boards[0].cards[0].isNote && !migrated.boards[0].cards[0].automaticallySizesWidth)
        #expect(migrated.boards[0].groups.isEmpty)
        #expect(migrated.boards[0].frames[0].shape == .rectangle && migrated.boards[0].frames[0].fillColor == nil)
        #expect(try Data(contentsOf: repository.documentURL) == original)
        try await repository.save(migrated)
        #expect(try await WorkspaceRepository(directoryURL: directory).load() == migrated)
    }

    @Test func allShapesFillTextGroupsAndLayerOrderRoundTripWithoutReorderingNotes() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = ClueCard(header: "First note", content: [ContentBlock(kind: .markdown, text: "## Source\n- First fact")], isNote: true)
        let second = ClueCard(header: "Second note", position: MapPoint(x: 420, y: 20), isNote: true, automaticallySizesWidth: false)
        let frames = FrameShape.allCases.enumerated().map { offset, shape in
            ClueFrame(title: shape.displayName, position: MapPoint(x: Double(offset) * 150, y: -250),
                      width: 130, height: 160, shape: shape, text: "Center **text**",
                      fillColor: shape == .text ? nil : .accent, fillOpacity: 0.42)
        }
        let group = ClueGroup(memberIDs: [first.id, frames[0].id])
        let order = [second.id] + frames.map(\.id) + [first.id]
        let board = ClueBoard(name: "Elements", cards: [first, second], frames: frames, groups: [group], layerOrder: order)
        let document = WorkspaceDocument(selectedBoardID: board.id, boards: [board], mode: .notes)
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(document)
        let reopened = try #require(try await WorkspaceRepository(directoryURL: directory).load())
        #expect(reopened == document && reopened.boards[0].frames.allSatisfy(\.isValid))
        #expect(reopened.boards[0].orderedElementIDs == order)
        #expect(NotesProjection.entries(workspace: reopened).map { $0.card.id } == [first.id, second.id])
        #expect(reopened.boards[0].expandedSelection([frames[0].id]) == [first.id, frames[0].id])
    }

    @Test func normalizedRenderOrderAndGroupExpansionOnlyUseCurrentElements() {
        let a = ClueCard(header: "A"), b = ClueCard(header: "B"), c = ClueCard(header: "C")
        let frame = ClueFrame()
        let stale = UUID()
        let board = ClueBoard(name: "Selection", cards: [a, b, c], frames: [frame],
                              groups: [ClueGroup(memberIDs: [a.id, frame.id])],
                              layerOrder: [b.id, stale, b.id, frame.id])
        #expect(board.orderedElementIDs == [b.id, frame.id, a.id, c.id])
        #expect(board.expandedSelection([a.id, c.id, stale]) == [a.id, frame.id, c.id])
        #expect(board.expandedSelection([b.id]) == [b.id])
        #expect(board.expandedSelection([stale]).isEmpty)
    }

    @Test func malformedGroupsNeverReplaceTheExistingDocument() async throws {
        let a = ClueCard(header: "A"), b = ClueCard(header: "B"), c = ClueCard(header: "C")
        let d = ClueCard(header: "D")
        let groupID = UUID()
        let cases = [
            [ClueGroup(memberIDs: [a.id])],
            [ClueGroup(memberIDs: [a.id, a.id])],
            [ClueGroup(memberIDs: [a.id, UUID()])],
            [ClueGroup(memberIDs: [a.id, b.id]), ClueGroup(memberIDs: [b.id, c.id])],
            [ClueGroup(id: groupID, memberIDs: [a.id, b.id]), ClueGroup(id: groupID, memberIDs: [c.id, d.id])],
            [ClueGroup(id: a.id, memberIDs: [a.id, b.id])]
        ]
        for groups in cases {
            try await assertProtected(WorkspaceDocument(boards: [ClueBoard(name: "Invalid groups", cards: [a, b, c, d], groups: groups)]))
        }
    }

    @Test func invalidLayersAndCrossTypeIdentifiersPreserveOriginalBytes() async throws {
        let a = ClueCard(header: "A"), b = ClueCard(header: "B")
        for order in [[a.id, a.id], [a.id, UUID()]] {
            try await assertProtected(WorkspaceDocument(boards: [ClueBoard(name: "Invalid layers", cards: [a, b], layerOrder: order)]))
        }
        try await assertProtected(WorkspaceDocument(boards: [ClueBoard(name: "Conflicting identifiers", cards: [a], frames: [ClueFrame(id: a.id)])]))
    }

    @Test func invalidFillAndUnknownShapeProtectTheSavedWorkspace() async throws {
        for invalid in 0..<3 {
            var frame = ClueFrame(fillColor: .accent)
            if invalid == 0 { frame.fillOpacity = -0.01 }
            if invalid == 1 { frame.fillOpacity = 1.01 }
            if invalid == 2 { frame.fillColor?.red = 1.1 }
            #expect(!frame.isValid)
            try await assertProtected(WorkspaceDocument(boards: [ClueBoard(name: "Invalid fill", frames: [frame])]))
        }
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = WorkspaceDocument(boards: [ClueBoard(name: "Unknown shape", frames: [ClueFrame()])])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
        var boards = try #require(json["boards"] as? [[String: Any]])
        var frames = try #require(boards[0]["frames"] as? [[String: Any]])
        frames[0]["shape"] = "unsupported-shape"
        boards[0]["frames"] = frames; json["boards"] = boards
        try await assertProtectedBytes(JSONSerialization.data(withJSONObject: json), directory: directory)
    }

    private func assertProtected(_ document: WorkspaceDocument) async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await assertProtectedBytes(JSONEncoder().encode(document), directory: directory)
    }

    private func assertProtectedBytes(_ bytes: Data, directory: URL) async throws {
        let repository = WorkspaceRepository(directoryURL: directory)
        try bytes.write(to: repository.documentURL)
        do { _ = try await repository.load(); Issue.record("Malformed element document was accepted") }
        catch { #expect(error is WorkspaceRepositoryError) }
        do { try await repository.save(WorkspaceDocument()); Issue.record("Protected document was overwritten") }
        catch { #expect(error as? WorkspaceRepositoryError == .protectedDocument) }
        #expect(try Data(contentsOf: repository.documentURL) == bytes)
    }

    private func testDirectory() throws -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapElementCoreTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
