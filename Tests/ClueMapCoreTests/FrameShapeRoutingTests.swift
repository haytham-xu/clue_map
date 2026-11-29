import CoreGraphics
import Foundation
import Testing
import ClueMapCore

struct FrameShapeRoutingTests {
    @Test func diagonalFreeEdgesTouchEllipseAndDiamondOutlinesInBothDirections() throws {
        for shape in [FrameShape.ellipse, .diamond] {
            let source = RoutingNode(id: UUID(), rect: CGRect(x: 0, y: 0, width: 200, height: 160),
                                     isObstacle: false, boundaryShape: shape)
            let target = RoutingNode(id: UUID(), rect: CGRect(x: 850, y: 370, width: 200, height: 160),
                                     isObstacle: false, boundaryShape: shape)
            let direct = ObstacleRouter.floatingBoundaryPoints(from: source, to: target)
            #expect(direct.count == 2)
            #expect(onShape(direct[0], node: source) && onShape(direct[1], node: target))
            #expect(!onRectangleCorner(direct[0], source.anchorRect))
            let edge = Connection(a: source.id, b: target.id, type: .free)
            let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [source, target])[edge.id])
            #expect(path.points == direct && path.segments.count == 1)
            assertEndpoints(path, source: source, target: target)
            let reversed = Connection(id: edge.id, a: target.id, b: source.id, type: .free)
            let reversePath = try #require(ObstacleRouter.connectionPaths(connections: [reversed], nodes: [target, source])[edge.id])
            #expect(reversePath.points == Array(path.points.reversed()))
            assertEndpoints(reversePath, source: target, target: source)
        }
    }

    @Test func detouredFreePathsSearchFromActualShapeBoundariesAndAvoidCards() throws {
        for shape in [FrameShape.ellipse, .diamond] {
            let source = RoutingNode(id: UUID(), rect: CGRect(x: 0, y: 0, width: 200, height: 160),
                                     isObstacle: false, boundaryShape: shape)
            let target = RoutingNode(id: UUID(), rect: CGRect(x: 850, y: 370, width: 200, height: 160),
                                     isObstacle: false, boundaryShape: shape)
            let obstacle = RoutingNode(id: UUID(), rect: CGRect(x: 380, y: -350, width: 170, height: 950))
            let edge = Connection(a: source.id, b: target.id, type: .free)
            let nodes = [source, obstacle, target]
            let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: nodes)[edge.id])
            #expect(path.points.count > 2)
            assertEndpoints(path, source: source, target: target)
            #expect(path.sampledPoints(stepsPerCurve: 300).allSatisfy { !obstacle.rect.insetBy(dx: 0.001, dy: 0.001).contains($0) })
            let scaffold = ObstacleRouter.freeRoute(from: source.id, to: target.id, nodes: nodes)
            #expect(onShape(try #require(scaffold.first), node: source))
            #expect(onShape(try #require(scaffold.last), node: target))
        }
    }

    @Test func guidedFreePathsAndTheirRenderedSegmentsUseShapeEndpoints() throws {
        for shape in [FrameShape.ellipse, .diamond] {
            let source = RoutingNode(id: UUID(), rect: CGRect(x: 0, y: 0, width: 200, height: 160),
                                     isObstacle: false, boundaryShape: shape)
            let target = RoutingNode(id: UUID(), rect: CGRect(x: 850, y: 370, width: 200, height: 160),
                                     isObstacle: false, boundaryShape: shape)
            let guides = [MapPoint(x: 240, y: -200), MapPoint(x: 780, y: 250)]
            let edge = Connection(a: source.id, b: target.id, type: .free, freeWaypoints: guides)
            let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [source, target])[edge.id])
            assertEndpoints(path, source: source, target: target)
            for guide in guides {
                #expect(path.sampledPoints(stepsPerCurve: 300).contains { hypot($0.x - guide.x, $0.y - guide.y) < 0.001 })
            }
        }
    }

    @Test func nestedShapeFrameEndpointsStillAvoidContainedCards() throws {
        for shape in [FrameShape.ellipse, .diamond] {
            let frame = RoutingNode(id: UUID(), rect: CGRect(x: 0, y: 0, width: 640, height: 400),
                                    isObstacle: false, boundaryShape: shape)
            for rectangle in [CGRect(x: 100, y: 110, width: 100, height: 80),
                              CGRect(x: 270, y: 160, width: 100, height: 80)] {
                let card = RoutingNode(id: UUID(), rect: rectangle)
                let edge = Connection(a: frame.id, b: card.id, type: .free)
                let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [frame, card])[edge.id])
                assertEndpoints(path, source: frame, target: card)
                #expect(path.sampledPoints(stepsPerCurve: 300).allSatisfy { !card.rect.insetBy(dx: 0.001, dy: 0.001).contains($0) })
            }
        }
    }

    @Test func cardObstaclesAndAnchoredFrameMidpointsKeepExistingBoundaries() throws {
        let sourceRect = CGRect(x: 0, y: 0, width: 200, height: 160)
        let targetRect = CGRect(x: 850, y: 370, width: 200, height: 160)
        let sourceCard = RoutingNode(id: UUID(), rect: sourceRect, boundaryShape: .ellipse)
        let targetCard = RoutingNode(id: UUID(), rect: targetRect, boundaryShape: .diamond)
        #expect(ObstacleRouter.floatingBoundaryPoints(from: sourceCard, to: targetCard)
            == ObstacleRouter.floatingBoundaryPoints(from: sourceRect, to: targetRect))
        for shape in [FrameShape.ellipse, .diamond] {
            let frame = RoutingNode(id: UUID(), rect: sourceRect, isObstacle: false, boundaryShape: shape)
            for port in ConnectionPort.allCases {
                let edge = Connection(a: frame.id, b: targetCard.id, aPort: port, bPort: .left)
                let path = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [frame, targetCard])[edge.id])
                #expect(path.points.first == midpoint(port, in: sourceRect))
                #expect(path.points.last == midpoint(.left, in: targetRect))
            }
        }
    }

    private func assertEndpoints(_ path: ConnectionPath, source: RoutingNode, target: RoutingNode) {
        #expect(path.points.first.map { onShape($0, node: source) } == true)
        #expect(path.points.last.map { onShape($0, node: target) } == true)
        let sampled = path.sampledPoints(stepsPerCurve: 300)
        #expect(sampled.first == path.points.first && sampled.last == path.points.last)
    }

    private func onShape(_ point: CGPoint, node: RoutingNode) -> Bool {
        let rectangle = node.anchorRect
        let x = abs((point.x - rectangle.midX) / (rectangle.width / 2))
        let y = abs((point.y - rectangle.midY) / (rectangle.height / 2))
        if !node.isObstacle, node.boundaryShape == .ellipse { return abs(x * x + y * y - 1) < 0.001 }
        if !node.isObstacle, node.boundaryShape == .diamond { return abs(x + y - 1) < 0.001 }
        return x <= 1.001 && y <= 1.001 && (abs(x - 1) < 0.001 || abs(y - 1) < 0.001)
    }

    private func onRectangleCorner(_ point: CGPoint, _ rectangle: CGRect) -> Bool {
        abs(abs(point.x - rectangle.midX) - rectangle.width / 2) < 0.001
            && abs(abs(point.y - rectangle.midY) - rectangle.height / 2) < 0.001
    }

    private func midpoint(_ port: ConnectionPort, in rectangle: CGRect) -> CGPoint {
        switch port {
        case .top: CGPoint(x: rectangle.midX, y: rectangle.minY)
        case .right: CGPoint(x: rectangle.maxX, y: rectangle.midY)
        case .bottom: CGPoint(x: rectangle.midX, y: rectangle.maxY)
        case .left: CGPoint(x: rectangle.minX, y: rectangle.midY)
        }
    }
}
