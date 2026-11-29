import CoreGraphics
import Foundation
import Testing
@testable import ClueMapCore

struct FrameAndReferencesTests {
    @Test func schemaNineDefaultsReferencesAndFramesWithoutChangingExistingBytes() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = ClueCard(header: "Preserved note", content: [ContentBlock(kind: .text, text: "Preserved contents")],
                             position: MapPoint(x: -600, y: 240), width: 420, height: 220)
        let second = ClueCard(header: "Related note")
        let edge = Connection(a: first.id, b: second.id, aPort: .right, bPort: .left)
        let board = ClueBoard(name: "Preserved board", cards: [first, second], connections: [edge])
        let document = WorkspaceDocument(schemaVersion: 9, selectedBoardID: board.id, boards: [board], mode: .notes)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
        var boards = try #require(json["boards"] as? [[String: Any]])
        var cards = try #require(boards[0]["cards"] as? [[String: Any]])
        for index in cards.indices { cards[index].removeValue(forKey: "references") }
        boards[0]["cards"] = cards
        boards[0].removeValue(forKey: "references")
        boards[0].removeValue(forKey: "frames")
        json["boards"] = boards
        let originalBytes = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        let repository = WorkspaceRepository(directoryURL: directory)
        try originalBytes.write(to: repository.documentURL)
        let loaded = try #require(try await repository.load())
        #expect(loaded.schemaVersion == WorkspaceDocument.currentSchemaVersion && loaded.mode == .notes)
        #expect(loaded.boards == [board])
        #expect(loaded.boards[0].references.isEmpty && loaded.boards[0].frames.isEmpty)
        #expect(loaded.boards[0].cards.allSatisfy { $0.references.isEmpty })
        #expect(try Data(contentsOf: repository.documentURL) == originalBytes)
        try await repository.save(loaded)
        #expect(try await WorkspaceRepository(directoryURL: directory).load() == loaded)
    }

    @Test func referencesFramesAndAllEndpointKindsRoundTripWithoutBecomingNotes() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let note = ClueCard(header: "Reference owner", references: "[1] Source article\n[2] Wiki context\n", isNote: true)
        let first = ClueFrame(title: "Evidence", position: MapPoint(x: -500, y: -240), width: 860, height: 540,
                              appearance: ConnectionAppearance(width: 3, opacity: 0.45, pattern: .longDashed))
        let second = ClueFrame(title: "Other evidence", position: MapPoint(x: 800, y: 20))
        let edges = [Connection(a: note.id, b: first.id, aPort: .top, bPort: .bottom),
                     Connection(a: first.id, b: second.id, type: .free)]
        let board = ClueBoard(name: "Research", cards: [note], connections: edges,
                              references: "Board-level sources\n", frames: [first, second])
        let document = WorkspaceDocument(selectedBoardID: board.id, boards: [board], mode: .notes)
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(document)
        let loaded = try #require(try await WorkspaceRepository(directoryURL: directory).load())
        #expect(loaded == document)
        #expect(loaded.boards[0].cards[0].references == note.references)
        #expect(NotesProjection.entries(workspace: loaded).count == 1)
        #expect(NotesProjection.entries(workspace: loaded).first?.reference.cardID == note.id)
    }

    @Test func tinyPositiveWidthsPersistAndContinueToProvideRealEndpoints() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(ClueCard.widthRange.lowerBound == Double.leastNormalMagnitude)
        let a = ClueCard(header: "Tiny", width: 8)
        let b = ClueCard(header: "Narrower", position: MapPoint(x: 300, y: 0), width: 0.001)
        let board = ClueBoard(name: "Small clues", cards: [a, b],
                              connections: [Connection(a: a.id, b: b.id, aPort: .right, bPort: .left)])
        let document = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(document)
        #expect(try await WorkspaceRepository(directoryURL: directory).load() == document)
        let nodes = [RoutingNode(id: a.id, rect: CGRect(x: 0, y: 0, width: 8, height: 100)),
                     RoutingNode(id: b.id, rect: CGRect(x: 300, y: 0, width: 0.001, height: 100))]
        let path = ObstacleRouter.route(from: a.id, to: b.id, nodes: nodes, sourcePort: .right, targetPort: .left)
        #expect(path.first == CGPoint(x: 8, y: 50) && path.last == CGPoint(x: 300, y: 50))
    }

    @Test func invalidFrameGeometryAppearanceAndEndpointIdentityProtectExistingData() async throws {
        for invalidKind in 0..<5 {
            let directory = try testDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let card = ClueCard(header: "Protected note")
            var frame = ClueFrame()
            var edges: [Connection] = []
            switch invalidKind {
            case 0: frame.width = 0
            case 1: frame.height = -20
            case 2: frame.appearance.opacity = 2
            case 3: frame.id = card.id
            default: edges = [Connection(a: card.id, b: UUID())]
            }
            let board = ClueBoard(name: "Protected", cards: [card], connections: edges, frames: [frame])
            let bytes = try JSONEncoder().encode(WorkspaceDocument(selectedBoardID: board.id, boards: [board]))
            let repository = WorkspaceRepository(directoryURL: directory)
            try bytes.write(to: repository.documentURL)
            do { _ = try await repository.load(); Issue.record("Invalid Frame document was accepted") }
            catch { #expect(error is WorkspaceRepositoryError) }
            do { try await repository.save(WorkspaceDocument()); Issue.record("Invalid Frame document was overwritten") }
            catch { #expect(error as? WorkspaceRepositoryError == .protectedDocument) }
            #expect(try Data(contentsOf: repository.documentURL) == bytes)
        }
    }

    @Test func hollowFramesNeverChangeRoutesBetweenRealCards() throws {
        let a = RoutingNode(id: UUID(), rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        let b = RoutingNode(id: UUID(), rect: CGRect(x: 600, y: 0, width: 100, height: 100))
        let frame = RoutingNode(id: UUID(), rect: CGRect(x: -200, y: -200, width: 1000, height: 500),
                                additionalObstacles: [CGRect(x: 200, y: -200, width: 200, height: 500)], isObstacle: false)
        for type in [ConnectionType.free, .anchored] {
            let edge = Connection(a: a.id, b: b.id, style: .curve, aPort: .right, bPort: .left, type: type)
            let withoutFrame = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [a, b])[edge.id])
            let withFrame = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [a, b, frame])[edge.id])
            #expect(withFrame == withoutFrame)
        }
    }

    @Test func freeFrameEndpointsConnectToContainedCardWithoutPassingThroughIt() throws {
        let frame = RoutingNode(id: UUID(), rect: CGRect(x: 0, y: 0, width: 640, height: 400), isObstacle: false)
        for rectangle in [CGRect(x: 120, y: 150, width: 100, height: 100),
                          CGRect(x: 270, y: 150, width: 100, height: 100)] {
            let card = RoutingNode(id: UUID(), rect: rectangle)
            let edge = Connection(a: frame.id, b: card.id, type: .free)
            let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [frame, card])[edge.id])
            #expect(path.points.count == 2 && path.segments.count == 1)
            #expect(onBoundary(try #require(path.points.first), frame.rect))
            #expect(onBoundary(try #require(path.points.last), card.rect))
            #expect(sampledPoints(path).allSatisfy { !card.rect.insetBy(dx: 0.001, dy: 0.001).contains($0) })
            let reverse = Connection(id: edge.id, a: card.id, b: frame.id, type: .free)
            let reversed = try #require(ObstacleRouter.connectionPaths(connections: [reverse], nodes: [card, frame])[edge.id])
            #expect(path.points == Array(reversed.points.reversed()))
        }
    }

    @Test func anchoredFramePortsRemainExactForContainedCardsAndOtherFrames() throws {
        let frame = RoutingNode(id: UUID(), rect: CGRect(x: 0, y: 0, width: 640, height: 400), isObstacle: false)
        let card = RoutingNode(id: UUID(), rect: CGRect(x: 120, y: 150, width: 100, height: 100))
        let other = RoutingNode(id: UUID(), rect: CGRect(x: 1000, y: 0, width: 640, height: 400), isObstacle: false)
        for target in [card, other] {
            for sourcePort in ConnectionPort.allCases {
                for targetPort in ConnectionPort.allCases {
                    let edge = Connection(a: frame.id, b: target.id, aPort: sourcePort, bPort: targetPort)
                    let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [frame, target])[edge.id])
                    #expect(path.points.first == portPoint(sourcePort, in: frame.rect))
                    #expect(path.points.last == portPoint(targetPort, in: target.rect))
                    #expect(!path.segments.isEmpty)
                    if target.isObstacle {
                        #expect(sampledPoints(path).allSatisfy { !target.rect.insetBy(dx: 0.001, dy: 0.001).contains($0) })
                    }
                }
            }
        }
    }

    @Test func frameConnectionsAndManualGuidesStillAvoidRealCardObstacles() throws {
        let source = RoutingNode(id: UUID(), rect: CGRect(x: 0, y: 0, width: 300, height: 220), isObstacle: false)
        let target = RoutingNode(id: UUID(), rect: CGRect(x: 900, y: 0, width: 100, height: 100))
        let blocker = RoutingNode(id: UUID(), rect: CGRect(x: 480, y: -100, width: 200, height: 400))
        let openFrame = RoutingNode(id: UUID(), rect: CGRect(x: 350, y: -400, width: 500, height: 900), isObstacle: false)
        for type in [ConnectionType.free, .anchored] {
            let guides = [MapPoint(x: 350, y: -200), MapPoint(x: 780, y: -200)]
            let edge = Connection(a: source.id, b: target.id, style: .curve, aPort: .right, bPort: .left, type: type,
                                  waypoints: type == .anchored ? guides : [], freeWaypoints: type == .free ? guides : [])
            let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [source, target, blocker, openFrame])[edge.id])
            let withoutOpenFrame = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [source, target, blocker])[edge.id])
            #expect(path == withoutOpenFrame)
            #expect(path.points.count > 2)
            #expect(sampledPoints(path).allSatisfy { !blocker.rect.insetBy(dx: 0.001, dy: 0.001).contains($0) })
            if type == .free {
                for guide in guides {
                    #expect(path.points.contains { hypot($0.x - guide.x, $0.y - guide.y) < 0.001 })
                }
            }
        }
    }

    private func sampledPoints(_ path: ConnectionPath) -> [CGPoint] {
        path.sampledPoints(stepsPerCurve: 400) + path.segments.flatMap { segment -> [CGPoint] in
            guard case .line(let from, let to) = segment else { return [] }
            return (0...400).map { step in
                let t = CGFloat(step) / 400
                return CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            }
        }
    }

    private func testDirectory() throws -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapFrameCoreTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func onBoundary(_ point: CGPoint, _ rectangle: CGRect) -> Bool {
        let tolerance: CGFloat = 0.001
        return point.x >= rectangle.minX - tolerance && point.x <= rectangle.maxX + tolerance
            && point.y >= rectangle.minY - tolerance && point.y <= rectangle.maxY + tolerance
            && (abs(point.x - rectangle.minX) < tolerance || abs(point.x - rectangle.maxX) < tolerance
                || abs(point.y - rectangle.minY) < tolerance || abs(point.y - rectangle.maxY) < tolerance)
    }

    private func portPoint(_ port: ConnectionPort, in rectangle: CGRect) -> CGPoint {
        switch port {
        case .top: CGPoint(x: rectangle.midX, y: rectangle.minY)
        case .right: CGPoint(x: rectangle.maxX, y: rectangle.midY)
        case .bottom: CGPoint(x: rectangle.midX, y: rectangle.maxY)
        case .left: CGPoint(x: rectangle.minX, y: rectangle.midY)
        }
    }
}
