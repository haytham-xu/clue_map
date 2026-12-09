import Foundation
import Testing
@testable import ClueMapCore

struct FrameTextAlignmentTests {
    @Test func alignmentRoundTripsAndVersionFourteenRetainsCenteredPresentation() async throws {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let directory = root.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let frame = ClueFrame(text: "Preserved text", textHorizontalAlignment: .right, textVerticalAlignment: .bottom)
        let board = ClueBoard(name: "Preserved board", frames: [frame])
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(WorkspaceDocument(selectedBoardID: board.id, boards: [board]))
        #expect(try await repository.load()?.boards[0].frames[0] == frame)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(WorkspaceDocument(schemaVersion: 14, selectedBoardID: board.id, boards: [board]))) as? [String: Any])
        var boards = try #require(json["boards"] as? [[String: Any]])
        var frames = try #require(boards[0]["frames"] as? [[String: Any]])
        frames[0].removeValue(forKey: "textHorizontalAlignment"); frames[0].removeValue(forKey: "textVerticalAlignment")
        boards[0]["frames"] = frames; json["boards"] = boards
        let bytes = try JSONSerialization.data(withJSONObject: json)
        try bytes.write(to: repository.documentURL)
        let migrated = try #require(try await WorkspaceRepository(directoryURL: directory).load())
        #expect(migrated.schemaVersion == WorkspaceDocument.currentSchemaVersion)
        #expect(migrated.boards[0].frames[0].textHorizontalAlignment == .center)
        #expect(migrated.boards[0].frames[0].textVerticalAlignment == .center)
        #expect(migrated.boards[0].frames[0].text == frame.text && migrated.boards[0].frames[0].position == frame.position)
        #expect(try Data(contentsOf: repository.documentURL) == bytes)
    }
}
