import CoreGraphics
import Foundation
import Testing
@testable import ClueMapCore

struct ConnectionStyleTests {
    private let a = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let obstacle = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

    private var clearNodes: [RoutingNode] {
        [RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 150, height: 120)),
         RoutingNode(id: b, rect: CGRect(x: 650, y: 0, width: 150, height: 120))]
    }

    @Test func clearStraightPreferenceIsOneActualLine() throws {
        let connection = Connection(a: a, b: b, style: .straight, aPort: .right, bPort: .left)
        let path = try #require(ObstacleRouter.connectionPaths(connections: [connection], nodes: clearNodes)[connection.id])
        #expect(path.segments.count == 1)
        guard case .line(let from, let to) = path.segments[0] else { Issue.record("Straight style produced a curve"); return }
        #expect(from == path.points.first && to == path.points.last)
        #expect(clearNodes[0].rect.maxX == from.x && clearNodes[1].rect.minX == to.x)
    }

    @Test func clearCurveIsVisiblyCurvedAndHitTestable() throws {
        let connection = Connection(a: a, b: b, style: .curve, aPort: .right, bPort: .left)
        let path = try #require(ObstacleRouter.connectionPaths(connections: [connection], nodes: clearNodes)[connection.id])
        #expect(path.segments.count == 1)
        guard case .cubic(let from, let c1, let c2, let to) = path.segments[0] else { Issue.record("Curve style produced no Bézier"); return }
        #expect(c1.y != from.y || c2.y != to.y)
        let samples = path.sampledPoints(stepsPerCurve: 80)
        #expect(samples.count > 20)
        #expect(samples.first == from && samples.last == to)
        #expect(samples.contains { abs($0.y - from.y) > 10 })
        assertAvoidsCards(samples, nodes: clearNodes)
    }

    @Test func stylesAvoidInterveningContainers() throws {
        let nodes = clearNodes + [RoutingNode(id: obstacle, rect: CGRect(x: 290, y: -120, width: 220, height: 420))]
        for style in ConnectionStyle.allCases {
            let connection = Connection(a: a, b: b, style: style, aPort: .right, bPort: .left)
            let path = try #require(ObstacleRouter.connectionPaths(connections: [connection], nodes: nodes)[connection.id])
            #expect(path.points.count > 2, "An obstructed route must actually detour")
            assertAvoidsCards(path.sampledPoints(stepsPerCurve: 100), nodes: nodes)
            if style == .straight || style == .polyline {
                #expect(path.segments.allSatisfy { if case .line = $0 { return true }; return false })
            }
        }
    }

    @Test func curveAndStraightGeometryRemainUndirected() throws {
        for style in ConnectionStyle.allCases {
            let edgeID = UUID()
            let forward = Connection(id: edgeID, a: a, b: b, style: style, aPort: .right, bPort: .left)
            let backward = Connection(id: edgeID, a: b, b: a, style: style, aPort: .left, bPort: .right)
            let first = try #require(ObstacleRouter.connectionPaths(connections: [forward], nodes: clearNodes)[edgeID])
            let second = try #require(ObstacleRouter.connectionPaths(connections: [backward], nodes: Array(clearNodes.reversed()))[edgeID])
            let firstSamples = first.sampledPoints(stepsPerCurve: 40)
            let secondSamples = Array(second.sampledPoints(stepsPerCurve: 40).reversed())
            #expect(firstSamples.count == secondSamples.count)
            for (lhs, rhs) in zip(firstSamples, secondSamples) {
                #expect(abs(lhs.x - rhs.x) < 0.001 && abs(lhs.y - rhs.y) < 0.001)
            }
        }
    }

    @Test func curveChecksAnObstacleNearAnOtherwiseClearStraightLine() throws {
        let nodes = clearNodes + [RoutingNode(id: obstacle, rect: CGRect(x: 320, y: 78, width: 14, height: 36))]
        let connection = Connection(a: a, b: b, style: .curve, aPort: .right, bPort: .left)
        let path = try #require(ObstacleRouter.connectionPaths(connections: [connection], nodes: nodes)[connection.id])
        assertAvoidsCards(path.sampledPoints(stepsPerCurve: 150), nodes: nodes)
    }

    @Test func styleChangesPreserveChosenTopAndBottomEndpoints() throws {
        let nodes = clearNodes + [RoutingNode(id: obstacle, rect: CGRect(x: 290, y: -120, width: 220, height: 420))]
        let start = CGPoint(x: clearNodes[0].rect.midX, y: clearNodes[0].rect.minY)
        let end = CGPoint(x: clearNodes[1].rect.midX, y: clearNodes[1].rect.maxY)
        for style in ConnectionStyle.allCases {
            let edge = Connection(a: a, b: b, style: style, aPort: .top, bPort: .bottom)
            let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: nodes)[edge.id])
            #expect(path.points.first == start && path.points.last == end)
            let samples = path.sampledPoints(stepsPerCurve: 100)
            #expect(samples.first == start && samples.last == end)
            assertAvoidsCards(samples, nodes: nodes)
        }
    }

    @Test func curvedGeometryAlsoAvoidsExpandedDetailsPanels() throws {
        let detailRect = CGRect(x: 320, y: 78, width: 14, height: 36)
        let nodes = clearNodes + [RoutingNode(id: obstacle, rect: CGRect(x: 320, y: -100, width: 14, height: 36),
                                              additionalObstacles: [detailRect])]
        let edge = Connection(a: a, b: b, style: .curve, aPort: .right, bPort: .left)
        let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: nodes)[edge.id])
        assertAvoidsCards(path.sampledPoints(stepsPerCurve: 150), nodes: nodes)
    }

    @Test func clearFreeConnectionUsesFloatingCenterAxisWithoutUnnecessaryBowing() throws {
        let nodes = [clearNodes[0], RoutingNode(id: b, rect: CGRect(x: 650, y: 210, width: 200, height: 160))]
        let edge = Connection(a: a, b: b, style: .straight, type: .free)
        let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: nodes)[edge.id])
        #expect(path.segments.count == 1)
        guard case .line(let start, let end) = path.segments[0] else { Issue.record("Clear free edge should remain straight"); return }
        #expect(start.x == nodes[0].rect.maxX)
        #expect(start.y != nodes[0].rect.midY, "A floating endpoint need not equal the side midpoint")
        #expect(end.x == nodes[1].rect.minX)
        let sourceCenter = CGPoint(x: nodes[0].rect.midX, y: nodes[0].rect.midY)
        let targetCenter = CGPoint(x: nodes[1].rect.midX, y: nodes[1].rect.midY)
        #expect(abs(cross(start, sourceCenter, targetCenter)) < 0.001)
        #expect(abs(cross(end, sourceCenter, targetCenter)) < 0.001)
        assertAvoidsCards(path.sampledPoints(), nodes: nodes)
    }

    @Test func interruptedFreeConnectionIsCurvedAndAvoidsAnInterveningCard() throws {
        let nodes = clearNodes + [RoutingNode(id: obstacle, rect: CGRect(x: 290, y: -120, width: 220, height: 420))]
        let edge = Connection(a: a, b: b, style: .straight, type: .free)
        let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: nodes)[edge.id])
        #expect(path.points.count > 2)
        #expect(path.segments.contains { if case .cubic = $0 { return true }; return false })
        assertAvoidsCards(path.sampledPoints(stepsPerCurve: 150), nodes: nodes)
    }

    @Test func freeConnectionAvoidsDiagonalSkinnyObstaclesAndDetailPanels() throws {
        let target = RoutingNode(id: b, rect: CGRect(x: 650, y: 210, width: 200, height: 160))
        let cases = [
            RoutingNode(id: obstacle, rect: CGRect(x: 330, y: 125, width: 2, height: 30)),
            RoutingNode(id: obstacle, rect: CGRect(x: 300, y: -100, width: 190, height: 90),
                additionalObstacles: [CGRect(x: 300, y: 30, width: 190, height: 250)])
        ]
        for obstruction in cases {
            let nodes = [clearNodes[0], target, obstruction]
            let edge = Connection(a: a, b: b, style: .straight, type: .free)
            let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: nodes)[edge.id])
            #expect(path.points.count > 2)
            #expect(path.segments.contains { if case .cubic = $0 { return true }; return false })
            assertAvoidsCards(path.sampledPoints(stepsPerCurve: 180), nodes: nodes)
        }
    }

    @Test func freeConnectionReroutesForDetailsButDoesNotChangeStoredFixedPorts() throws {
        var nodes = clearNodes
        let edge = Connection(a: a, b: b, style: .straight, aPort: .top, bPort: .bottom, type: .free)
        let clear = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: nodes)[edge.id])
        #expect(clear.points.first == CGPoint(x: nodes[0].rect.maxX, y: nodes[0].rect.midY))
        nodes[0].additionalObstacles = [CGRect(x: 170, y: 10, width: 200, height: 180)]
        let expanded = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: nodes)[edge.id])
        #expect(expanded != clear)
        assertAvoidsCards(expanded.sampledPoints(stepsPerCurve: 180), nodes: nodes)
        #expect(edge.aPort == .top && edge.bPort == .bottom)
        var restored = edge
        restored.type = .anchored
        restored.style = .curve
        let fixed = try #require(ObstacleRouter.connectionPaths(connections: [restored], nodes: clearNodes)[edge.id])
        #expect(fixed.points.first == CGPoint(x: nodes[0].rect.midX, y: nodes[0].rect.minY))
        #expect(fixed.points.last == CGPoint(x: nodes[1].rect.midX, y: nodes[1].rect.maxY))
    }

    @Test func freeDetourAndItsCurvesAreUndirected() throws {
        let nodes = clearNodes + [RoutingNode(id: obstacle, rect: CGRect(x: 290, y: -120, width: 220, height: 420))]
        let id = UUID()
        let forward = Connection(id: id, a: a, b: b, style: .straight, type: .free)
        let backward = Connection(id: id, a: b, b: a, style: .straight, type: .free)
        let first = try #require(ObstacleRouter.connectionPaths(connections: [forward], nodes: nodes)[id])
        let second = try #require(ObstacleRouter.connectionPaths(connections: [backward], nodes: Array(nodes.reversed()))[id])
        let left = first.sampledPoints(stepsPerCurve: 80)
        let right = Array(second.sampledPoints(stepsPerCurve: 80).reversed())
        #expect(left.count == right.count)
        for (lhs, rhs) in zip(left, right) {
            #expect(abs(lhs.x - rhs.x) < 0.001 && abs(lhs.y - rhs.y) < 0.001)
        }
    }

    private func cross(_ point: CGPoint, _ from: CGPoint, _ to: CGPoint) -> CGFloat {
        (point.x - from.x) * (to.y - from.y) - (point.y - from.y) * (to.x - from.x)
    }

    private func assertAvoidsCards(_ points: [CGPoint], nodes: [RoutingNode]) {
        for (from, to) in zip(points, points.dropFirst()) {
            for rect in nodes.flatMap({ [$0.rect] + $0.additionalObstacles }) {
                // Independent dense sampling also checks the visible Bézier's
                // in-between positions, not merely its routing corner scaffold.
                for sample in 1..<20 {
                    let t = CGFloat(sample) / 20
                    let point = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
                    #expect(!rect.insetBy(dx: 0.001, dy: 0.001).contains(point))
                }
            }
        }
    }
}
