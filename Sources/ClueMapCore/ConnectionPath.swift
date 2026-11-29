import CoreGraphics
import Foundation

public enum PathSegment: Equatable, Sendable {
    case line(from: CGPoint, to: CGPoint)
    case cubic(from: CGPoint, control1: CGPoint, control2: CGPoint, to: CGPoint)
}

/// Rendering geometry in logical world coordinates. A camera can scale these
/// values without rasterizing either the connection or its containers.
public struct ConnectionPath: Equatable, Sendable {
    public var points: [CGPoint]
    public var segments: [PathSegment]

    public init(points: [CGPoint], segments: [PathSegment]) {
        self.points = points
        self.segments = segments
    }

    /// Useful for hit testing the visible curve rather than its routing scaffold.
    public func sampledPoints(stepsPerCurve: Int = 20) -> [CGPoint] {
        var result: [CGPoint] = []
        for segment in segments {
            switch segment {
            case .line(let from, let to):
                if result.last != from { result.append(from) }
                result.append(to)
            case .cubic(let from, let control1, let control2, let to):
                if result.last != from { result.append(from) }
                let count = max(2, stepsPerCurve)
                for step in 1...count {
                    let t = CGFloat(step) / CGFloat(count)
                    result.append(StyledConnectionGeometry.cubicPoint(from, control1, control2, to, t))
                }
            }
        }
        return result
    }
}

extension ObstacleRouter {
    /// Move one visible Free control without searching for a new obstacle route.
    /// Keeping its neighboring controls with the join preserves the endpoint
    /// tangents and other guides; unsafe deformations return nil for async routing.
    public static func freePreviewPath(path: ConnectionPath, from guide: CGPoint, to destination: CGPoint,
                                       obstacles: [CGRect], clearance: CGFloat = 1) -> ConnectionPath? {
        guard guide.x.isFinite, guide.y.isFinite, destination.x.isFinite, destination.y.isFinite,
              let first = path.segments.first?.startPoint, let last = path.segments.last?.endPoint,
              StyledConnectionGeometry.distance(first, guide) > 0.001,
              StyledConnectionGeometry.distance(last, guide) > 0.001 else { return nil }
        let delta = CGPoint(x: destination.x - guide.x, y: destination.y - guide.y)
        var segments = path.segments
        var moved = false
        if segments.count > 1 {
            for index in 0..<(segments.count - 1) {
                if StyledConnectionGeometry.distance(segments[index].endPoint, guide) < 0.001,
                   StyledConnectionGeometry.distance(segments[index + 1].startPoint, guide) < 0.001 {
                    segments[index] = segments[index].movingEnd(by: delta)
                    segments[index + 1] = segments[index + 1].movingStart(by: delta)
                    moved = true; break
                }
            }
        }
        if !moved, let index = segments.firstIndex(where: {
            StyledConnectionGeometry.distance($0.midpoint, guide) < 0.001
        }) {
            let split = segments[index].splitAtMidpoint()
            segments.replaceSubrange(index...index, with: [split.0.movingEnd(by: delta), split.1.movingStart(by: delta)])
            moved = true
        }
        guard moved else { return nil }
        let safeObstacles = StyledConnectionGeometry.detourObstacles(points: [first, last], obstacles: obstacles,
            clearance: clearance.isFinite ? max(0, clearance) : 1)
        for segment in segments {
            guard segment.controlPoints.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
            switch segment {
            case .line(let from, let to):
                guard StyledConnectionGeometry.lineIsClear(from, to, obstacles: safeObstacles) else { return nil }
            case .cubic(let from, let control1, let control2, let to):
                guard StyledConnectionGeometry.cubicIsClear(from, control1, control2, to, obstacles: safeObstacles) else { return nil }
            }
        }
        return ConnectionPath(points: [first] + segments.map(\.endPoint), segments: segments)
    }

    /// Render an already chosen anchored drag scaffold without searching for a route.
    public static func anchoredPreviewPath(points: [CGPoint], style: ConnectionStyle, obstacles: [CGRect]) -> ConnectionPath? {
        guard points.count >= 2, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              zip(points, points.dropFirst()).allSatisfy({ StyledConnectionGeometry.lineIsClear($0.0, $0.1, obstacles: obstacles) }) else { return nil }
        return StyledConnectionGeometry.make(points: points, style: style, type: .anchored,
            obstacles: obstacles, manual: true, requiredGuides: [], clearance: 0)
    }

