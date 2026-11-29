import Foundation

public enum WorkspaceRepositoryError: LocalizedError, Equatable, Sendable {
    case unsupportedSchema(Int)
    case invalidDocument(String)
    case protectedDocument
    case externallyModified

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version):
            return "This workspace uses an unsupported format (version \(version)). The existing file has been preserved."
        case .invalidDocument(let reason):
            return "The workspace could not be read: \(reason). The existing file has been preserved."
        case .protectedDocument:
            return "Saving is disabled because the existing workspace could not be safely loaded."
        case .externallyModified:
            return "The workspace file changed outside Clue Map. Reload before saving to avoid overwriting it."
        }
    }
}

/// Serializes reads and atomic writes; failed loads never turn into a blank overwrite.
public actor WorkspaceRepository {
    public nonisolated let directoryURL: URL
    public nonisolated var documentURL: URL {
        directoryURL.appendingPathComponent(Self.documentFileName)
    }
    public static let documentFileName = "workspace.json"

    private var didLoad = false
    private var isProtected = false
    private var lastDiskData: Data?

    private struct SchemaHeader: Decodable {
        let schemaVersion: Int
    }

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    public func load() throws -> WorkspaceDocument? {
        guard FileManager.default.fileExists(atPath: documentURL.path) else {
            didLoad = true
            isProtected = false
            lastDiskData = nil
            return nil
        }
        do {
            let data = try Data(contentsOf: documentURL)
            if let header = try? JSONDecoder().decode(SchemaHeader.self, from: data),
               !Self.readableSchemaVersions.contains(header.schemaVersion) {
                throw WorkspaceRepositoryError.unsupportedSchema(header.schemaVersion)
            }
            var document: WorkspaceDocument
            do {
                document = try JSONDecoder().decode(WorkspaceDocument.self, from: data)
            } catch {
                throw WorkspaceRepositoryError.invalidDocument("invalid or incomplete JSON")
            }
            guard Self.readableSchemaVersions.contains(document.schemaVersion) else {
                throw WorkspaceRepositoryError.unsupportedSchema(document.schemaVersion)
            }
            // Upgrade only the in-memory representation. The old bytes stay on
            // disk until a successful atomic save, and still protect outside edits.
            if document.schemaVersion < WorkspaceDocument.currentSchemaVersion {
                document.schemaVersion = WorkspaceDocument.currentSchemaVersion
            }
            try Self.validate(document)
            didLoad = true
            isProtected = false
            lastDiskData = data
            return document
        } catch {
            isProtected = true
            throw error
        }
    }

    public func save(_ document: WorkspaceDocument) throws {
        guard !isProtected else { throw WorkspaceRepositoryError.protectedDocument }
        if !didLoad { _ = try load() }
        try Self.validate(document)

        let diskData = FileManager.default.fileExists(atPath: documentURL.path)
            ? try Data(contentsOf: documentURL) : nil
        guard diskData == lastDiskData else {
            isProtected = true
            throw WorkspaceRepositoryError.externallyModified
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(document)
        if data == lastDiskData { return }
        try FileManager.default.createDirectory(
            at: directoryURL, withIntermediateDirectories: true
        )
        // Foundation writes a sibling temporary file, then replaces the destination.
        try data.write(to: documentURL, options: .atomic)
        lastDiskData = data
    }

    private static let readableSchemaVersions = Set(1...WorkspaceDocument.currentSchemaVersion)

    private static func validate(_ document: WorkspaceDocument) throws {
        guard document.schemaVersion == WorkspaceDocument.currentSchemaVersion else {
            throw WorkspaceRepositoryError.unsupportedSchema(document.schemaVersion)
        }
        let boardIDs = document.boards.map(\.id)
        guard Set(boardIDs).count == boardIDs.count else {
            throw WorkspaceRepositoryError.invalidDocument("duplicate board identifiers")
        }
        if let selected = document.selectedBoardID, !boardIDs.contains(selected) {
            throw WorkspaceRepositoryError.invalidDocument("missing selected board")
        }
        for board in document.boards {
            let cardIDs = board.cards.map(\.id)
            let frameIDs = board.frames.map(\.id)
            let endpointIDs = cardIDs + frameIDs
            guard Set(endpointIDs).count == endpointIDs.count else {
                throw WorkspaceRepositoryError.invalidDocument("duplicate container identifiers")
            }
            let availableElements = Set(endpointIDs)
            guard Set(board.layerOrder).count == board.layerOrder.count,
                  board.layerOrder.allSatisfy({ availableElements.contains($0) }) else {
                throw WorkspaceRepositoryError.invalidDocument("invalid element layer order")
            }
            var groupIDs = Set<UUID>()
            var groupedElements = Set<UUID>()
            for group in board.groups {
                let members = Set(group.memberIDs)
                guard groupIDs.insert(group.id).inserted, !availableElements.contains(group.id),
                      members.count >= 2, members.count == group.memberIDs.count,
                      members.isSubset(of: availableElements), groupedElements.isDisjoint(with: members) else {
                    throw WorkspaceRepositoryError.invalidDocument("invalid or overlapping element group")
                }
                groupedElements.formUnion(members)
            }
            guard board.viewport.origin.x.isFinite, board.viewport.origin.y.isFinite,
                  board.viewport.magnification.isFinite, board.viewport.magnification > 0 else {
                throw WorkspaceRepositoryError.invalidDocument("invalid viewport")
            }
            for card in board.cards {
                guard card.position.x.isFinite, card.position.y.isFinite,
                      card.width.isFinite, card.width > 0,
                      card.height.map({ $0.isFinite && ClueCard.heightRange.contains($0) }) ?? true else {
                    throw WorkspaceRepositoryError.invalidDocument("invalid container geometry")
                }
                let blocks = card.content + card.details
                guard Set(blocks.map(\.id)).count == blocks.count else {
                    throw WorkspaceRepositoryError.invalidDocument("duplicate content identifiers")
                }
                for block in blocks {
                    if let assetID = block.assetID, !AssetRepository.isValidIdentifier(assetID) {
                        throw WorkspaceRepositoryError.invalidDocument("invalid media reference")
                    }
                }
            }
            for frame in board.frames {
                guard frame.position.x.isFinite, frame.position.y.isFinite,
                      frame.width.isFinite, frame.width > 0, frame.height.isFinite, frame.height > 0 else {
                    throw WorkspaceRepositoryError.invalidDocument("invalid frame geometry")
                }
                guard frame.appearance.isValid else {
                    throw WorkspaceRepositoryError.invalidDocument("invalid frame appearance")
                }
                guard (frame.fillColor?.isValid ?? true), frame.fillOpacity.isFinite,
                      (0...1).contains(frame.fillOpacity) else {
                    throw WorkspaceRepositoryError.invalidDocument("invalid frame fill")
                }
            }
            var connectionIDs = Set<UUID>()
            var pairs = Set<String>()
            let availableCards = Set(endpointIDs)
            for connection in board.connections {
                guard connection.type != .anchored || connection.hasBoundPorts else {
                    throw WorkspaceRepositoryError.invalidDocument("anchored connection has missing endpoint ports")
                }
                guard connection.appearance.isValid else {
                    throw WorkspaceRepositoryError.invalidDocument("invalid connection appearance")
                }
                guard (connection.waypoints + connection.freeWaypoints).allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
                    throw WorkspaceRepositoryError.invalidDocument("invalid connection waypoints")
                }
                let pair = [connection.a.uuidString, connection.b.uuidString].sorted().joined(separator: "/")
                guard connectionIDs.insert(connection.id).inserted,
                      connection.a != connection.b,
                      availableCards.contains(connection.a), availableCards.contains(connection.b),
                      pairs.insert(pair).inserted else {
                    throw WorkspaceRepositoryError.invalidDocument("invalid or duplicate connection")
                }
            }
        }
    }
}
