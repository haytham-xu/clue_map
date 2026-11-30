import CoreGraphics
import Foundation

/// A visible card rectangle in document coordinates. Routing never changes its position.
public struct RoutingNode: Sendable {
    public var id: UUID
    public var rect: CGRect
    private var explicitAnchorRect: CGRect?
    /// Stable header/content shell. Expanded details are separate obstacles.
    public var anchorRect: CGRect {
        get { explicitAnchorRect ?? rect }
        set { explicitAnchorRect = newValue }
    }
    public var additionalObstacles: [CGRect]
    /// Hollow Frames are endpoints without blocking routes through their interior.
    public var isObstacle: Bool
    /// Free endpoints follow a non-obstacle Frame's actual outline.
    public var boundaryShape: FrameShape
    public var cornerRadius: CGFloat

    public init(
        id: UUID, rect: CGRect, anchorRect: CGRect? = nil,
        additionalObstacles: [CGRect] = [], isObstacle: Bool = true,
        boundaryShape: FrameShape = .rectangle, cornerRadius: CGFloat = 18
    ) {
        self.id = id
        self.rect = rect
        self.explicitAnchorRect = anchorRect
        self.additionalObstacles = additionalObstacles
        self.isObstacle = isObstacle
        self.boundaryShape = boundaryShape
        self.cornerRadius = cornerRadius
    }
}

/// Deterministic rectilinear routing for a small, manually arranged clue wall.
/// Paths use actual card boundaries as endpoints and otherwise keep a clearance
/// around cards. Crossing another connection is allowed. Overlapping cards can
/// make a visible route impossible, in which case a simple best-effort path is
/// returned for drawing below the cards.
public enum ObstacleRouter {
    private static let epsilon: CGFloat = 0.000_01

    /// Bounds a renderer's rounded corner so its curve cannot cut into a card.
    /// Usually returns the preferred radius. Tight-gap paths may have no spare
    /// clearance and must keep an angular corner instead of hiding a curved
    /// segment underneath a card. The check conservatively uses the curve's
    /// enclosing rectangle, so it works for either quadratic or cubic rounding.
    public static func cornerRadius(
        at index: Int, points: [CGPoint], obstacles: [CGRect], preferred: CGFloat = 8
    ) -> CGFloat {
        guard index > 0, index + 1 < points.count, preferred.isFinite, preferred > 0 else { return 0 }
        let before = points[index - 1], corner = points[index], after = points[index + 1]
        let incoming = manhattan(before, corner), outgoing = manhattan(corner, after)
        let incomingHorizontal = abs(before.y - corner.y) <= epsilon
        let outgoingHorizontal = abs(after.y - corner.y) <= epsilon
        let incomingVertical = abs(before.x - corner.x) <= epsilon
        let outgoingVertical = abs(after.x - corner.x) <= epsilon
        guard incoming.isFinite, outgoing.isFinite, incoming > epsilon, outgoing > epsilon,
              incomingHorizontal || incomingVertical, outgoingHorizontal || outgoingVertical,
              incomingHorizontal != outgoingHorizontal else { return 0 }
        let limit = min(preferred, incoming / 2, outgoing / 2)
        func safe(_ radius: CGFloat) -> Bool {
            let entry = CGPoint(
                x: corner.x + (before.x - corner.x) * radius / incoming,
                y: corner.y + (before.y - corner.y) * radius / incoming
            )
            let exit = CGPoint(
                x: corner.x + (after.x - corner.x) * radius / outgoing,
                y: corner.y + (after.y - corner.y) * radius / outgoing
            )
            let box = CGRect(
                x: min(entry.x, corner.x, exit.x), y: min(entry.y, corner.y, exit.y),
                width: max(entry.x, corner.x, exit.x) - min(entry.x, corner.x, exit.x),
                height: max(entry.y, corner.y, exit.y) - min(entry.y, corner.y, exit.y)
            )
            return !obstacles.contains { rect in
                max(box.minX, rect.minX) < min(box.maxX, rect.maxX) - epsilon
                    && max(box.minY, rect.minY) < min(box.maxY, rect.maxY) - epsilon
            }
        }
        if safe(limit) { return limit }
        var lower: CGFloat = 0, upper = limit
        for _ in 0..<12 {
            let candidate = (lower + upper) / 2
            if safe(candidate) { lower = candidate } else { upper = candidate }
        }
        return lower >= 0.25 ? lower : 0
    }

    public static func route(
        from: UUID,
        to: UUID,
        nodes: [RoutingNode],
        padding: CGFloat = 12
    ) -> [CGPoint] {
        let prepared = validNodes(nodes)
        guard from != to,
              let source = prepared.first(where: { $0.id == from }),
              let target = prepared.first(where: { $0.id == to }) else { return [] }
        let sourcePreference = Preference(side: facingSide(source.anchorRect, target.anchorRect), fraction: 0.5)
        let targetPreference = Preference(side: facingSide(target.anchorRect, source.anchorRect), fraction: 0.5)
        return canonicalRoute(
            source: source, target: target, nodes: prepared,
            sourcePreference: sourcePreference, targetPreference: targetPreference,
            padding: safePadding(padding)
        )
    }