    public static func connectionPaths(
        connections: [Connection], nodes: [RoutingNode], padding: CGFloat = 12
    ) -> [UUID: ConnectionPath] {
        let scaffolds = routes(connections: connections, nodes: nodes, padding: padding)
        let obstacles = nodes.filter(\.isObstacle).flatMap { [$0.rect] + $0.additionalObstacles }.compactMap { rectangle -> CGRect? in
            let r = rectangle.standardized
            guard r.minX.isFinite, r.minY.isFinite, r.maxX.isFinite, r.maxY.isFinite, r.width > 0, r.height > 0 else { return nil }
            return r
        }
        var result: [UUID: ConnectionPath] = [:]
        for connection in connections {
            guard let points = scaffolds[connection.id], points.count >= 2 else { continue }
            // A visual style is undirected too: endpoint order must not change
            // which side a clear curve bows toward. Build once in canonical order.
            let reverse = connection.a.uuidString > connection.b.uuidString
            let canonical = reverse ? Array(points.reversed()) : points
            let freeGuides = connection.freeWaypoints.map { CGPoint(x: $0.x, y: $0.y) }
            let path = StyledConnectionGeometry.make(points: canonical, style: connection.style, type: connection.type,
                obstacles: obstacles, manual: connection.type == .free ? !freeGuides.isEmpty : !connection.waypoints.isEmpty,
                requiredGuides: reverse ? Array(freeGuides.reversed()) : freeGuides,
                clearance: padding.isFinite ? max(0, padding) : 12)
            result[connection.id] = reverse ? StyledConnectionGeometry.reversed(path) : path
        }
        return result
    }
}

private extension PathSegment {
    var startPoint: CGPoint { switch self { case .line(let a, _), .cubic(let a, _, _, _): a } }
    var endPoint: CGPoint { switch self { case .line(_, let b), .cubic(_, _, _, let b): b } }
    var controlPoints: [CGPoint] {
        switch self { case .line(let a, let b): [a, b]; case .cubic(let a, let b, let c, let d): [a, b, c, d] }
    }
    var midpoint: CGPoint {
        switch self {
        case .line(let a, let b): StyledConnectionGeometry.midpoint(a, b)
        case .cubic(let a, let b, let c, let d): StyledConnectionGeometry.cubicPoint(a, b, c, d, 0.5)
        }
    }
    func asCubic() -> (CGPoint, CGPoint, CGPoint, CGPoint) {
        switch self {
        case .cubic(let a, let b, let c, let d): return (a, b, c, d)
        case .line(let a, let d):
            return (a, CGPoint(x: (2 * a.x + d.x) / 3, y: (2 * a.y + d.y) / 3),
                    CGPoint(x: (a.x + 2 * d.x) / 3, y: (a.y + 2 * d.y) / 3), d)
        }
    }
    func movingEnd(by delta: CGPoint) -> PathSegment {
        let (a, b, c, d) = asCubic()
        return .cubic(from: a, control1: b, control2: CGPoint(x: c.x + delta.x, y: c.y + delta.y),
                      to: CGPoint(x: d.x + delta.x, y: d.y + delta.y))
    }
    func movingStart(by delta: CGPoint) -> PathSegment {
        let (a, b, c, d) = asCubic()
        return .cubic(from: CGPoint(x: a.x + delta.x, y: a.y + delta.y),
                      control1: CGPoint(x: b.x + delta.x, y: b.y + delta.y), control2: c, to: d)
    }
    func splitAtMidpoint() -> (PathSegment, PathSegment) {
        let (a, b, c, d) = asCubic()
        let ab = StyledConnectionGeometry.midpoint(a, b), bc = StyledConnectionGeometry.midpoint(b, c), cd = StyledConnectionGeometry.midpoint(c, d)
        let abc = StyledConnectionGeometry.midpoint(ab, bc), bcd = StyledConnectionGeometry.midpoint(bc, cd)
        let middle = StyledConnectionGeometry.midpoint(abc, bcd)
        return (.cubic(from: a, control1: ab, control2: abc, to: middle),
                .cubic(from: middle, control1: bcd, control2: cd, to: d))
    }
}

private enum StyledConnectionGeometry {
    static let epsilon: CGFloat = 0.000_01

