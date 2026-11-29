import Foundation
import Testing
import ClueMapCore

struct NotesModeMigrationTests {
    @Test func schemaEightDefaultsToWhiteboardAndKeepsItsOriginalBytesAndContent() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageID = UUID().uuidString.lowercased() + ".png"
        let first = ClueCard(header: "Existing", content: [ContentBlock(kind: .link, text: "Reference", url: "https://preview.example.test/context", linkDisplayMode: .preview)],
                             details: [ContentBlock(kind: .image, assetID: imageID)], position: MapPoint(x: -900, y: 300), isDetailsExpanded: true,
                             width: 480, height: 240)
        let second = ClueCard(header: "Related", position: MapPoint(x: 700, y: -240))
        let edge = Connection(a: first.id, b: second.id, style: .curve, aPort: .bottom, bPort: .top,
                              freeWaypoints: [MapPoint(x: -40, y: 800)])
        let board = ClueBoard(name: "Keep this Board", cards: [first, second], connections: [edge],
                              viewport: CanvasViewport(origin: MapPoint(x: -300, y: 280), magnification: 1.6))
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(WorkspaceDocument(schemaVersion: 8, selectedBoardID: board.id, boards: [board]))) as? [String: Any])
        json.removeValue(forKey: "mode")
        let oldBytes = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        let repository = WorkspaceRepository(directoryURL: directory)
        try oldBytes.write(to: repository.documentURL)
        var migrated = try #require(try await repository.load())
        #expect(migrated.schemaVersion == WorkspaceDocument.currentSchemaVersion && migrated.mode == .whiteboard)
        #expect(migrated.selectedBoardID == board.id && migrated.boards == [board])
        #expect(try Data(contentsOf: repository.documentURL) == oldBytes)
        migrated.mode = .notes
        try await repository.save(migrated)
        let reopened = try #require(try await WorkspaceRepository(directoryURL: directory).load())
        #expect(reopened == migrated && reopened.mode == .notes)
        #expect(reopened.boards == [board])
    }

    @Test func notesModeRoundTripsWithoutChangingWhichBoardOwnsDuplicateCardIDs() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = UUID()
        let first = ClueBoard(name: "A", cards: [ClueCard(id: id, header: "First", isNote: true)])
        let second = ClueBoard(name: "B", cards: [ClueCard(id: id, header: "Second", isNote: true)])
        let document = WorkspaceDocument(selectedBoardID: second.id, boards: [first, second], mode: .notes)
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(document)
        let reopened = try #require(try await WorkspaceRepository(directoryURL: directory).load())
        #expect(reopened == document)
        #expect(NotesProjection.entries(workspace: reopened).map { $0.reference } == [NoteID(boardID: first.id, cardID: id), NoteID(boardID: second.id, cardID: id)])
    }

    @Test func unknownWorkspaceModePreservesFileAndBlocksAReplacementSave() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(WorkspaceDocument())) as? [String: Any])
        json["mode"] = "unknown"
        let bytes = try JSONSerialization.data(withJSONObject: json)
        let repository = WorkspaceRepository(directoryURL: directory)
        try bytes.write(to: repository.documentURL)
        do { _ = try await repository.load(); Issue.record("Unknown mode was accepted") }
        catch { #expect(error as? WorkspaceRepositoryError == .invalidDocument("invalid or incomplete JSON")) }
        do { try await repository.save(WorkspaceDocument()); Issue.record("Protected file was overwritten") }
        catch { #expect(error as? WorkspaceRepositoryError == .protectedDocument) }
        #expect(try Data(contentsOf: repository.documentURL) == bytes)
    }

    private func testDirectory() throws -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapNotesCoreTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
