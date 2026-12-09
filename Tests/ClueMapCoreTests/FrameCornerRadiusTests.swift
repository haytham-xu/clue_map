import CoreGraphics
import Foundation
import Testing
@testable import ClueMapCore

struct FrameCornerRadiusTests {
    @Test func legacyFramesKeepTheirRadiusAndCustomRadiiRoundTrip() throws {
        let frame = ClueFrame(shape: .roundedRectangle, cornerRadius: 7)
        #expect(try JSONDecoder().decode(ClueFrame.self, from: JSONEncoder().encode(frame)) == frame)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(frame)) as? [String: Any])
        json.removeValue(forKey: "cornerRadius")
        let legacy = try JSONDecoder().decode(ClueFrame.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(legacy.cornerRadius == 18 && legacy.isValid)
        for radius in [0.0, 3, 10_000] { #expect(ClueFrame(cornerRadius: radius).isValid) }
        for radius in [-1.0, Double.infinity, Double.nan] { #expect(!ClueFrame(cornerRadius: radius).isValid) }
    }

    @Test func schemaThirteenMigratesInMemoryWithoutRewritingTheFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let board = ClueBoard(name: "Existing", frames: [ClueFrame(shape: .roundedRectangle)])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(
            WorkspaceDocument(schemaVersion: 13, selectedBoardID: board.id, boards: [board]))) as? [String: Any])
        var boards = try #require(json["boards"] as? [[String: Any]])
        var frames = try #require(boards[0]["frames"] as? [[String: Any]])
        frames[0].removeValue(forKey: "cornerRadius")
        boards[0]["frames"] = frames; json["boards"] = boards
        let bytes = try JSONSerialization.data(withJSONObject: json)
        let file = directory.appendingPathComponent(WorkspaceRepository.documentFileName)
        try bytes.write(to: file)
        let repository = WorkspaceRepository(directoryURL: directory)
        let loaded = try #require(try await repository.load())
        #expect(loaded.schemaVersion == WorkspaceDocument.currentSchemaVersion && loaded.boards == [board])
        #expect(try Data(contentsOf: file) == bytes)
        try await repository.save(loaded)
        #expect(try await repository.load() == loaded)
    }

    @Test func freeEndpointsFollowTheSelectedCornerRadiusAndAnchoredPortsStayFixed() throws {
        let sourceID = UUID(), targetID = UUID()
        let sourceRect = CGRect(x: 0, y: 0, width: 120, height: 60)
        let target = RoutingNode(id: targetID, rect: CGRect(x: 400, y: 200, width: 120, height: 60))
        var previous: CGPoint?
        for radius: CGFloat in [0, 7, 18, 30, 500] {
            let source = RoutingNode(id: sourceID, rect: sourceRect, isObstacle: false,
                                     boundaryShape: .roundedRectangle, cornerRadius: radius)
            let endpoints = ObstacleRouter.floatingBoundaryPoints(from: source, to: target)
            let point = try #require(endpoints.first)
            let effective = min(radius, 30)
            let inner = sourceRect.insetBy(dx: effective, dy: effective)
            let dx = max(inner.minX - point.x, 0, point.x - inner.maxX)
            let dy = max(inner.minY - point.y, 0, point.y - inner.maxY)
            #expect(abs(hypot(dx, dy) - effective) < 0.0001)
            if radius == 18 { #expect(previous != point) }
            previous = point
            let edge = Connection(a: sourceID, b: targetID, type: .free)
            let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [source, target])[edge.id])
            #expect(path.points.first == point)
            let anchored = Connection(a: sourceID, b: targetID, aPort: .right, bPort: .left)
            let fixed = try #require(ObstacleRouter.connectionPaths(connections: [anchored], nodes: [source, target])[anchored.id])
            #expect(fixed.points.first == CGPoint(x: 120, y: 30))
        }
    }
}