    /// Routes through exactly the chosen midpoint ports. Clearance retries may
    /// change the path, but can never choose a different endpoint.
    public static func route(
        from: UUID, to: UUID, nodes: [RoutingNode],
        sourcePort: ConnectionPort, targetPort: ConnectionPort, padding: CGFloat = 12
    ) -> [CGPoint] {
        let prepared = validNodes(nodes)
        guard from != to,
              let source = prepared.first(where: { $0.id == from }),
              let target = prepared.first(where: { $0.id == to }) else { return [] }
        return canonicalRoute(
            source: source, target: target, nodes: prepared,
            sourcePreference: Preference(side: Side(sourcePort), fraction: 0.5, isFixed: true),
            targetPreference: Preference(side: Side(targetPort), fraction: 0.5, isFixed: true),
            padding: safePadding(padding)
        )
    }

    /// A floating connection follows the center axis while it is clear, and
    /// chooses safe boundary exits around obstacles when a detour is necessary.
    /// Stored fixed-port choices are not consulted or modified by this mode.
    public static func freeRoute(
        from: UUID, to: UUID, nodes: [RoutingNode], padding: CGFloat = 12,
        waypoints: [MapPoint] = []
    ) -> [CGPoint] {
        let prepared = validNodes(nodes)
        guard from != to,
              let source = prepared.first(where: { $0.id == from }),
              let target = prepared.first(where: { $0.id == to }) else { return [] }
        return waypoints.isEmpty
            ? canonicalFreeRoute(source: source, target: target, nodes: prepared, padding: safePadding(padding))
            : manualFreeRoute(source: source, target: target, nodes: prepared, waypoints: waypoints, padding: safePadding(padding))
    }

    /// Cheap geometry for a drag preview or an interim rendering while the
    /// obstacle route computes off the main actor. Points lie on the shells,
    /// rather than their centers or one of the four fixed midpoint handles.
    public static func floatingBoundaryPoints(from source: CGRect, to target: CGRect) -> [CGPoint] {
        let a = source.standardized, b = target.standardized
        guard isFinite(a), isFinite(b), a.width > 0, a.height > 0,
              b.width > 0, b.height > 0 else { return [] }
        let sourceCenter = centre(a), targetCenter = centre(b)
        return [rayBoundaryPoint(a, toward: targetCenter), rayBoundaryPoint(b, toward: sourceCenter)]
    }