    static func make(points: [CGPoint], style: ConnectionStyle, type: ConnectionType, obstacles: [CGRect], manual: Bool,
                     requiredGuides: [CGPoint], clearance: CGFloat) -> ConnectionPath {
        guard let first = points.first, let last = points.last else { return ConnectionPath(points: [], segments: []) }
        if type == .free {
            // Free curves express obstacle avoidance, not a decorative bow in
            // clear space. Keep the center-axis connection straight for every
            // shape choice until the router finds an actual detour.
            guard points.count > 2 else { return polyline(points) }
            let safeObstacles = detourObstacles(points: points, obstacles: obstacles, clearance: clearance)
            if manual { return flowingFreeSpans(points: points, obstacles: safeObstacles, requiredGuides: requiredGuides) }
            if let arch = broadFreeArch(points: points, obstacles: safeObstacles, clearance: clearance) { return arch }
            return flowingFreeSpans(points: points, obstacles: safeObstacles)
        }
        switch style {
        case .polyline:
            return polyline(points)
        case .straight:
            if !manual, lineIsClear(first, last, obstacles: obstacles) { return polyline([first, last]) }
            // A straight preference does not conceal a connection behind a card.
            // Preserve the selected style while using the minimum safe detour.
            return polyline(points)
        case .curve:
            if !manual, lineIsClear(first, last, obstacles: obstacles),
               let curve = clearCurve(points: points, obstacles: obstacles) { return curve }
            return rounded(points, obstacles: obstacles)
        }
    }

    /// A route-sized cubic spans the obstruction, so curvature is distributed
    /// over the whole wire rather than confined to small orthogonal corners.
    /// The scaffold determines the preferred side and required bow. Every
    /// candidate is conservatively checked against entire Bézier control hulls.
    static func broadFreeArch(points: [CGPoint], obstacles: [CGRect], clearance: CGFloat) -> ConnectionPath? {
        guard points.count > 2, let start = points.first, let end = points.last else { return nil }
        let length = distance(start, end)
        guard length > 4 else { return nil }
        let axis = unit(from: start, to: end)
        let normal = CGPoint(x: -axis.y, y: axis.x)
        let outgoing = unit(from: start, to: points[1])
        let incoming = unit(from: end, to: points[points.count - 2])
        let excursions = points.map { ($0.x - start.x) * normal.x + ($0.y - start.y) * normal.y }
        let upper = excursions.max() ?? 0, lower = excursions.min() ?? 0
        let preferredSign: CGFloat = abs(upper) >= abs(lower) ? 1 : -1
        // A cubic with equal perpendicular controls reaches 3/4 of their
        // displacement at its midpoint; compensate and preserve stroke room.
        let requiredBow = max(24, max(abs(upper), abs(lower)) * 4 / 3 + clearance * 2)
        for sign in [preferredSign, -preferredSign] {
            for expansion: CGFloat in [1, 1.25, 1.5, 2, 3] {
                let bow = requiredBow * expansion * sign
                for fraction: CGFloat in [0.32, 0.22, 0.44] {
                    let handle = length * fraction
                    let control1 = CGPoint(x: start.x + outgoing.x * handle + normal.x * bow,
                                           y: start.y + outgoing.y * handle + normal.y * bow)
                    let control2 = CGPoint(x: end.x + incoming.x * handle + normal.x * bow,
                                           y: end.y + incoming.y * handle + normal.y * bow)
                    if cubicIsClear(start, control1, control2, end, obstacles: obstacles) {
                        return ConnectionPath(points: points,
                            segments: [.cubic(from: start, control1: control1, control2: control2, to: end)])
                    }
                }
            }
        }
        return nil
    }

