import CoreGraphics

public struct FrameGhost: Equatable, Sendable {
    public let side: ConnectionPort
    public let rectangle: CGRect

    public init(side: ConnectionPort, rectangle: CGRect) {
        self.side = side
        self.rectangle = rectangle
    }
}

public enum FrameGhostGeometry {
    public static func candidates(around shell: CGRect, occupied: [CGRect], gap: CGFloat = 48) -> [FrameGhost] {
        var result: [FrameGhost] = []
        for side in ConnectionPort.allCases {
            let horizontal = side == .left || side == .right
            let base: CGRect
            switch side {
            case .top: base = shell.offsetBy(dx: 0, dy: -shell.height - gap)
            case .right: base = shell.offsetBy(dx: shell.width + gap, dy: 0)
            case .bottom: base = shell.offsetBy(dx: 0, dy: shell.height + gap)
            case .left: base = shell.offsetBy(dx: -shell.width - gap, dy: 0)
            }
            let blockers = occupied.filter {
                horizontal ? $0.maxX > base.minX && $0.minX < base.maxX
                    : $0.maxY > base.minY && $0.minY < base.maxY
            }
            if !blockers.contains(where: { $0.intersects(base) }) {
                result.append(FrameGhost(side: side, rectangle: base))
                continue
            }
            for direction: CGFloat in [-1, 1] {
                var candidate = base
                for _ in 0...blockers.count {
                    let collisions = blockers.filter { $0.intersects(candidate) }
                    guard let first = collisions.first else { break }
                    let extent = collisions.dropFirst().reduce(first) { $0.union($1) }
                    if horizontal {
                        let y = direction < 0
                            ? extent.minY - gap - base.height
                            : extent.maxY + gap
                        candidate.origin.y = y
                    } else {
                        let x = direction < 0
                            ? extent.minX - gap - base.width
                            : extent.maxX + gap
                        candidate.origin.x = x
                    }
                }
                result.append(FrameGhost(side: side, rectangle: candidate))
            }
        }
        return result
    }
}