    /// Nested hollow endpoints face the actual outer boundary, rather than a
    /// Frame center that can lie inside the Card being connected.
    public static func floatingBoundaryPoints(from source: RoutingNode, to target: RoutingNode) -> [CGPoint] {
        let a = source.anchorRect.standardized, b = target.anchorRect.standardized
        guard isFinite(a), isFinite(b), a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return [] }
        if !source.isObstacle, a.contains(centre(b)) {
            let sourcePoint = hollowBoundaryPoint(source, toward: centre(b))
            return [sourcePoint, rayBoundaryPoint(target, toward: sourcePoint)]
        }
        if !target.isObstacle, b.contains(centre(a)) {
            let targetPoint = hollowBoundaryPoint(target, toward: centre(a))
            return [rayBoundaryPoint(source, toward: targetPoint), targetPoint]
        }
        return [rayBoundaryPoint(source, toward: centre(b)), rayBoundaryPoint(target, toward: centre(a))]
    }

    /// Anchored edges use the current chosen dot; free edges use floating
    /// boundaries. Several anchored edges may intentionally share one dot.
    public static func routes(
        connections: [Connection],
        nodes: [RoutingNode],
        padding: CGFloat = 12
    ) -> [UUID: [CGPoint]] {
        let prepared = validNodes(nodes)
        let byID = Dictionary(uniqueKeysWithValues: prepared.map { ($0.id, $0) })
        let valid = connections.filter { $0.a != $0.b && byID[$0.a] != nil && byID[$0.b] != nil }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        var result: [UUID: [CGPoint]] = [:]
        for connection in valid {
            guard let source = byID[connection.a], let target = byID[connection.b] else { continue }
            if connection.type == .free {
                result[connection.id] = connection.freeWaypoints.isEmpty
                    ? canonicalFreeRoute(source: source, target: target, nodes: prepared, padding: safePadding(padding))
                    : manualFreeRoute(source: source, target: target, nodes: prepared,
                                      waypoints: connection.freeWaypoints, padding: safePadding(padding))
                continue
            }
            guard let sourcePort = connection.aPort, let targetPort = connection.bPort else { continue }
            if !connection.waypoints.isEmpty {
                result[connection.id] = manualRoute(source: source, target: target, nodes: prepared,
                    sourcePort: sourcePort, targetPort: targetPort, waypoints: connection.waypoints, padding: safePadding(padding))
                continue
            }
            result[connection.id] = canonicalRoute(
                source: source, target: target, nodes: prepared,
                sourcePreference: Preference(side: Side(sourcePort), fraction: 0.5, isFixed: true),
                targetPreference: Preference(side: Side(targetPort), fraction: 0.5, isFixed: true),
                padding: safePadding(padding)
            )
        }
        return result
    }

    private enum Axis: Int { case none, horizontal, vertical }
    private enum Side: Int, CaseIterable {
        case left, right, top, bottom
        var axis: Axis { self == .left || self == .right ? .horizontal : .vertical }
        init(_ port: ConnectionPort) {
            switch port {
            case .left: self = .left
            case .right: self = .right
            case .top: self = .top
            case .bottom: self = .bottom
            }
        }
    }
    private struct Preference { var side: Side; var fraction: CGFloat; var isFixed = false }
    private struct Port {
        var boundary: CGPoint
        var escape: CGPoint
        var axis: Axis
        var penalty: CGFloat
    }

    private static func canonicalFreeRoute(
        source: RoutingNode, target: RoutingNode, nodes: [RoutingNode], padding: CGFloat
    ) -> [CGPoint] {
        if source.id.uuidString > target.id.uuidString {
            return Array(canonicalFreeRoute(source: target, target: source, nodes: nodes, padding: padding).reversed())
        }
        let direct = floatingBoundaryPoints(from: source, to: target)
        guard direct.count == 2 else { return [] }
        // The center ray leaves its own convex shell and approaches the other
        // shell from outside. Every additional panel, including both endpoints'
        // expanded details, remains a real obstacle.
        let intervening = nodes.filter(\.isObstacle).flatMap { node in
            (node.id == source.id || node.id == target.id ? [] : [node.rect]) + node.additionalObstacles
        }
        if !intervening.contains(where: { segmentEntersInterior(direct[0], direct[1], $0.insetBy(dx: -padding, dy: -padding)) }),
           (!source.isObstacle || !segmentEntersInterior(direct[0], direct[1], source.rect)),
           (!target.isObstacle || !segmentEntersInterior(direct[0], direct[1], target.rect)) {
            return direct
        }
        let sourcePreference = floatingPreference(source.anchorRect, toward: target.anchorRect)
        let targetPreference = floatingPreference(target.anchorRect, toward: source.anchorRect)
        // Extra room lets the existing conservative corner smoother produce
        // visible curves. Narrow layouts can retry normal clearance, then the
        // actual boundaries, without ever moving a container.
        let curvedClearance = max(padding, 32)
        if let path = findPath(source: source, target: target, nodes: nodes,
            sourcePreference: sourcePreference, targetPreference: targetPreference,
            clearance: curvedClearance) { return path }
        return canonicalRoute(source: source, target: target, nodes: nodes,
            sourcePreference: sourcePreference, targetPreference: targetPreference, padding: padding)
    }

    private static func floatingPreference(_ source: CGRect, toward target: CGRect) -> Preference {
        let point = rayBoundaryPoint(source, toward: centre(target))
        let side = facingSide(source, target)
        let fraction: CGFloat
        switch side {
        case .left, .right: fraction = (point.y - source.minY) / source.height
        case .top, .bottom: fraction = (point.x - source.minX) / source.width
        }
        return Preference(side: side, fraction: fraction)
    }

    private static func rayBoundaryPoint(_ rectangle: CGRect, toward target: CGPoint) -> CGPoint {
        let center = centre(rectangle)
        let dx = target.x - center.x, dy = target.y - center.y
        guard abs(dx) > epsilon || abs(dy) > epsilon else { return center }
        let xScale = abs(dx) > epsilon ? rectangle.width / (2 * abs(dx)) : CGFloat.infinity
        let yScale = abs(dy) > epsilon ? rectangle.height / (2 * abs(dy)) : CGFloat.infinity
        let scale = min(xScale, yScale)
        return CGPoint(x: center.x + dx * scale, y: center.y + dy * scale)
    }

    private static func rayBoundaryPoint(_ node: RoutingNode, toward target: CGPoint) -> CGPoint {
        let rectangle = node.anchorRect.standardized
        if !node.isObstacle, node.boundaryShape == .roundedRectangle {
            let radius = min(max(0, node.cornerRadius), min(rectangle.width, rectangle.height) / 2)
            let outer = rayBoundaryPoint(rectangle, toward: target)
            let center = centre(rectangle)
            let inner = rectangle.insetBy(dx: radius, dy: radius)
            var low: CGFloat = 0, high: CGFloat = 1
            for _ in 0..<40 {
                let t = (low + high) / 2
                let point = CGPoint(x: center.x + (outer.x - center.x) * t, y: center.y + (outer.y - center.y) * t)
                let dx = max(inner.minX - point.x, 0, point.x - inner.maxX)
                let dy = max(inner.minY - point.y, 0, point.y - inner.maxY)
                if hypot(dx, dy) <= radius { low = t } else { high = t }
            }
            return CGPoint(x: center.x + (outer.x - center.x) * high, y: center.y + (outer.y - center.y) * high)
        }
        guard !node.isObstacle, node.boundaryShape == .ellipse || node.boundaryShape == .diamond else {
            return rayBoundaryPoint(rectangle, toward: target)
        }
        let center = centre(rectangle)
        let dx = target.x - center.x, dy = target.y - center.y
        let radiusX = rectangle.width / 2, radiusY = rectangle.height / 2
        let normalizedX = dx / radiusX, normalizedY = dy / radiusY
        let scale = node.boundaryShape == .ellipse
            ? hypot(normalizedX, normalizedY) : abs(normalizedX) + abs(normalizedY)
        guard scale > epsilon else { return CGPoint(x: rectangle.maxX, y: rectangle.midY) }
        return CGPoint(x: center.x + dx / scale, y: center.y + dy / scale)
    }

    private static func hollowBoundaryPoint(_ node: RoutingNode, toward target: CGPoint) -> CGPoint {
        let rectangle = node.anchorRect.standardized
        let center = centre(rectangle)
        return abs(target.x - center.x) <= epsilon && abs(target.y - center.y) <= epsilon
            ? CGPoint(x: rectangle.maxX, y: rectangle.midY)
            : rayBoundaryPoint(node, toward: target)
    }

    /// General segment/rectangle clipping, including diagonal floating rays.
    private static func segmentEntersInterior(_ from: CGPoint, _ to: CGPoint, _ rectangle: CGRect) -> Bool {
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

    private static func canonicalRoute(
        source: RoutingNode, target: RoutingNode, nodes: [RoutingNode],
        sourcePreference: Preference, targetPreference: Preference, padding: CGFloat
    ) -> [CGPoint] {
        // Connection direction is irrelevant: reversing its stored endpoints
        // reverses the same geometry, rather than choosing a different route.
        if source.id.uuidString > target.id.uuidString {
            return Array(canonicalRoute(
                source: target, target: source, nodes: nodes,
                sourcePreference: targetPreference, targetPreference: sourcePreference,
                padding: padding
            ).reversed())
        }
        if let path = findPath(
            source: source, target: target, nodes: nodes,
            sourcePreference: sourcePreference, targetPreference: targetPreference, clearance: padding
        ) { return path }
        // Tight gaps may fit a visible line but not the requested comfort
        // clearance. Retry at actual boundaries before accepting an overlap fallback.
        if padding > epsilon, let path = findPath(
            source: source, target: target, nodes: nodes,
            sourcePreference: sourcePreference, targetPreference: targetPreference, clearance: 0
        ) { return path }
        let start = boundaryPoint(source, side: sourcePreference.side, fraction: sourcePreference.fraction, fixed: sourcePreference.isFixed)
        let end = boundaryPoint(target, side: targetPreference.side, fraction: targetPreference.fraction, fixed: targetPreference.isFixed)
        if abs(start.x - end.x) >= abs(start.y - end.y) {
            let middle = (start.x + end.x) / 2
            return simplify([start, CGPoint(x: middle, y: start.y), CGPoint(x: middle, y: end.y), end])
        }
        let middle = (start.y + end.y) / 2
        return simplify([start, CGPoint(x: start.x, y: middle), CGPoint(x: end.x, y: middle), end])
    }

    private static func manualFreeRoute(source: RoutingNode, target: RoutingNode, nodes: [RoutingNode],
        waypoints: [MapPoint], padding: CGFloat) -> [CGPoint] {
        if source.id.uuidString > target.id.uuidString {
            return Array(manualFreeRoute(source: target, target: source, nodes: nodes,
                waypoints: Array(waypoints.reversed()), padding: padding).reversed())
        }
        let actualObstacles = nodes.filter(\.isObstacle).flatMap { [$0.rect] + $0.additionalObstacles }
        let visibleGuides = waypoints.filter { $0.x.isFinite && $0.y.isFinite }
            .map { CGPoint(x: $0.x, y: $0.y) }.filter { point in !actualObstacles.contains { inside(point, $0) } }
        for clearance in padding > epsilon ? [padding, 0] : [0] {
            let searchObstacles = actualObstacles.map { $0.insetBy(dx: -clearance, dy: -clearance) }
            let guides = visibleGuides
            guard guides.allSatisfy({ point in !searchObstacles.contains { inside(point, $0) } }) else { continue }
            guard let firstGuide = guides.first, let lastGuide = guides.last else { continue }
            let firstBoundary = rayBoundaryPoint(source, toward: firstGuide)
            let lastBoundary = rayBoundaryPoint(target, toward: lastGuide)
            let checkpoints = [firstBoundary] + guides + [lastBoundary]
            let sourcePreference = floatingPreference(source.anchorRect,
                toward: CGRect(x: firstGuide.x - 1, y: firstGuide.y - 1, width: 2, height: 2))
            let targetPreference = floatingPreference(target.anchorRect,
                toward: CGRect(x: lastGuide.x - 1, y: lastGuide.y - 1, width: 2, height: 2))
            let directObstacles = nodes.filter(\.isObstacle).flatMap { node in
                let rectangle = node.id == source.id || node.id == target.id
                    ? node.rect : node.rect.insetBy(dx: -clearance, dy: -clearance)
                return [rectangle] + node.additionalObstacles.map { $0.insetBy(dx: -clearance, dy: -clearance) }
            }
            var result: [CGPoint] = []
            var success = true
            for index in 0..<(checkpoints.count - 1) {
                let from = checkpoints[index], to = checkpoints[index + 1]
                let leg: [CGPoint]?
                if !directObstacles.contains(where: { segmentEntersInterior(from, to, $0) }) {
                    leg = [from, to]
                } else {
                    let starts = index == 0
                        ? ports(node: source, nodes: nodes, preference: sourcePreference, clearance: clearance)
                        : [Port(boundary: from, escape: from, axis: .none, penalty: 0)]
                    let ends = index + 2 == checkpoints.count
                        ? ports(node: target, nodes: nodes, preference: targetPreference, clearance: clearance)
                        : [Port(boundary: to, escape: to, axis: .none, penalty: 0)]
                    leg = searchPath(starts: starts, ends: ends, obstacles: searchObstacles, clearance: clearance)
                }
                guard let leg else { success = false; break }
                if result.last == leg.first { result.append(contentsOf: leg.dropFirst()) }
                else { result.append(contentsOf: leg) }
            }
            if success { return simplify(result) }
        }
        return canonicalFreeRoute(source: source, target: target, nodes: nodes, padding: padding)
    }

    private static func manualRoute(source: RoutingNode, target: RoutingNode, nodes: [RoutingNode],
        sourcePort: ConnectionPort, targetPort: ConnectionPort, waypoints: [MapPoint], padding: CGFloat) -> [CGPoint] {
        if source.id.uuidString > target.id.uuidString {
            return Array(manualRoute(source: target, target: source, nodes: nodes, sourcePort: targetPort,
                targetPort: sourcePort, waypoints: Array(waypoints.reversed()), padding: padding).reversed())
        }
        let sourcePreference = Preference(side: Side(sourcePort), fraction: 0.5, isFixed: true)
        let targetPreference = Preference(side: Side(targetPort), fraction: 0.5, isFixed: true)
        let actualObstacles = nodes.filter(\.isObstacle).flatMap { [$0.rect] + $0.additionalObstacles }
        let visibleGuides = waypoints.filter { $0.x.isFinite && $0.y.isFinite }.map { CGPoint(x: $0.x, y: $0.y) }
            .filter { point in !actualObstacles.contains { inside(point, $0) } }
        for clearance in padding > epsilon ? [padding, 0] : [0] {
            let obstacles = actualObstacles.map { $0.insetBy(dx: -clearance, dy: -clearance) }
            let guides = visibleGuides
            guard guides.allSatisfy({ point in !obstacles.contains { inside(point, $0) } }) else { continue }
            guard let start = ports(node: source, nodes: nodes, preference: sourcePreference, clearance: clearance).first,
                  let end = ports(node: target, nodes: nodes, preference: targetPreference, clearance: clearance).first else { continue }
            guard !guides.isEmpty else { continue }
            let checkpoints = [start.escape] + guides + [end.escape]
            var result = [start.boundary]
            var success = true
            for (from, to) in zip(checkpoints, checkpoints.dropFirst()) {
                let a = Port(boundary: from, escape: from, axis: .none, penalty: 0)
                let b = Port(boundary: to, escape: to, axis: .none, penalty: 0)
                guard let leg = searchPath(starts: [a], ends: [b], obstacles: obstacles, clearance: clearance) else { success = false; break }
                result.append(contentsOf: leg)
            }
            if success { result.append(end.boundary); return simplify(result) }
        }
        return canonicalRoute(source: source, target: target, nodes: nodes,
            sourcePreference: sourcePreference, targetPreference: targetPreference, padding: padding)
    }

    private static func findPath(
        source: RoutingNode, target: RoutingNode, nodes: [RoutingNode],
        sourcePreference: Preference, targetPreference: Preference, clearance: CGFloat
    ) -> [CGPoint]? {
        let obstacles = nodes.filter(\.isObstacle).flatMap { [$0.rect] + $0.additionalObstacles }
            .map { $0.insetBy(dx: -clearance, dy: -clearance) }
        guard obstacles.allSatisfy(isFinite) else { return nil }
        let starts = ports(node: source, nodes: nodes, preference: sourcePreference, clearance: clearance)
        let ends = ports(node: target, nodes: nodes, preference: targetPreference, clearance: clearance)
        return searchPath(starts: starts, ends: ends, obstacles: obstacles, clearance: clearance)
    }

    private static func searchPath(starts: [Port], ends: [Port], obstacles: [CGRect], clearance: CGFloat) -> [CGPoint]? {
        guard !starts.isEmpty, !ends.isEmpty else { return nil }
        let grid = Grid(obstacles: obstacles, ports: starts + ends, clearance: clearance)
        let turnPenalty = max(8, clearance * 1.5)
        let stateCount = grid.count * 3
        var distances = [CGFloat](repeating: .infinity, count: stateCount)
        var previous = [Int](repeating: -1, count: stateCount)
        var sourcePorts = [Int](repeating: -1, count: stateCount)
        var queue = MinHeap()
        var goals: [Int: [Int]] = [:]
        for (index, port) in ends.enumerated() {
            guard let point = grid.index(of: port.escape), !grid.blocked[point] else { continue }
            goals[point, default: []].append(index)
        }
        guard !goals.isEmpty else { return nil }
        func heuristic(_ point: CGPoint) -> CGFloat {
            var best = CGFloat.infinity
            for port in ends {
                best = min(best, manhattan(point, port.escape) + manhattan(port.escape, port.boundary) + port.penalty)
            }
            return best
        }
        for (index, port) in starts.enumerated() {
            guard let point = grid.index(of: port.escape), !grid.blocked[point] else { continue }
            let state = point * 3 + port.axis.rawValue
            let distance = manhattan(port.boundary, port.escape) + port.penalty
            if distance < distances[state] {
                distances[state] = distance
                sourcePorts[state] = index
                queue.push(Entry(state: state, cost: distance, priority: distance + heuristic(port.escape)))
            }
        }
        var bestCost = CGFloat.infinity
        var bestState = -1
        var bestEnd = -1
        while let entry = queue.pop() {
            if entry.priority >= bestCost - epsilon { break }
            if entry.cost > distances[entry.state] + epsilon { continue }
            let pointIndex = entry.state / 3
            let lastAxis = Axis(rawValue: entry.state % 3) ?? .none
            if let options = goals[pointIndex] {
                for endIndex in options {
                    let port = ends[endIndex]
                    let bend = lastAxis == .none || lastAxis == port.axis ? 0 : turnPenalty
                    let cost = entry.cost + manhattan(port.escape, port.boundary) + port.penalty + bend
                    if cost < bestCost - epsilon {
                        bestCost = cost
                        bestState = entry.state
                        bestEnd = endIndex
                    }
                }
            }
            for step in grid.neighbours(of: pointIndex) {
                let state = step.index * 3 + step.axis.rawValue
                let bend = lastAxis == .none || lastAxis == step.axis ? 0 : turnPenalty
                let cost = entry.cost + step.distance + bend
                if cost < distances[state] - epsilon {
                    distances[state] = cost
                    previous[state] = entry.state
                    sourcePorts[state] = sourcePorts[entry.state]
                    let priority = cost + heuristic(grid.point(at: step.index))
                    queue.push(Entry(state: state, cost: cost, priority: priority))
                }
            }
        }
        guard bestState >= 0, bestEnd >= 0, sourcePorts[bestState] >= 0 else { return nil }
        let startIndex = sourcePorts[bestState]
        var points: [CGPoint] = []
        var state = bestState
        while state >= 0 {
            points.append(grid.point(at: state / 3))
            state = previous[state]
        }
        points.reverse()
        points.insert(starts[startIndex].boundary, at: 0)
        points.append(ends[bestEnd].boundary)
        return simplify(points)
    }

    private static func ports(
        node: RoutingNode, nodes: [RoutingNode], preference: Preference, clearance: CGFloat
    ) -> [Port] {
        let otherObstacles = nodes.filter(\.isObstacle).flatMap { other in
            (other.id == node.id ? [] : [other.rect]) + other.additionalObstacles
        }.map { $0.insetBy(dx: -clearance, dy: -clearance) }
        let orderedSides = preference.isFixed ? [preference.side]
            : [preference.side] + Side.allCases.filter { $0 != preference.side }
        var result: [Port] = []
        for side in orderedSides {
            var fractions: [CGFloat] = []
            for fraction in preference.isFixed ? [preference.fraction] : [preference.fraction, 0.5, 0.2, 0.8] {
                if !fractions.contains(where: { abs($0 - fraction) <= epsilon }) { fractions.append(fraction) }
            }
            for fraction in fractions {
                let boundary = boundaryPoint(node, side: side, fraction: fraction, fixed: preference.isFixed)
                var escape = boundary
                switch side {
                case .left: escape.x -= clearance
                case .right: escape.x += clearance
                case .top: escape.y -= clearance
                case .bottom: escape.y += clearance
                }
                guard !otherObstacles.contains(where: { inside(escape, $0) || intersectsInterior(boundary, escape, $0) }) else { continue }
                let sidePenalty: CGFloat = side == preference.side ? 0 : max(24, clearance * 3)
                let fractionPenalty = abs(fraction - preference.fraction) * 12
                result.append(Port(boundary: boundary, escape: escape, axis: side.axis, penalty: sidePenalty + fractionPenalty))
                break
            }
        }
        return result
    }

    private struct Step { var index: Int; var axis: Axis; var distance: CGFloat }

    /// Coordinate-compressed orthogonal visibility grid. Its size follows
    /// obstacle geometry, rather than a pixel resolution or a node-count cap.
    private struct Grid {
        var xs: [CGFloat]
        var ys: [CGFloat]
        var blocked: [Bool]
        var horizontal: [Bool]
        var vertical: [Bool]
        var width: Int { xs.count }
        var height: Int { ys.count }
        var count: Int { width * height }

        init(obstacles: [CGRect], ports: [Port], clearance: CGFloat) {
            var xValues = obstacles.flatMap { [$0.minX, $0.maxX] } + ports.map { $0.escape.x }
            var yValues = obstacles.flatMap { [$0.minY, $0.maxY] } + ports.map { $0.escape.y }
            let margin = max(24, clearance * 2)
            if let left = xValues.min(), let right = xValues.max(), let top = yValues.min(), let bottom = yValues.max() {
                xValues += [left - margin, right + margin]
                yValues += [top - margin, bottom + margin]
            }
            xs = unique(xValues)
            ys = unique(yValues)
            blocked = [Bool](repeating: false, count: xs.count * ys.count)
            horizontal = [Bool](repeating: false, count: max(0, xs.count - 1) * ys.count)
            vertical = [Bool](repeating: false, count: xs.count * max(0, ys.count - 1))
            for row in ys.indices {
                for column in xs.indices {
                    let point = CGPoint(x: xs[column], y: ys[row])
                    blocked[row * xs.count + column] = obstacles.contains { inside(point, $0) }
                    if column + 1 < xs.count {
                        let next = CGPoint(x: xs[column + 1], y: ys[row])
                        horizontal[row * (xs.count - 1) + column] = !obstacles.contains { intersectsInterior(point, next, $0) }
                    }
                    if row + 1 < ys.count {
                        let next = CGPoint(x: xs[column], y: ys[row + 1])
                        vertical[row * xs.count + column] = !obstacles.contains { intersectsInterior(point, next, $0) }
                    }
                }
            }
        }

        func point(at index: Int) -> CGPoint { CGPoint(x: xs[index % width], y: ys[index / width]) }

        func index(of point: CGPoint) -> Int? {
            guard let column = xs.firstIndex(where: { abs($0 - point.x) <= epsilon }),
                  let row = ys.firstIndex(where: { abs($0 - point.y) <= epsilon }) else { return nil }
            return row * width + column
        }

        func neighbours(of index: Int) -> [Step] {
            let column = index % width
            let row = index / width
            var result: [Step] = []
            if column > 0, horizontal[row * (width - 1) + column - 1], !blocked[index - 1] {
                result.append(Step(index: index - 1, axis: .horizontal, distance: xs[column] - xs[column - 1]))
            }
            if column + 1 < width, horizontal[row * (width - 1) + column], !blocked[index + 1] {
                result.append(Step(index: index + 1, axis: .horizontal, distance: xs[column + 1] - xs[column]))
            }
            if row > 0, vertical[(row - 1) * width + column], !blocked[index - width] {
                result.append(Step(index: index - width, axis: .vertical, distance: ys[row] - ys[row - 1]))
            }
            if row + 1 < height, vertical[row * width + column], !blocked[index + width] {
                result.append(Step(index: index + width, axis: .vertical, distance: ys[row + 1] - ys[row]))
            }
            return result
        }
    }

    private struct Entry { var state: Int; var cost: CGFloat; var priority: CGFloat }
    private struct MinHeap {
        var entries: [Entry] = []
        mutating func push(_ entry: Entry) {
            entries.append(entry)
            var child = entries.count - 1
            while child > 0 {
                let parent = (child - 1) / 2
                if !precedes(entries[child], entries[parent]) { break }
                entries.swapAt(child, parent)
                child = parent
            }
        }
        mutating func pop() -> Entry? {
            guard let first = entries.first else { return nil }
            let last = entries.removeLast()
            if !entries.isEmpty {
                entries[0] = last
                var parent = 0
                while true {
                    let left = parent * 2 + 1
                    if left >= entries.count { break }
                    let right = left + 1
                    let child = right < entries.count && precedes(entries[right], entries[left]) ? right : left
                    if !precedes(entries[child], entries[parent]) { break }
                    entries.swapAt(child, parent)
                    parent = child
                }
            }
            return first
        }
        private func precedes(_ lhs: Entry, _ rhs: Entry) -> Bool {
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            if lhs.cost != rhs.cost { return lhs.cost < rhs.cost }
            return lhs.state < rhs.state
        }
    }

    private static func validNodes(_ nodes: [RoutingNode]) -> [RoutingNode] {
        var seen: Set<UUID> = []
        return nodes.sorted { lhs, rhs in
            if lhs.id != rhs.id { return lhs.id.uuidString < rhs.id.uuidString }
            if lhs.rect.minX != rhs.rect.minX { return lhs.rect.minX < rhs.rect.minX }
            return lhs.rect.minY < rhs.rect.minY
        }.compactMap { node in
            let rect = node.rect.standardized
            guard isFinite(rect), rect.width > 0, rect.height > 0, seen.insert(node.id).inserted else { return nil }
            let anchorRect = node.anchorRect.standardized
            guard isFinite(anchorRect), anchorRect.width > 0, anchorRect.height > 0 else { return nil }
            let additional = node.additionalObstacles.map(\.standardized).filter {
                isFinite($0) && $0.width > epsilon && $0.height > epsilon
            }
            return RoutingNode(id: node.id, rect: rect, anchorRect: anchorRect, additionalObstacles: additional,
                               isObstacle: node.isObstacle, boundaryShape: node.boundaryShape, cornerRadius: node.cornerRadius)
        }
    }

    private static func safePadding(_ value: CGFloat) -> CGFloat { value.isFinite ? max(0, value) : 12 }
    private static func isFinite(_ rect: CGRect) -> Bool {
        [rect.minX, rect.maxX, rect.minY, rect.maxY, rect.width, rect.height].allSatisfy { $0.isFinite }
    }
    private static func centre(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    private static func facingSide(_ source: CGRect, _ target: CGRect) -> Side {
        let dx = target.midX - source.midX
        let dy = target.midY - source.midY
        if abs(dx) / max(source.width, 1) >= abs(dy) / max(source.height, 1) { return dx >= 0 ? .right : .left }
        return dy >= 0 ? .bottom : .top
    }
    private static func boundaryPoint(_ rect: CGRect, side: Side, fraction: CGFloat) -> CGPoint {
        let t = min(0.95, max(0.05, fraction))
        switch side {
        case .left: return CGPoint(x: rect.minX, y: rect.minY + rect.height * t)
        case .right: return CGPoint(x: rect.maxX, y: rect.minY + rect.height * t)
        case .top: return CGPoint(x: rect.minX + rect.width * t, y: rect.minY)
        case .bottom: return CGPoint(x: rect.minX + rect.width * t, y: rect.maxY)
        }
    }
    private static func boundaryPoint(_ node: RoutingNode, side: Side, fraction: CGFloat, fixed: Bool) -> CGPoint {
        let rectangle = node.anchorRect
        let point = boundaryPoint(rectangle, side: side, fraction: fraction)
        if !fixed, !node.isObstacle, node.boundaryShape == .roundedRectangle {
            let radius = min(max(0, node.cornerRadius), min(rectangle.width, rectangle.height) / 2)
            guard radius > 0 else { return point }
            switch side {
            case .left, .right:
                let offset = max(rectangle.minY + radius - point.y, 0, point.y - (rectangle.maxY - radius))
                let inset = radius - sqrt(max(0, radius * radius - offset * offset))
                return CGPoint(x: side == .left ? rectangle.minX + inset : rectangle.maxX - inset, y: point.y)
            case .top, .bottom:
                let offset = max(rectangle.minX + radius - point.x, 0, point.x - (rectangle.maxX - radius))
                let inset = radius - sqrt(max(0, radius * radius - offset * offset))
                return CGPoint(x: point.x, y: side == .top ? rectangle.minY + inset : rectangle.maxY - inset)
            }
        }
        // Fixed midpoint ports and real Card obstacles retain their exact
        // rectangle behavior. Floating Frame exits intersect the chosen lane
        // with the shape before path search, keeping nested Card avoidance safe.
        guard !fixed, !node.isObstacle, node.boundaryShape == .ellipse || node.boundaryShape == .diamond else { return point }
        let radiusX = rectangle.width / 2, radiusY = rectangle.height / 2
        switch side {
        case .left, .right:
            let normalized = abs((point.y - rectangle.midY) / radiusY)
            let extent = node.boundaryShape == .ellipse ? sqrt(max(0, 1 - normalized * normalized)) : max(0, 1 - normalized)
            return CGPoint(x: rectangle.midX + (side == .right ? 1 : -1) * radiusX * extent, y: point.y)
        case .top, .bottom:
            let normalized = abs((point.x - rectangle.midX) / radiusX)
            let extent = node.boundaryShape == .ellipse ? sqrt(max(0, 1 - normalized * normalized)) : max(0, 1 - normalized)
            return CGPoint(x: point.x, y: rectangle.midY + (side == .bottom ? 1 : -1) * radiusY * extent)
        }
    }
    private static func inside(_ point: CGPoint, _ rect: CGRect) -> Bool {
        point.x > rect.minX + epsilon && point.x < rect.maxX - epsilon
            && point.y > rect.minY + epsilon && point.y < rect.maxY - epsilon
    }
    private static func intersectsInterior(_ a: CGPoint, _ b: CGPoint, _ rect: CGRect) -> Bool {
        if abs(a.y - b.y) <= epsilon {
            return a.y > rect.minY + epsilon && a.y < rect.maxY - epsilon
                && max(min(a.x, b.x), rect.minX) < min(max(a.x, b.x), rect.maxX) - epsilon
        }
        if abs(a.x - b.x) <= epsilon {
            return a.x > rect.minX + epsilon && a.x < rect.maxX - epsilon
                && max(min(a.y, b.y), rect.minY) < min(max(a.y, b.y), rect.maxY) - epsilon
        }
        return true
    }
    private static func manhattan(_ a: CGPoint, _ b: CGPoint) -> CGFloat { abs(a.x - b.x) + abs(a.y - b.y) }
    private static func unique(_ values: [CGFloat]) -> [CGFloat] {
        var result: [CGFloat] = []
        for value in values.filter({ $0.isFinite }).sorted() {
            if result.last.map({ abs($0 - value) > epsilon }) ?? true { result.append(value) }
        }
        return result
    }
    private static func simplify(_ points: [CGPoint]) -> [CGPoint] {
        var result: [CGPoint] = []
        for point in points {
            if let last = result.last, manhattan(last, point) <= epsilon { continue }
            if result.count >= 2 {
                let a = result[result.count - 2]
                let b = result[result.count - 1]
                let horizontal = abs(a.y - b.y) <= epsilon && abs(b.y - point.y) <= epsilon
                let vertical = abs(a.x - b.x) <= epsilon && abs(b.x - point.x) <= epsilon
                if horizontal || vertical { result.removeLast() }
            }
            result.append(point)
        }
        return result
    }
}
