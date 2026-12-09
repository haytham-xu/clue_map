import CoreGraphics
import Testing
@testable import ClueMapCore

struct CanvasAlignmentTests {
    @Test func leftCenterRightAndTopCenterBottomUseTheNearestMatchingCoordinate() {
        let target = CGRect(x: 100, y: 100, width: 200, height: 160)
        let moving = CGRect(x: 0, y: 0, width: 80, height: 40)
        for (offset, expected) in [(96.0, 100.0), (156.0, 160.0), (216.0, 220.0)] {
            let result = CanvasAlignment.snap(moving: [moving], stationary: [target], delta: CGPoint(x: offset, y: 400), threshold: 6)
            #expect(result.delta.x == expected && result.delta.y == 400)
            #expect(result.guides.count == 1 && result.guides[0].start.x == result.guides[0].end.x)
        }
        for (offset, expected) in [(104.0, 100.0), (164.0, 160.0), (224.0, 220.0)] {
            let result = CanvasAlignment.snap(moving: [moving], stationary: [target], delta: CGPoint(x: 400, y: offset), threshold: 6)
            #expect(result.delta.x == 400 && result.delta.y == expected)
            #expect(result.guides.count == 1 && result.guides[0].start.y == result.guides[0].end.y)
        }
    }

    @Test func distantCardsDoNotSnapAndASelectionReceivesOnlyOneCommonDelta() {
        let moving = [CGRect(x: 0, y: 0, width: 80, height: 40), CGRect(x: 200, y: 40, width: 80, height: 40)]
        let target = CGRect(x: 100, y: 300, width: 80, height: 40)
        let near = CanvasAlignment.snap(moving: moving, stationary: [target], delta: CGPoint(x: -96, y: 10), threshold: 6)
        #expect(near.delta == CGPoint(x: -100, y: 10))
        let far = CanvasAlignment.snap(moving: moving, stationary: [target], delta: CGPoint(x: 40, y: 10), threshold: 6)
        #expect(far.delta == CGPoint(x: 40, y: 10) && far.guides.isEmpty)
    }
    @Test func resizeSnapsOnlyActiveEdgesAndKeepsTheOrigin() {
        let rect = CGRect(x: 40, y: 70, width: 157, height: 128)
        let target = CGRect(x: 200, y: 200, width: 100, height: 80)
        let both = CanvasAlignment.resize(rect: rect, stationary: [target], width: true, height: true)
        #expect(both.size == CGSize(width: 160, height: 130) && both.guides.count == 2)
        let horizontal = CanvasAlignment.resize(rect: rect, stationary: [target], width: true, height: false)
        #expect(horizontal.size == CGSize(width: 160, height: 128) && horizontal.guides.count == 1)
        let bypass = CanvasAlignment.resize(rect: rect, stationary: [target], width: true, height: true, threshold: 0)
        #expect(bypass.size == rect.size && bypass.guides.isEmpty)
        let far = CanvasAlignment.resize(rect: CGRect(x: 40, y: 70, width: 120, height: 100), stationary: [target], width: true, height: true)
        #expect(far.guides.isEmpty)
    }

}
