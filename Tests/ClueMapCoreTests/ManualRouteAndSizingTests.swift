import CoreGraphics
import Foundation
import Testing
@testable import ClueMapCore

struct ManualRouteAndSizingTests {
    private let a = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let obstruction = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    private var nodes: [RoutingNode] {
        [RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 120, height: 120)),
         RoutingNode(id: b, rect: CGRect(x: 600, y: 0, width: 120, height: 120)),
         RoutingNode(id: obstruction, rect: CGRect(x: 260, y: -60, width: 140, height: 250))]
    }

    @Test func freeControlPointIsHonoredAndCanShortenAnAutomaticArch() throws {
        let automatic = Connection(a: a, b: b, type: .free)
        let original = try #require(ObstacleRouter.connectionPaths(connections: [automatic], nodes: nodes)[automatic.id])
        var edited = automatic
        let guide = MapPoint(x: 430, y: -70)
        edited.freeWaypoints = [guide]
        let controlled = try #require(ObstacleRouter.connectionPaths(connections: [edited], nodes: nodes)[edited.id])
        let samples = controlled.sampledPoints(stepsPerCurve: 120)
        #expect(samples.contains { hypot($0.x - guide.x, $0.y - guide.y) < 0.001 })
        #expect(controlled.segments.contains { if case .cubic = $0 { return true }; return false })
        #expect(length(controlled) < length(original))
        assertClear(controlled)
        var reversed = edited
        reversed.a = b; reversed.b = a; reversed.freeWaypoints.reverse()
        let backward = try #require(ObstacleRouter.connectionPaths(connections: [reversed], nodes: nodes.reversed())[edited.id])
        let reverseSamples = Array(backward.sampledPoints(stepsPerCurve: 120).reversed())
        #expect(samples.count == reverseSamples.count)
        #expect(zip(samples, reverseSamples).allSatisfy { pair in hypot(pair.0.x - pair.1.x, pair.0.y - pair.1.y) < 0.001 })
    }

    @Test func allSafeManualGuidesAreHonoredEvenInsidePreferredClearance() throws {
        let guides = [MapPoint(x: 220, y: 240), MapPoint(x: 330, y: 198)]
        let free = Connection(a: a, b: b, type: .free, freeWaypoints: guides)
        let curve = try #require(ObstacleRouter.connectionPaths(connections: [free], nodes: nodes)[free.id])
        for guide in guides {
            #expect(curve.sampledPoints(stepsPerCurve: 120).contains { hypot($0.x - guide.x, $0.y - guide.y) < 0.001 })
        }
        assertClear(curve)
        let anchored = Connection(a: a, b: b, aPort: .right, bPort: .left, waypoints: guides)
        let points = try #require(ObstacleRouter.routes(connections: [anchored], nodes: nodes)[anchored.id])
        for guide in guides {
            #expect(zip(points, points.dropFirst()).contains { first, last in
                abs(first.x - last.x) < 0.001 && abs(guide.x - first.x) < 0.001
                    && guide.y >= min(first.y, last.y) && guide.y <= max(first.y, last.y)
                || abs(first.y - last.y) < 0.001 && abs(guide.y - first.y) < 0.001
                    && guide.x >= min(first.x, last.x) && guide.x <= max(first.x, last.x)
            })
        }
    }

    @Test func blockedFreeGuidesRemainSafeAndEachTypeRetainsIndependentGuides() throws {
        var free = Connection(a: a, b: b, type: .free, waypoints: [MapPoint(x: 330, y: 500)],
                              freeWaypoints: [MapPoint(x: 330, y: 60)])
        let blocked = try #require(ObstacleRouter.connectionPaths(connections: [free], nodes: nodes)[free.id])
        assertClear(blocked)
        var clean = free; clean.freeWaypoints = []; clean.waypoints = []
        var anchoredOnly = clean; anchoredOnly.waypoints = free.waypoints
        #expect(ObstacleRouter.connectionPaths(connections: [clean], nodes: nodes)[free.id]
                == ObstacleRouter.connectionPaths(connections: [anchoredOnly], nodes: nodes)[free.id])
        free.type = .anchored; free.aPort = .right; free.bPort = .left
        let before = ObstacleRouter.connectionPaths(connections: [free], nodes: nodes)[free.id]
        free.freeWaypoints = [MapPoint(x: 330, y: -500)]
        #expect(ObstacleRouter.connectionPaths(connections: [free], nodes: nodes)[free.id] == before)
    }

    @Test func commitMergesDownLeftDownAndRemovesTheRedundantControls() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 40), CGPoint(x: -5, y: 40),
                      CGPoint(x: -5, y: 120), CGPoint(x: 140, y: 120), CGPoint(x: 140, y: 160)]
        let guides = PolylineEditing.normalizedWaypoints(points: points, sourcePort: .bottom, targetPort: .top)
        #expect(guides == [MapPoint(x: 0, y: 120), MapPoint(x: 140, y: 120)])
        let full = [points[0]] + guides.map { CGPoint(x: $0.x, y: $0.y) } + [points.last!]
        #expect(full.first == points.first && full.last == points.last)
        #expect(full[1].x == full[0].x && full[1].y > full[0].y)
        #expect(full[full.count - 2].x == full.last!.x && full[full.count - 2].y < full.last!.y)
    }

    @Test func collapseCannotShiftAnEndpointOrEraseARequiredOppositeTurn() {
        let endpointDifference = [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 40),
                                  CGPoint(x: 5, y: 40), CGPoint(x: 5, y: 160)]
        #expect(PolylineEditing.normalizedWaypoints(points: endpointDifference, sourcePort: .bottom, targetPort: .top)
                == [MapPoint(x: 0, y: 40), MapPoint(x: 5, y: 40)])
        let hairpin = [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 80), CGPoint(x: 5, y: 80),
                       CGPoint(x: 5, y: 40), CGPoint(x: 100, y: 40), CGPoint(x: 100, y: 0)]
        #expect(PolylineEditing.normalizedWaypoints(points: hairpin, sourcePort: .bottom, targetPort: .bottom).count == 4)
        #expect(PolylineEditing.normalizedFreeWaypoints([MapPoint(x: 20, y: 20), MapPoint(x: 22, y: 21),
                                                         MapPoint(x: 40, y: 40), MapPoint(x: 60, y: 60)])
                == [MapPoint(x: 20, y: 20), MapPoint(x: 60, y: 60)])
    }

    @Test func videoManualSizeAndFreeGuidesRoundTripWithoutSourcePaths() throws {
        let assetID = UUID().uuidString.lowercased() + ".mov"
        let card = ClueCard(header: "", content: [ContentBlock(kind: .video, assetID: assetID)], width: 600, height: 400)
        #expect(try JSONDecoder().decode(ClueCard.self, from: JSONEncoder().encode(card)) == card)
        let edge = Connection(a: a, b: b, type: .free, waypoints: [MapPoint(x: 10, y: 20)],
                              freeWaypoints: [MapPoint(x: 300, y: -70)])
        #expect(try JSONDecoder().decode(Connection.self, from: JSONEncoder().encode(edge)) == edge)
        var cardJSON = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(card)) as? [String: Any])
        cardJSON.removeValue(forKey: "height")
        let legacyCard = try JSONDecoder().decode(ClueCard.self, from: JSONSerialization.data(withJSONObject: cardJSON))
        #expect(legacyCard.height == nil && legacyCard.width == card.width)
        var edgeJSON = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(edge)) as? [String: Any])
        edgeJSON.removeValue(forKey: "freeWaypoints")
        #expect(try JSONDecoder().decode(Connection.self, from: JSONSerialization.data(withJSONObject: edgeJSON)).freeWaypoints.isEmpty)
    }

    @Test func schemaSixMigratesAndMalformedManualGeometryIsProtected() async throws {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapTests")
        let directory = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let card = ClueCard(id: a, header: "Legacy")
        let other = ClueCard(id: b, header: "Other")
        let edge = Connection(a: a, b: b, aPort: .right, bPort: .left)
        let board = ClueBoard(name: "Old board", cards: [card, other], connections: [edge])
        let old = WorkspaceDocument(schemaVersion: 6, selectedBoardID: board.id, boards: [board])
        let bytes = try JSONEncoder().encode(old)
        let file = directory.appendingPathComponent(WorkspaceRepository.documentFileName)
        try bytes.write(to: file)
        let repository = WorkspaceRepository(directoryURL: directory)
        let loaded = try #require(try await repository.load())
        #expect(loaded.schemaVersion == WorkspaceDocument.currentSchemaVersion)
        #expect(loaded.boards == old.boards && loaded.boards[0].cards[0].height == nil)
        #expect(try Data(contentsOf: file) == bytes)
        var malformed = loaded
        malformed.boards[0].cards[0].height = 0
        do { try await repository.save(malformed); Issue.record("Invalid height saved") } catch {}
        malformed = loaded; malformed.boards[0].connections[0].freeWaypoints = [MapPoint(x: .infinity, y: 0)]
        do { try await repository.save(malformed); Issue.record("Invalid Free guide saved") } catch {}
        #expect(try Data(contentsOf: file) == bytes)
    }

    private func length(_ path: ConnectionPath) -> CGFloat {
        let points = path.sampledPoints(stepsPerCurve: 120)
        return zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    private func assertClear(_ path: ConnectionPath) {
        let points = path.sampledPoints(stepsPerCurve: 180)
        #expect(points.allSatisfy { point in !nodes.contains { $0.rect.insetBy(dx: 0.001, dy: 0.001).contains(point) } })
    }
}
