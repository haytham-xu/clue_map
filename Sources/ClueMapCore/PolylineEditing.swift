import CoreGraphics

public enum PolylineEditing {
    /// Commit-time cleanup. A collapsed short elbow shifts only an interior
    /// lane; fixed endpoint coordinates and outward directions never move.
    public static func normalizedWaypoints(points: [CGPoint], sourcePort: ConnectionPort,
        targetPort: ConnectionPort, collapseTolerance: CGFloat = 8) -> [MapPoint] {
        guard points.count >= 2, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return [] }
        let tolerance = collapseTolerance.isFinite ? max(0, collapseTolerance) : 8
        let original = simplified(points)
        var result = original
        var index = 1
        while index + 2 < result.count {
            let before = result[index - 1], first = result[index], second = result[index + 1], after = result[index + 2]
            let shortHorizontal = abs(first.y - second.y) < 0.001
            let shortVertical = abs(first.x - second.x) < 0.001
            let length = hypot(second.x - first.x, second.y - first.y)
            let downRuns = abs(before.x - first.x) < 0.001 && abs(second.x - after.x) < 0.001
                && (first.y - before.y) * (after.y - second.y) > 0
            let acrossRuns = abs(before.y - first.y) < 0.001 && abs(second.y - after.y) < 0.001
                && (first.x - before.x) * (after.x - second.x) > 0
            if length <= tolerance && ((shortHorizontal && downRuns) || (shortVertical && acrossRuns)) {
                if index + 2 < result.count - 1 {
                    if shortHorizontal {
                        result[index + 1].x = first.x; result[index + 2].x = first.x
                    } else {
                        result[index + 1].y = first.y; result[index + 2].y = first.y
                    }
                } else if index - 1 > 0 {
                    if shortHorizontal {
                        result[index - 1].x = second.x; result[index].x = second.x
                    } else {
                        result[index - 1].y = second.y; result[index].y = second.y
                    }
                } else { index += 1; continue }
                result = simplified(result); index = max(1, index - 1)
            } else { index += 1 }
        }
        if result.count > 1,
           !isOutward(result[1], from: result[0], port: sourcePort)
            || !isOutward(result[result.count - 2], from: result[result.count - 1], port: targetPort) {
            result = original
        }
        return result.dropFirst().dropLast().map { MapPoint(x: $0.x, y: $0.y) }
    }

    public static func normalizedFreeWaypoints(_ waypoints: [MapPoint], collapseTolerance: CGFloat = 8) -> [MapPoint] {
        let tolerance = collapseTolerance.isFinite ? max(0, collapseTolerance) : 8
        var result: [CGPoint] = []
        for point in waypoints where point.x.isFinite && point.y.isFinite {
            let value = CGPoint(x: point.x, y: point.y)
            if let last = result.last, hypot(value.x - last.x, value.y - last.y) <= tolerance { continue }
            result.append(value)
        }
        return simplified(result).map { MapPoint(x: $0.x, y: $0.y) }
    }

    public static func movedWaypoints(points: [CGPoint], segmentIndex index: Int, delta: CGPoint,
        sourcePort: ConnectionPort, targetPort: ConnectionPort, clearance: CGFloat = 12) -> [MapPoint] {
        guard points.count >= 2, index >= 0, index + 1 < points.count,
              delta.x.isFinite, delta.y.isFinite else { return [] }
        let first = points[0], last = points[points.count - 1]
        let horizontal = abs(points[index].y - points[index + 1].y) < 0.001
        var result = points
        if index > 0 && index + 1 < points.count - 1 {
            if horizontal { result[index].y += delta.y; result[index + 1].y += delta.y }
            else { result[index].x += delta.x; result[index + 1].x += delta.x }
        } else {
            let a = escape(first, port: sourcePort, distance: clearance)
            let b = escape(last, port: targetPort, distance: clearance)
            if horizontal {
                let y = points[index].y + delta.y
                result = [first, a, CGPoint(x: a.x, y: y), CGPoint(x: b.x, y: y), b, last]
            } else {
                let x = points[index].x + delta.x
                result = [first, a, CGPoint(x: x, y: a.y), CGPoint(x: x, y: b.y), b, last]
            }
        }
        return result.dropFirst().dropLast().filter { $0.x.isFinite && $0.y.isFinite }.map { MapPoint(x: $0.x, y: $0.y) }
    }

    private static func escape(_ point: CGPoint, port: ConnectionPort, distance: CGFloat) -> CGPoint {
        switch port {
        case .top: CGPoint(x: point.x, y: point.y - distance)
        case .right: CGPoint(x: point.x + distance, y: point.y)
        case .bottom: CGPoint(x: point.x, y: point.y + distance)
        case .left: CGPoint(x: point.x - distance, y: point.y)
        }
    }

    private static func simplified(_ points: [CGPoint]) -> [CGPoint] {
        var result: [CGPoint] = []
        for point in points {
            if let last = result.last, hypot(point.x - last.x, point.y - last.y) < 0.001 { continue }
            while result.count >= 2 {
                let a = result[result.count - 2], b = result[result.count - 1]
                let first = CGPoint(x: b.x - a.x, y: b.y - a.y), second = CGPoint(x: point.x - b.x, y: point.y - b.y)
                let cross = first.x * second.y - first.y * second.x
                let magnitude = max(1, hypot(first.x, first.y) * hypot(second.x, second.y))
                guard abs(cross) <= magnitude * 0.000_01, first.x * second.x + first.y * second.y >= 0 else { break }
                result.removeLast()
            }
            result.append(point)
        }
        return result
    }

    private static func isOutward(_ next: CGPoint, from point: CGPoint, port: ConnectionPort) -> Bool {
        switch port {
        case .top: abs(next.x - point.x) < 0.001 && next.y < point.y
        case .right: abs(next.y - point.y) < 0.001 && next.x > point.x
        case .bottom: abs(next.x - point.x) < 0.001 && next.y > point.y
        case .left: abs(next.y - point.y) < 0.001 && next.x < point.x
        }
    }
}
