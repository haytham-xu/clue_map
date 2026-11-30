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
}
