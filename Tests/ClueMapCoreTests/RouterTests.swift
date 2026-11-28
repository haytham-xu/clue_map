import CoreGraphics
import XCTest
@testable import ClueMapCore

final class RouterTests: XCTestCase {
    private let a = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let c = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

    func testDirectConnectionAttachesToBoundaries() {
        let nodes = [
            RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 100, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 400, y: 0, width: 100, height: 100))
        ]
        let path = ObstacleRouter.route(from: a, to: b, nodes: nodes)
        XCTAssertEqual(path, [CGPoint(x: 100, y: 50), CGPoint(x: 400, y: 50)])
        assertValid(path, from: nodes[0], to: nodes[1], nodes: nodes)
    }

    func testInterveningCardIsTrulyAvoidedRatherThanHidden() {
        let nodes = [
            RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 120, height: 140)),
            RoutingNode(id: b, rect: CGRect(x: 600, y: 0, width: 120, height: 140)),
            RoutingNode(id: c, rect: CGRect(x: 260, y: -80, width: 160, height: 300))
        ]
        let path = ObstacleRouter.route(from: a, to: b, nodes: nodes)
        XCTAssertGreaterThan(path.count, 2)
        assertValid(path, from: nodes[0], to: nodes[1], nodes: nodes)
        XCTAssertTrue(path.contains { $0.y <= -92 || $0.y >= 232 })
    }

    func testDetailsExpansionChangesPathAndAvoidsNewBounds() {
        var nodes = [
            RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 100, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 500, y: 0, width: 100, height: 100)),
            RoutingNode(id: c, rect: CGRect(x: 220, y: 20, width: 110, height: 15))
        ]
        let collapsed = ObstacleRouter.route(from: a, to: b, nodes: nodes)
        XCTAssertEqual(collapsed.count, 2)
        nodes[2].rect.size.height = 240
        let expanded = ObstacleRouter.route(from: a, to: b, nodes: nodes)
        XCTAssertNotEqual(collapsed, expanded)
        assertValid(expanded, from: nodes[0], to: nodes[1], nodes: nodes)
        nodes[2].rect.origin.y = 280
        let moved = ObstacleRouter.route(from: a, to: b, nodes: nodes)
        XCTAssertEqual(moved, collapsed)
    }

    func testUndirectedConnectionAndNodeOrderHaveIdenticalGeometry() {
        let nodes = [
            RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 100, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 500, y: 80, width: 100, height: 160)),
            RoutingNode(id: c, rect: CGRect(x: 220, y: -30, width: 150, height: 300))
        ]
        let forward = ObstacleRouter.route(from: a, to: b, nodes: nodes)
        let backward = ObstacleRouter.route(from: b, to: a, nodes: Array(nodes.reversed()))
        XCTAssertEqual(forward, Array(backward.reversed()))
        XCTAssertEqual(forward, ObstacleRouter.route(from: a, to: b, nodes: Array(nodes.reversed())))
    }

    func testManyConnectionsShareChosenDotWithoutRedistributing() {
        let origin = RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 120, height: 400))
        var nodes = [origin]
        var connections: [Connection] = []
        for index in 0..<8 {
            let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index + 2))!
            nodes.append(RoutingNode(id: id, rect: CGRect(x: 480, y: CGFloat(index) * 80 - 100, width: 100, height: 48)))
            connections.append(Connection(a: a, b: id, aPort: .right, bPort: .left))
        }
        let paths = ObstacleRouter.routes(connections: connections, nodes: nodes)
        XCTAssertEqual(paths.count, connections.count)
        var firstPoints: Set<String> = []
        for connection in connections {
            let path = try! XCTUnwrap(paths[connection.id])
            let target = try! XCTUnwrap(nodes.first { $0.id == connection.b })
            assertValid(path, from: origin, to: target, nodes: nodes)
            if let first = path.first { firstPoints.insert("\(first.x),\(first.y)") }
        }
        XCTAssertEqual(firstPoints.count, 1)
        XCTAssertEqual(paths[connections[0].id]?.first, CGPoint(x: 120, y: 200))
        let originalPath = ObstacleRouter.routes(connections: [connections[0]], nodes: nodes)[connections[0].id]
        XCTAssertEqual(paths[connections[0].id], originalPath)
        let reordered = ObstacleRouter.routes(connections: Array(connections.reversed()), nodes: Array(nodes.reversed()))
        XCTAssertEqual(paths, reordered)
    }

    func testEveryUserChosenPortCombinationKeepsExactMidpoints() {
        let nodes = [
            RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 120, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 440, y: 180, width: 160, height: 140))
        ]
        for sourcePort in ConnectionPort.allCases {
            for targetPort in ConnectionPort.allCases {
                let path = ObstacleRouter.route(from: a, to: b, nodes: nodes, sourcePort: sourcePort, targetPort: targetPort)
                XCTAssertEqual(path.first, midpoint(sourcePort, nodes[0].anchorRect))
                XCTAssertEqual(path.last, midpoint(targetPort, nodes[1].anchorRect))
                assertValid(path, from: nodes[0], to: nodes[1], nodes: nodes)
                let reversed = ObstacleRouter.route(from: b, to: a, nodes: Array(nodes.reversed()), sourcePort: targetPort, targetPort: sourcePort)
                XCTAssertEqual(path, Array(reversed.reversed()))
            }
        }
    }

    func testMovingNeighbourAcrossSourceNeverSwitchesChosenSide() {
        var nodes = [
            RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 120, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 440, y: 180, width: 160, height: 140))
        ]
        let edge = Connection(a: a, b: b, aPort: .right, bPort: .bottom)
        let initial = ObstacleRouter.routes(connections: [edge], nodes: nodes)[edge.id]
        nodes[1].rect.origin = CGPoint(x: -440, y: -300)
        let moved = try! XCTUnwrap(ObstacleRouter.routes(connections: [edge], nodes: nodes)[edge.id])
        XCTAssertEqual(moved.first, initial?.first)
        XCTAssertEqual(moved.first, midpoint(.right, nodes[0].rect))
        XCTAssertEqual(moved.last, midpoint(.bottom, nodes[1].rect))
        assertValid(moved, from: nodes[0], to: nodes[1], nodes: nodes)
    }

    func testExpandedDetailsAreAvoidedWithoutMovingBottomAnchor() {
        var nodes = [
            RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 100, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 500, y: 0, width: 100, height: 100)),
            RoutingNode(id: c, rect: CGRect(x: 220, y: -120, width: 110, height: 80))
        ]
        let edge = Connection(a: a, b: b, aPort: .bottom, bPort: .left)
        let collapsed = try! XCTUnwrap(ObstacleRouter.routes(connections: [edge], nodes: nodes)[edge.id])
        nodes[0].additionalObstacles = [CGRect(x: 0, y: 124, width: 100, height: 200)]
        nodes[2].additionalObstacles = [CGRect(x: 220, y: -16, width: 110, height: 220)]
        let expanded = try! XCTUnwrap(ObstacleRouter.routes(connections: [edge], nodes: nodes)[edge.id])
        XCTAssertNotEqual(collapsed, expanded)
        XCTAssertEqual(expanded.first, collapsed.first)
        XCTAssertEqual(expanded.last, collapsed.last)
        XCTAssertEqual(expanded.first, CGPoint(x: 50, y: 100))
        assertValid(expanded, from: nodes[0], to: nodes[1], nodes: nodes)
        XCTAssertFalse(nodes[0].additionalObstacles[0].contains(expanded[0]))
    }

    func testTightOrOverlappingGeometryNeverSubstitutesAnotherPort() {
        let nodes = [
            RoutingNode(id: a, rect: CGRect(x: 100, y: 100, width: 100, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 80, y: 80, width: 200, height: 200))
        ]
        let path = ObstacleRouter.route(from: a, to: b, nodes: nodes, sourcePort: .right, targetPort: .top)
        XCTAssertEqual(path.first, CGPoint(x: 200, y: 150))
        XCTAssertEqual(path.last, CGPoint(x: 180, y: 80))
        XCTAssertTrue(path.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }

    func testConnectionWithoutPortsUsesFloatingTypeInsteadOfPendingScaffold() {
        let nodes = [
            RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 100, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 500, y: 0, width: 100, height: 100))
        ]
        let edge = Connection(a: a, b: b)
        XCTAssertEqual(edge.type, .free)
        XCTAssertEqual(ObstacleRouter.routes(connections: [edge], nodes: nodes)[edge.id],
                       [CGPoint(x: 100, y: 50), CGPoint(x: 500, y: 50)])
        XCTAssertNil(edge.aPort)
        XCTAssertNil(edge.bPort)
        XCTAssertFalse(edge.hasBoundPorts)
    }

    func testUserCanChangeAnchoredPortsAndRoutingUsesTheNewChoices() {
        let nodes = [
            RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 100, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 500, y: 80, width: 100, height: 100))
        ]
        var edge = Connection(a: a, b: b, style: .curve, aPort: .top, bPort: .bottom)
        let before = ObstacleRouter.routes(connections: [edge], nodes: nodes)[edge.id]
        edge.aPort = .right
        edge.bPort = .left
        let after = ObstacleRouter.routes(connections: [edge], nodes: nodes)[edge.id]
        XCTAssertNotEqual(after, before)
        XCTAssertEqual(after?.first, CGPoint(x: 100, y: 50))
        XCTAssertEqual(after?.last, CGPoint(x: 500, y: 130))
        XCTAssertEqual(edge.type, .anchored)
        XCTAssertEqual(edge.style, .curve)
    }

    func testTightTouchingLayoutFallsBackToVisibleBoundaries() {
        let nodes = [
            RoutingNode(id: a, rect: CGRect(x: 100, y: 100, width: 100, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 450, y: 300, width: 100, height: 100)),
            RoutingNode(id: c, rect: CGRect(x: 100, y: 0, width: 100, height: 100)),
            RoutingNode(id: UUID(), rect: CGRect(x: 100, y: 200, width: 100, height: 100)),
            RoutingNode(id: UUID(), rect: CGRect(x: 0, y: 100, width: 100, height: 100)),
            RoutingNode(id: UUID(), rect: CGRect(x: 200, y: 100, width: 100, height: 100))
        ]
        let path = ObstacleRouter.route(from: a, to: b, nodes: nodes)
        assertValid(path, from: nodes[0], to: nodes[1], nodes: nodes)
    }

    func testOverlapReturnsFiniteBestEffortWithoutMovingCards() {
        let nodes = [
            RoutingNode(id: a, rect: CGRect(x: 100, y: 100, width: 100, height: 100)),
            RoutingNode(id: b, rect: CGRect(x: 80, y: 80, width: 200, height: 200))
        ]
        let before = nodes.map { $0.rect }
        let path = ObstacleRouter.route(from: a, to: b, nodes: nodes)
        XCTAssertGreaterThanOrEqual(path.count, 2)
        XCTAssertTrue(path.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        XCTAssertEqual(nodes.map { $0.rect }, before)
        XCTAssertEqual(path, ObstacleRouter.route(from: a, to: b, nodes: nodes))
    }

    func testMissingSelfAndInvalidGeometryDoNotProduceBrokenRoutes() {
        let node = RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertTrue(ObstacleRouter.route(from: a, to: a, nodes: [node]).isEmpty)
        XCTAssertTrue(ObstacleRouter.route(from: a, to: b, nodes: [node]).isEmpty)
        let invalid = RoutingNode(id: b, rect: CGRect(x: CGFloat.infinity, y: 0, width: 100, height: 100))
        XCTAssertTrue(ObstacleRouter.route(from: a, to: b, nodes: [node, invalid]).isEmpty)
        XCTAssertTrue(ObstacleRouter.routes(connections: [Connection(a: a, b: b)], nodes: [node]).isEmpty)
    }

    func testRoundedCornersCannotCutThroughTightGapCards() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)]
        let touching = CGRect(x: 40, y: 0, width: 60, height: 60)
        XCTAssertEqual(ObstacleRouter.cornerRadius(at: 1, points: points, obstacles: [touching]), 0)
        let close = CGRect(x: 40, y: 3, width: 60, height: 60)
        let reduced = ObstacleRouter.cornerRadius(at: 1, points: points, obstacles: [close])
        XCTAssertGreaterThan(reduced, 2.9)
        XCTAssertLessThanOrEqual(reduced, 3.01)
        let comfortable = CGRect(x: 40, y: 12, width: 48, height: 60)
        XCTAssertEqual(ObstacleRouter.cornerRadius(at: 1, points: points, obstacles: [comfortable]), 8)
        let diagonal = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 50), CGPoint(x: 100, y: 100)]
        XCTAssertEqual(ObstacleRouter.cornerRadius(at: 1, points: diagonal, obstacles: []), 0)
        XCTAssertEqual(ObstacleRouter.cornerRadius(at: 0, points: points, obstacles: []), 0)
    }

    func testFifteenCardsCanHaveEveryPairConnected() {
        let nodes = (0..<15).map { index in
            RoutingNode(
                id: UUID(uuidString: String(format: "10000000-0000-0000-0000-%012d", index + 1))!,
                rect: CGRect(x: (index % 5) * 220, y: (index / 5) * 260, width: 120, height: 140)
            )
        }
        var connections: [Connection] = []
        for first in nodes.indices {
            for second in nodes.indices where second > first {
                connections.append(Connection(a: nodes[first].id, b: nodes[second].id, aPort: .right, bPort: .left))
            }
        }
        let started = Date()
        let paths = ObstacleRouter.routes(connections: connections, nodes: nodes)
        XCTAssertEqual(paths.count, 105)
        for connection in connections {
            let source = try! XCTUnwrap(nodes.first { $0.id == connection.a })
            let target = try! XCTUnwrap(nodes.first { $0.id == connection.b })
            assertValid(try! XCTUnwrap(paths[connection.id]), from: source, to: target, nodes: nodes)
        }
        // A generous regression ceiling for a deliberately dense graph; actual
        // frame-time validation belongs to the running native app.
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    private func midpoint(_ port: ConnectionPort, _ rect: CGRect) -> CGPoint {
        switch port {
        case .top: return CGPoint(x: rect.midX, y: rect.minY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    private func assertValid(
        _ path: [CGPoint], from source: RoutingNode, to target: RoutingNode, nodes: [RoutingNode],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertGreaterThanOrEqual(path.count, 2, file: file, line: line)
        guard let first = path.first, let last = path.last else { return }
        XCTAssertTrue(onBoundary(first, source.rect), "Source is not on its boundary", file: file, line: line)
        XCTAssertTrue(onBoundary(last, target.rect), "Target is not on its boundary", file: file, line: line)
        for (start, end) in zip(path, path.dropFirst()) {
            XCTAssertTrue(abs(start.x - end.x) < 0.001 || abs(start.y - end.y) < 0.001, file: file, line: line)
            for node in nodes {
                for rect in [node.rect] + node.additionalObstacles {
                    XCTAssertFalse(crossesInterior(start, end, rect), "A visible segment crosses card \(node.id)", file: file, line: line)
                }
            }
        }
    }

    private func onBoundary(_ point: CGPoint, _ rect: CGRect) -> Bool {
        let insideRange = point.x >= rect.minX - 0.001 && point.x <= rect.maxX + 0.001
            && point.y >= rect.minY - 0.001 && point.y <= rect.maxY + 0.001
        let edge = abs(point.x - rect.minX) < 0.001 || abs(point.x - rect.maxX) < 0.001
            || abs(point.y - rect.minY) < 0.001 || abs(point.y - rect.maxY) < 0.001
        return insideRange && edge
    }

    private func crossesInterior(_ start: CGPoint, _ end: CGPoint, _ rect: CGRect) -> Bool {
        if abs(start.y - end.y) < 0.001 {
            return start.y > rect.minY + 0.001 && start.y < rect.maxY - 0.001
                && max(min(start.x, end.x), rect.minX) < min(max(start.x, end.x), rect.maxX) - 0.001
        }
        return start.x > rect.minX + 0.001 && start.x < rect.maxX - 0.001
            && max(min(start.y, end.y), rect.minY) < min(max(start.y, end.y), rect.maxY) - 0.001
    }
}
