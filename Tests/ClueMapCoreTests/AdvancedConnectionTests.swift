import CoreGraphics
import Foundation
import Testing
@testable import ClueMapCore

struct AdvancedConnectionTests {
    private let a = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let obstacle = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    private var nodes: [RoutingNode] {
        [RoutingNode(id: a, rect: CGRect(x: 0, y: 0, width: 120, height: 120)),
         RoutingNode(id: b, rect: CGRect(x: 600, y: 0, width: 120, height: 120))]
    }

    @Test func freeCurveIsStraightInClearSpaceAndUsesABroadCubicAroundObstacles() throws {
        let free = Connection(a: a, b: b, style: .curve, type: .free)
        for style in ConnectionStyle.allCases {
            var edge = free; edge.style = style
            let clear = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: nodes)[edge.id])
            #expect(clear.segments.count == 1)
            guard case .line(let from, let to) = clear.segments[0] else { Issue.record("An unobstructed free curve must stay straight"); continue }
            #expect(from == CGPoint(x: 120, y: 60) && to == CGPoint(x: 600, y: 60))
        }
        let blocked = nodes + [RoutingNode(id: obstacle, rect: CGRect(x: 260, y: -60, width: 140, height: 250))]
        for style in ConnectionStyle.allCases {
            var edge = free; edge.style = style
            let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: blocked)[edge.id])
            #expect(path.segments.count == 1, "The broad detour should span the whole wire, not contain tiny rounded elbows")
            guard case .cubic(let from, _, _, let to) = path.segments[0] else { Issue.record("The obstruction requires a broad cubic"); continue }
            #expect(abs(to.x - from.x) >= 400)
            #expect(path.sampledPoints(stepsPerCurve: 120).filter { abs($0.y - 60) > 35 }.count > 60,
                    "Curvature must occupy a substantial portion of the connection")
            assertClear(path, nodes: blocked)
        }
    }

    @Test func unobstructedDiagonalFreeCurveRetainsTheCenterAxis() throws {
        let diagonal = [nodes[0], RoutingNode(id: b, rect: CGRect(x: 600, y: 220, width: 120, height: 120))]
        let edge = Connection(a: a, b: b, style: .curve, type: .free)
        let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: diagonal)[edge.id])
        #expect(path.segments.count == 1)
        guard case .line(let from, let to) = path.segments[0] else { Issue.record("Clear diagonal Free Curve bowed"); return }
        let expected = ObstacleRouter.floatingBoundaryPoints(from: diagonal[0].rect, to: diagonal[1].rect)
        #expect(from == expected[0] && to == expected[1])
        assertClear(path, nodes: diagonal)
    }

    @Test func flowingFreeDetourHandlesOppositeEndpointCorridorsAndExpandedDetails() throws {
        let target = RoutingNode(id: b, rect: CGRect(x: 1200, y: 0, width: 120, height: 120))
        let upper = RoutingNode(id: obstacle, rect: CGRect(x: 130, y: -500, width: 400, height: 600))
        let lower = RoutingNode(id: UUID(), rect: CGRect(x: 770, y: 20, width: 410, height: 580),
            additionalObstacles: [CGRect(x: 770, y: 640, width: 410, height: 100)])
        let layout = [nodes[0], target, upper, lower]
        let edge = Connection(a: a, b: b, style: .curve, type: .free)
        let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: layout)[edge.id])
        #expect(path.points.count > 2)
        #expect(path.segments.contains { if case .cubic = $0 { return true }; return false })
        #expect(path.segments.contains { segment in
            guard case .cubic(let from, _, _, let to) = segment else { return false }
            return hypot(to.x - from.x, to.y - from.y) > 150
        })
        assertClear(path, nodes: layout)
        var reverse = edge; reverse.a = b; reverse.b = a
        let backward = try #require(ObstacleRouter.connectionPaths(connections: [reverse], nodes: layout.reversed())[edge.id])
        let forwardSamples = path.sampledPoints(stepsPerCurve: 80)
        let reverseSamples = Array(backward.sampledPoints(stepsPerCurve: 80).reversed())
        #expect(forwardSamples.count == reverseSamples.count)
        for (first, second) in zip(forwardSamples, reverseSamples) {
            #expect(abs(first.x - second.x) < 0.001 && abs(first.y - second.y) < 0.001)
        }
    }

    @Test func movingTheStraightRunCreatesAnOffsetLaneWithoutMovingAnchors() throws {
        let original = [CGPoint(x: 120, y: 60), CGPoint(x: 600, y: 60)]
        let guides = PolylineEditing.movedWaypoints(points: original, segmentIndex: 0, delta: CGPoint(x: 0, y: 240),
                                                  sourcePort: .right, targetPort: .left)
        let edge = Connection(a: a, b: b, aPort: .right, bPort: .left, waypoints: guides)
        let blocked = nodes + [RoutingNode(id: obstacle, rect: CGRect(x: 260, y: -60, width: 140, height: 250))]
        let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: blocked)[edge.id])
        #expect(path.points.first == original.first && path.points.last == original.last)
        #expect(path.points.contains { abs($0.y - 300) < 0.001 })
        assertClear(path, nodes: blocked)
        var backward = edge
        backward.a = b; backward.b = a; backward.aPort = .left; backward.bPort = .right; backward.waypoints.reverse()
        let reverse = try #require(ObstacleRouter.routes(connections: [backward], nodes: blocked)[edge.id])
        #expect(reverse == Array(path.points.reversed()))
    }

    @Test func manualGuideCannotCutThroughAnotherCardAndSurvivesShapeChanges() throws {
        let blocked = nodes + [RoutingNode(id: obstacle, rect: CGRect(x: 260, y: -60, width: 140, height: 250))]
        let guides = [MapPoint(x: 132, y: 300), MapPoint(x: 588, y: 300)]
        for style in ConnectionStyle.allCases {
            let edge = Connection(a: a, b: b, style: style, aPort: .right, bPort: .left, waypoints: guides)
            let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: blocked)[edge.id])
            #expect(path.points.contains { $0.y >= 299 })
            assertClear(path, nodes: blocked)
        }
        let invalidGuide = Connection(a: a, b: b, aPort: .right, bPort: .left, waypoints: [MapPoint(x: 300, y: 50)])
        let safe = try #require(ObstacleRouter.connectionPaths(connections: [invalidGuide], nodes: blocked)[invalidGuide.id])
        assertClear(safe, nodes: blocked)
    }

    @Test func endpointMarkersAndGuidesRoundTripAndOldFieldsHaveSafeDefaults() throws {
        let edge = Connection(a: a, b: b, aPort: .right, bPort: .left,
            appearance: ConnectionAppearance(width: 3, pattern: .dotted, startMarker: .dot, endMarker: .arrow),
            waypoints: [MapPoint(x: 200, y: 300)])
        let bytes = try JSONEncoder().encode(edge)
        #expect(try JSONDecoder().decode(Connection.self, from: bytes) == edge)
        var legacy = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        legacy.removeValue(forKey: "waypoints")
        var paint = try #require(legacy["appearance"] as? [String: Any])
        paint.removeValue(forKey: "startMarker"); paint.removeValue(forKey: "endMarker")
        legacy["appearance"] = paint
        let old = try JSONDecoder().decode(Connection.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(old.waypoints.isEmpty && old.appearance.startMarker == .none && old.appearance.endMarker == .none)
        #expect(old.aPort == .right && old.bPort == .left && old.appearance.width == 3)
        paint["endMarker"] = "unknown"
        legacy["appearance"] = paint
        do {
            _ = try JSONDecoder().decode(Connection.self, from: JSONSerialization.data(withJSONObject: legacy))
            Issue.record("Unknown marker was silently accepted")
        } catch {}
    }

    private func assertClear(_ path: ConnectionPath, nodes: [RoutingNode]) {
        let rectangles = nodes.flatMap { [$0.rect] + $0.additionalObstacles }
        let samples = path.sampledPoints(stepsPerCurve: 100)
        for (a, b) in zip(samples, samples.dropFirst()) {
            for step in 1..<30 {
                let fraction = CGFloat(step) / 30
                let point = CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
                #expect(!rectangles.contains { $0.insetBy(dx: 0.001, dy: 0.001).contains(point) })
            }
        }
    }
}