    /// Alternating obstructions may not admit a single arch. Remove safe
    /// line-of-sight elbows and join the remaining corridor checkpoints with
    /// tangent-aligned cubics. Reduce handle length only where local clearance
    /// requires it; narrow passages retain their verified straight segment.
    static func flowingFreeSpans(points initialPoints: [CGPoint], obstacles: [CGRect], requiredGuides: [CGPoint] = []) -> ConnectionPath {
        guard initialPoints.count > 2 else { return polyline(initialPoints) }
        // Search simplification can remove a collinear guide. Insert it back
        // into its segment before smoothing, then keep it as a mandatory knot.
        var points = [initialPoints[0]]
        for (from, to) in zip(initialPoints, initialPoints.dropFirst()) {
            let length = distance(from, to)
            let inserted = requiredGuides.filter { point in
                point.x.isFinite && point.y.isFinite && distance(point, from) > epsilon && distance(point, to) > epsilon
                    && abs(distance(from, point) + distance(point, to) - length) < 0.001
            }.sorted { distance(from, $0) < distance(from, $1) }
            points.append(contentsOf: inserted); points.append(to)
        }
        let mandatory = Set(points.indices.filter { index in requiredGuides.contains { distance(points[index], $0) < 0.001 } })
        var knots = [points[0]]
        var index = 0
        while index + 1 < points.count {
            var next = index + 1
            let furthest = mandatory.filter { $0 > index }.min() ?? points.count - 1
            for candidate in ((index + 1)...furthest).reversed() {
                if lineIsClear(points[index], points[candidate], obstacles: obstacles) { next = candidate; break }
            }
            knots.append(points[next]); index = next
        }
        var segments: [PathSegment] = []
        let outgoing = unit(from: points[0], to: points[1])
        let incoming = unit(from: points[points.count - 2], to: points[points.count - 1])
        for index in 0..<(knots.count - 1) {
            let from = knots[index], to = knots[index + 1]
            let length = distance(from, to)
            guard length > epsilon else { continue }
            let firstTangent = index == 0 ? outgoing : unit(from: knots[index - 1], to: to)
            let secondTangent = index + 2 == knots.count ? incoming : unit(from: from, to: knots[index + 2])
            var appended = false
            for fraction: CGFloat in [1 / 3, 0.25, 0.16, 0.08, 0.04] {
                let handle = length * fraction
                let control1 = CGPoint(x: from.x + firstTangent.x * handle, y: from.y + firstTangent.y * handle)
                let control2 = CGPoint(x: to.x - secondTangent.x * handle, y: to.y - secondTangent.y * handle)
                if cubicIsClear(from, control1, control2, to, obstacles: obstacles) {
                    segments.append(.cubic(from: from, control1: control1, control2: control2, to: to))
                    appended = true; break
                }
            }
            if !appended { segments.append(.line(from: from, to: to)) }
        }
        return ConnectionPath(points: points, segments: segments)
    }

    static func detourObstacles(points: [CGPoint], obstacles: [CGRect], clearance: CGFloat) -> [CGRect] {
        guard let first = points.first, let last = points.last else { return obstacles }
        func isBoundary(_ point: CGPoint, of rectangle: CGRect) -> Bool {
            let withinX = point.x >= rectangle.minX - epsilon && point.x <= rectangle.maxX + epsilon
            let withinY = point.y >= rectangle.minY - epsilon && point.y <= rectangle.maxY + epsilon
            return withinX && withinY && (abs(point.x - rectangle.minX) <= epsilon || abs(point.x - rectangle.maxX) <= epsilon
                || abs(point.y - rectangle.minY) <= epsilon || abs(point.y - rectangle.maxY) <= epsilon)
        }
        return obstacles.map { rectangle in
            // Endpoints lie on their own shell, so expanding that shell would
            // make every candidate collide immediately. Other cards/details
            // receive normal stroke clearance, including thin obstacles.
            isBoundary(first, of: rectangle) || isBoundary(last, of: rectangle)
                ? rectangle : rectangle.insetBy(dx: -clearance, dy: -clearance)
        }
    }

    static func polyline(_ points: [CGPoint]) -> ConnectionPath {
        let segments = zip(points, points.dropFirst()).compactMap { from, to -> PathSegment? in
            distance(from, to) > epsilon ? .line(from: from, to: to) : nil
        }
        return ConnectionPath(points: points, segments: segments)
    }

    static func rounded(_ points: [CGPoint], obstacles: [CGRect], preferredRadius: CGFloat = 42) -> ConnectionPath {
        guard let first = points.first, let last = points.last else { return polyline(points) }
        var segments: [PathSegment] = []
        var cursor = first
        func appendLine(_ to: CGPoint) {
            if distance(cursor, to) > epsilon { segments.append(.line(from: cursor, to: to)) }
            cursor = to
        }
        if points.count > 2 {
            for index in 1..<(points.count - 1) {
                let before = points[index - 1], corner = points[index], after = points[index + 1]
                let incoming = distance(before, corner), outgoing = distance(corner, after)
                let radius = ObstacleRouter.cornerRadius(at: index, points: points, obstacles: obstacles, preferred: preferredRadius)
                guard radius > epsilon, incoming > epsilon, outgoing > epsilon else { appendLine(corner); continue }
                let entry = CGPoint(x: corner.x + (before.x - corner.x) * radius / incoming,
                                    y: corner.y + (before.y - corner.y) * radius / incoming)
                let exit = CGPoint(x: corner.x + (after.x - corner.x) * radius / outgoing,
                                   y: corner.y + (after.y - corner.y) * radius / outgoing)
                appendLine(entry)
                segments.append(.cubic(from: entry, control1: corner, control2: corner, to: exit))
                cursor = exit
            }
        }
        appendLine(last)
        return ConnectionPath(points: points, segments: segments)
    }

