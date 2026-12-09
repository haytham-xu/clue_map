import Foundation

/// A clipboard snapshot retains presentation and relative layout, with fresh
/// identities assigned on every paste. Managed media can be shared safely.
public struct CanvasSelectionCopy: Codable, Sendable {
    public var version = 1
    public var cards: [ClueCard]
    public var frames: [ClueFrame]
    public var connections: [Connection]
    public var groups: [ClueGroup]
    public var order: [UUID]

    public init(board: ClueBoard, selection: Set<UUID>) {
        cards = board.cards.filter { selection.contains($0.id) }
        frames = board.frames.filter { selection.contains($0.id) }
        connections = board.connections.filter { selection.contains($0.a) && selection.contains($0.b) }
        groups = board.groups.filter { Set($0.memberIDs).isSubset(of: selection) }
        order = board.orderedElementIDs.filter { selection.contains($0) }
    }

    public var isValid: Bool {
        let ids = cards.map(\.id) + frames.map(\.id)
        let available = Set(ids)
        let valid = version == 1 && !ids.isEmpty && available.count == ids.count
            && Set(order) == available && order.count == ids.count
            && cards.allSatisfy {
                $0.position.x.isFinite && $0.position.y.isFinite && $0.width.isFinite && $0.width > 0
                    && ($0.height.map { $0.isFinite && ClueCard.heightRange.contains($0) } ?? true)
                    && $0.hasValidTextStyles
            }
            && frames.allSatisfy { $0.isValid }
            && connections.allSatisfy {
                available.contains($0.a) && available.contains($0.b) && $0.a != $0.b && $0.appearance.isValid
                    && ($0.type != .anchored || $0.hasBoundPorts)
                    && ($0.waypoints + $0.freeWaypoints).allSatisfy { $0.x.isFinite && $0.y.isFinite }
            }
        guard valid else { return false }
        for card in cards {
            let blocks = card.content + card.details
            guard Set(blocks.map(\.id)).count == blocks.count,
                  blocks.allSatisfy({ $0.assetID.map(AssetRepository.isValidIdentifier) ?? true }) else { return false }
        }
        let pairs = connections.map { [$0.a.uuidString, $0.b.uuidString].sorted().joined(separator: "/") }
        guard Set(pairs).count == pairs.count, Set(connections.map(\.id)).count == connections.count else { return false }
        var grouped = Set<UUID>()
        var groupIDs = Set<UUID>()
        for group in groups {
            let members = Set(group.memberIDs)
            guard members.count >= 2, members.count == group.memberIDs.count, members.isSubset(of: available),
                  grouped.isDisjoint(with: members), groupIDs.insert(group.id).inserted,
                  !available.contains(group.id) else { return false }
            grouped.formUnion(members)
        }
        return true
    }

    public func materialized(at origin: MapPoint) throws -> CanvasSelectionCopy {
        guard isValid, origin.x.isFinite, origin.y.isFinite else { throw CocoaError(.coderInvalidValue) }
        var result = self
        let ids = Dictionary(uniqueKeysWithValues: order.map { ($0, UUID()) })
        let positions = cards.map(\.position) + frames.map(\.position)
        let dx = origin.x - (positions.map(\.x).min() ?? 0)
        let dy = origin.y - (positions.map(\.y).min() ?? 0)
        func shifted(_ point: MapPoint) -> MapPoint { MapPoint(x: point.x + dx, y: point.y + dy) }
        result.cards = cards.map { card in
            var copy = card
            copy.id = ids[card.id]!
            copy.position = shifted(card.position)
            copy.content = card.content.map { var block = $0; block.id = UUID(); return block }
            copy.details = card.details.map { var block = $0; block.id = UUID(); return block }
            return copy
        }
        result.frames = frames.map { frame in
            var copy = frame; copy.id = ids[frame.id]!; copy.position = shifted(frame.position); return copy
        }
        result.connections = connections.map { connection in
            var copy = connection
            copy.id = UUID(); copy.a = ids[connection.a]!; copy.b = ids[connection.b]!
            copy.waypoints = connection.waypoints.map(shifted)
            copy.freeWaypoints = connection.freeWaypoints.map(shifted)
            return copy
        }
        result.groups = groups.map { ClueGroup(memberIDs: $0.memberIDs.compactMap { ids[$0] }) }
        result.order = order.compactMap { ids[$0] }
        guard result.isValid else { throw CocoaError(.coderInvalidValue) }
        return result
    }
}
