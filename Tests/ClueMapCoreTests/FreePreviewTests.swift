import CoreGraphics
import Testing
@testable import ClueMapCore

struct FreePreviewTests {
    @Test func clearFreeWireFollowsMovedMidpointImmediatelyWithoutMovingEndpoints() throws {
        let first = CGPoint(x: 120, y: 60), last = CGPoint(x: 600, y: 60)
        let original = ConnectionPath(points: [first, last], segments: [.line(from: first, to: last)])
        let target = CGPoint(x: 380, y: 180)
        let preview = try #require(ObstacleRouter.freePreviewPath(path: original, from: CGPoint(x: 360, y: 60), to: target,
            obstacles: [CGRect(x: 0, y: 0, width: 120, height: 120), CGRect(x: 600, y: 0, width: 120, height: 120)]))
        #expect(preview.points.first == first && preview.points.last == last)
        #expect(preview.sampledPoints(stepsPerCurve: 100).contains { hypot($0.x - target.x, $0.y - target.y) < 0.001 })
        #expect(preview.segments.contains { if case .cubic = $0 { return true }; return false })
        #expect(original.points == [first, last])
    }

    @Test func movingAnExistingGuidePreservesItsNeighborAndRejectsUnsafeDeformation() throws {
        let a = CGPoint(x: 120, y: 60), guide = CGPoint(x: 260, y: 180), other = CGPoint(x: 460, y: 180), b = CGPoint(x: 600, y: 60)
        let original = ConnectionPath(points: [a, guide, other, b], segments: [
            .cubic(from: a, control1: CGPoint(x: 180, y: 60), control2: CGPoint(x: 210, y: 180), to: guide),
            .line(from: guide, to: other),
            .cubic(from: other, control1: CGPoint(x: 510, y: 180), control2: CGPoint(x: 550, y: 60), to: b)
        ])
        let destination = CGPoint(x: 280, y: 230)
        let preview = try #require(ObstacleRouter.freePreviewPath(path: original, from: guide, to: destination, obstacles: []))
        let samples = preview.sampledPoints(stepsPerCurve: 100)
        #expect(samples.contains { hypot($0.x - destination.x, $0.y - destination.y) < 0.001 })
        #expect(samples.contains { hypot($0.x - other.x, $0.y - other.y) < 0.001 })
        #expect(preview.points.first == a && preview.points.last == b)
        #expect(ObstacleRouter.freePreviewPath(path: original, from: guide, to: destination,
            obstacles: [CGRect(x: 275, y: 225, width: 10, height: 10)]) == nil)
        #expect(ObstacleRouter.freePreviewPath(path: original, from: guide, to: CGPoint(x: CGFloat.infinity, y: 0), obstacles: []) == nil)
        #expect(ObstacleRouter.freePreviewPath(path: original, from: a, to: destination, obstacles: []) == nil)
    }
}