    static func clearCurve(points: [CGPoint], obstacles: [CGRect]) -> ConnectionPath? {
        guard points.count >= 2, let start = points.first, let end = points.last else { return nil }
        let length = distance(start, end)
        guard length > 4 else { return nil }
        let outgoing = unit(from: start, to: points[1])
        let incoming = unit(from: end, to: points[points.count - 2])
        let direction = unit(from: start, to: end)
        let normal = CGPoint(x: -direction.y, y: direction.x)
        let handle = min(140, length * 0.38)
        let bow = min(75, max(16, length * 0.16))
        for sign: CGFloat in [1, -1] {
            let c1 = CGPoint(x: start.x + outgoing.x * handle + normal.x * bow * sign,
                             y: start.y + outgoing.y * handle + normal.y * bow * sign)
            let c2 = CGPoint(x: end.x + incoming.x * handle + normal.x * bow * sign,
                             y: end.y + incoming.y * handle + normal.y * bow * sign)
            if cubicIsClear(start, c1, c2, end, obstacles: obstacles) {
                return ConnectionPath(points: [start, end], segments: [.cubic(from: start, control1: c1, control2: c2, to: end)])
            }
        }
        return nil
    }

    static func reversed(_ path: ConnectionPath) -> ConnectionPath {
        ConnectionPath(points: Array(path.points.reversed()), segments: path.segments.reversed().map { segment in
            switch segment {
            case .line(let from, let to): return .line(from: to, to: from)
            case .cubic(let from, let control1, let control2, let to):
                return .cubic(from: to, control1: control2, control2: control1, to: from)
            }
        })
    }

    static func cubicPoint(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, _ t: CGFloat) -> CGPoint {
        let inverse = 1 - t
        let aa = inverse * inverse * inverse
        let bb = 3 * inverse * inverse * t
        let cc = 3 * inverse * t * t
        let dd = t * t * t
        return CGPoint(x: aa * a.x + bb * b.x + cc * c.x + dd * d.x,
                       y: aa * a.y + bb * b.y + cc * c.y + dd * d.y)
    }

    static func lineIsClear(_ from: CGPoint, _ to: CGPoint, obstacles: [CGRect]) -> Bool {
        !obstacles.contains { lineEntersRectangle(from, to, $0) }
    }

    static func lineEntersRectangle(_ from: CGPoint, _ to: CGPoint, _ rectangle: CGRect) -> Bool {
        let rect = rectangle.insetBy(dx: epsilon, dy: epsilon)
        guard rect.width > 0, rect.height > 0 else { return false }
        var lower: CGFloat = 0, upper: CGFloat = 1
        for (start, delta, minimum, maximum) in [
            (from.x, to.x - from.x, rect.minX, rect.maxX),
            (from.y, to.y - from.y, rect.minY, rect.maxY)
        ] {
            if abs(delta) <= epsilon {
                if start < minimum || start > maximum { return false }
            } else {
                let a = (minimum - start) / delta, b = (maximum - start) / delta
                lower = max(lower, min(a, b)); upper = min(upper, max(a, b))
                if lower > upper { return false }
            }
        }
        return upper >= lower && upper > epsilon && lower < 1 - epsilon
    }

    /// Subdivide the Bézier control hull conservatively, rather than checking a
    /// handful of samples that could miss a thin obstacle between sample points.
    static func cubicIsClear(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, obstacles: [CGRect]) -> Bool {
        !obstacles.contains { cubicMayEnter(a, b, c, d, rectangle: $0, depth: 0) }
    }

    static func cubicMayEnter(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, rectangle: CGRect, depth: Int) -> Bool {
        let points = [a, b, c, d]
        let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
        let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
        guard maxX > rectangle.minX + epsilon, minX < rectangle.maxX - epsilon,
              maxY > rectangle.minY + epsilon, minY < rectangle.maxY - epsilon else { return false }
        if depth >= 14 || max(maxX - minX, maxY - minY) < 0.15 { return true }
        let ab = midpoint(a, b), bc = midpoint(b, c), cd = midpoint(c, d)
        let abc = midpoint(ab, bc), bcd = midpoint(bc, cd), middle = midpoint(abc, bcd)
        return cubicMayEnter(a, ab, abc, middle, rectangle: rectangle, depth: depth + 1)
            || cubicMayEnter(middle, bcd, cd, d, rectangle: rectangle, depth: depth + 1)
    }

    static func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }
    static func unit(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let length = distance(a, b)
        return length > epsilon ? CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length) : .zero
    }
}
