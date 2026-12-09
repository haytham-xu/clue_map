import CoreGraphics
import Testing
import ClueMapCore

struct FrameGhostGeometryTests {
    let shell = CGRect(x: -60, y: -30, width: 120, height: 60)

    @Test func emptyDirectionsStartWithOneGhostAndOccupiedDirectionsOfferTwoSiblings() throws {
        let empty = FrameGhostGeometry.candidates(around: shell, occupied: [])
        #expect(empty.count == 4 && Set(empty.map(\.side)) == Set(ConnectionPort.allCases))
        for side in ConnectionPort.allCases {
            let first = try #require(empty.first { $0.side == side })
            var occupied = [first.rectangle]
            for _ in 0..<8 {
                let all = FrameGhostGeometry.candidates(around: shell, occupied: occupied)
                let siblings = all.filter { $0.side == side }
                #expect(siblings.count == 2)
                #expect(siblings.allSatisfy { ghost in occupied.allSatisfy { !$0.intersects(ghost.rectangle) } })
                for ghost in siblings {
                    #expect(ghost.rectangle.size == shell.size)
                    if side == .left || side == .right { #expect(ghost.rectangle.minX == first.rectangle.minX) }
                    else { #expect(ghost.rectangle.minY == first.rectangle.minY) }
                }
                occupied.append(try #require(siblings.first).rectangle)
            }
        }
    }

    @Test func arbitraryBlockersAreSkippedWithoutChangingExistingGeometry() throws {
        let blockers = [
            CGRect(x: 108, y: -40, width: 120, height: 90),
            CGRect(x: 100, y: -260, width: 180, height: 160),
            CGRect(x: 150, y: 70, width: 70, height: 250)
        ]
        let ghosts = FrameGhostGeometry.candidates(around: shell, occupied: blockers)
        let right = ghosts.filter { $0.side == .right }
        #expect(right.count == 2)
        #expect(right.allSatisfy { ghost in blockers.allSatisfy { !$0.intersects(ghost.rectangle) } })
        #expect(try #require(right.first).rectangle.maxY <= -260 - 48)
        #expect(try #require(right.last).rectangle.minY >= 320 + 48)
        #expect(FrameGhostGeometry.candidates(around: shell, occupied: blockers) == ghosts)
    }

    @Test func compactCardGhostsUseTheirOwnSizeAndAvoidExpandedDetails() throws {
        let parent = CGRect(x: 0, y: 0, width: 220, height: 300)
        let size = CGSize(width: 320, height: 44)
        let initial = FrameGhostGeometry.candidates(around: parent, occupied: [], ghostSize: size)
        #expect(initial.count == 4 && initial.allSatisfy { $0.rectangle.size == size })
        let top = try #require(initial.first { $0.side == .top }?.rectangle)
        let left = try #require(initial.first { $0.side == .left }?.rectangle)
        #expect(top.midX == parent.midX && top.maxY == parent.minY - 48)
        #expect(left.midY == parent.midY && left.maxX == parent.minX - 48)
        let details = CGRect(x: 0, y: 320, width: 220, height: 200)
        let occupied = initial.map(\.rectangle) + [details]
        let siblings = FrameGhostGeometry.candidates(around: parent, occupied: occupied, ghostSize: size)
        #expect(siblings.count == 8)
        #expect(siblings.allSatisfy { ghost in occupied.allSatisfy { !$0.intersects(ghost.rectangle) } })
    }
}
