import Foundation
import Testing
@testable import ClueMapCore

struct FrameTitleModelTests {
    @Test func newFramesHaveNoNameAndAllTitlePlacementsRoundTrip() throws {
        #expect(ClueFrame().title.isEmpty)
        for position in FrameTitlePosition.allCases {
            for placement in FrameTitlePlacement.allCases {
                let frame = ClueFrame(title: "Cluster", position: MapPoint(x: -18, y: 42), width: 370, height: 210,
                    shape: .ellipse, text: "Center material", fillColor: .accent,
                    titlePosition: position, titlePlacement: placement)
                let decoded = try JSONDecoder().decode(ClueFrame.self, from: JSONEncoder().encode(frame))
                #expect(decoded == frame)
            }
        }
    }

    @Test func schemaElevenMigrationKeepsStoredNamesGeometryAndOriginalBytes() async throws {
        let frame = ClueFrame(title: "Frame", position: MapPoint(x: -18, y: 42), width: 370, height: 210,
            shape: .diamond, text: "Stored body", fillColor: .accent)
        let board = ClueBoard(name: "Existing board", references: "Existing sources", frames: [frame])
        try await withDirectory { directory in
            let document = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
            var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
            json["schemaVersion"] = 11
            var boards = try #require(json["boards"] as? [[String: Any]])
            var frames = try #require(boards[0]["frames"] as? [[String: Any]])
            frames[0].removeValue(forKey: "titlePosition"); frames[0].removeValue(forKey: "titlePlacement")
            boards[0]["frames"] = frames; json["boards"] = boards
            let original = try JSONSerialization.data(withJSONObject: json)
            let file = directory.appendingPathComponent(WorkspaceRepository.documentFileName)
            try original.write(to: file)
            let repository = WorkspaceRepository(directoryURL: directory)
            let loaded = try #require(try await repository.load())
            #expect(loaded.schemaVersion == WorkspaceDocument.currentSchemaVersion && loaded.boards[0] == board)
            #expect(loaded.boards[0].frames[0].title == "Frame")
            #expect(loaded.boards[0].frames[0].titlePosition == .topLeft && loaded.boards[0].frames[0].titlePlacement == .outside)
            #expect(try Data(contentsOf: file) == original)
            try await repository.save(loaded)
            let reopened = try #require(try await WorkspaceRepository(directoryURL: directory).load())
            #expect(reopened == loaded)
        }
    }

    @Test func unknownTitlePlacementProtectsTheExistingDocument() async throws {
        let board = ClueBoard(name: "Protected", frames: [ClueFrame(title: "Keep this name")])
        try await withDirectory { directory in
            var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(WorkspaceDocument(selectedBoardID: board.id, boards: [board]))) as? [String: Any])
            var boards = try #require(json["boards"] as? [[String: Any]])
            var frames = try #require(boards[0]["frames"] as? [[String: Any]])
            frames[0]["titlePlacement"] = "futurePlacement"
            boards[0]["frames"] = frames; json["boards"] = boards
            let original = try JSONSerialization.data(withJSONObject: json)
            let file = directory.appendingPathComponent(WorkspaceRepository.documentFileName)
            try original.write(to: file)
            let repository = WorkspaceRepository(directoryURL: directory)
            await #expect(throws: WorkspaceRepositoryError.self) { try await repository.load() }
            await #expect(throws: WorkspaceRepositoryError.protectedDocument) { try await repository.save(WorkspaceDocument()) }
            #expect(try Data(contentsOf: file) == original)
        }
    }

    private func withDirectory(_ work: (URL) async throws -> Void) async throws {
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await work(directory)
    }
}
