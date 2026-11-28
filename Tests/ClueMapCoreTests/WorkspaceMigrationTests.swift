import Foundation
import Testing
@testable import ClueMapCore

struct WorkspaceMigrationTests {
    private func directory() throws -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func oldWorkspaceMigratesWithoutReplacingBytesUntilSave() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let a = ClueCard(header: "Existing note", content: [ContentBlock(kind: .text, text: "Preserve this")], position: MapPoint(x: 240, y: 180))
        let b = ClueCard(header: "Another note", position: MapPoint(x: 720, y: 260))
        let edge = Connection(a: a.id, b: b.id)
        let board = ClueBoard(name: "Project A", cards: [a, b], connections: [edge], viewport: CanvasViewport(origin: MapPoint(x: 80, y: 120), magnification: 1.5))
        let original = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        json["schemaVersion"] = 1
        var boards = try #require(json["boards"] as? [[String: Any]])
        var viewport = try #require(boards[0]["viewport"] as? [String: Any])
        viewport.removeValue(forKey: "isCentered")
        boards[0]["viewport"] = viewport
        var connections = try #require(boards[0]["connections"] as? [[String: Any]])
        connections[0].removeValue(forKey: "type")
        connections[0].removeValue(forKey: "style")
        connections[0].removeValue(forKey: "appearance")
        boards[0]["connections"] = connections
        json["boards"] = boards
        let oldBytes = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        let repository = WorkspaceRepository(directoryURL: directory)
        try oldBytes.write(to: repository.documentURL)
        let loadedDocument = try await repository.load()
        let loaded = try #require(loadedDocument)
        #expect(loaded.schemaVersion == WorkspaceDocument.currentSchemaVersion)
        #expect(!loaded.boards[0].connections[0].hasBoundPorts)
        #expect(loaded.boards[0].connections[0].aPort == nil && loaded.boards[0].connections[0].bPort == nil)
        #expect(loaded.boards[0].cards == original.boards[0].cards)
        #expect(loaded.boards[0].connections[0].style == .polyline)
        #expect(!loaded.boards[0].viewport.isCentered)
        #expect(loaded.boards[0].viewport.origin == MapPoint(x: 80, y: 120))
        #expect(try Data(contentsOf: repository.documentURL) == oldBytes)
        try await repository.save(loaded)
        let reopenedDocument = try await WorkspaceRepository(directoryURL: directory).load()
        let reopened = try #require(reopenedDocument)
        #expect(reopened == loaded)
        #expect(try Data(contentsOf: repository.documentURL) != oldBytes)
    }

    @Test func stylesAndNegativeCameraCoordinatesRoundTrip() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cards = [ClueCard(header: "Left", position: MapPoint(x: -640, y: -320)),
                     ClueCard(header: "Middle"), ClueCard(header: "Right")]
        let edges = [Connection(a: cards[0].id, b: cards[1].id, style: .straight, aPort: .right, bPort: .left),
                     Connection(a: cards[1].id, b: cards[2].id, style: .curve, aPort: .top, bPort: .bottom),
                     Connection(a: cards[0].id, b: cards[2].id, style: .polyline, aPort: .left, bPort: .right)]
        let board = ClueBoard(name: "Negative world", cards: cards, connections: edges,
                              viewport: CanvasViewport(origin: MapPoint(x: -400, y: -180), magnification: 2))
        let document = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(document)
        let loadedDocument = try await WorkspaceRepository(directoryURL: directory).load()
        let loaded = try #require(loadedDocument)
        #expect(loaded == document)
        #expect(loaded.boards[0].viewport.isCentered)
        #expect(loaded.boards[0].connections.map(\.style) == [.straight, .curve, .polyline])
        #expect(loaded.boards[0].connections.map(\.aPort) == [.right, .top, .left])
        #expect(loaded.boards[0].connections.map(\.bPort) == [.left, .bottom, .right])
    }

    @Test func schemaTwoPreservesStylesAndRelationshipsWithoutInventingPorts() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cards = [ClueCard(header: "A"), ClueCard(header: "B"), ClueCard(header: "C")]
        let edges = [Connection(a: cards[0].id, b: cards[1].id, style: .straight),
                     Connection(a: cards[1].id, b: cards[2].id, style: .curve),
                     Connection(a: cards[0].id, b: cards[2].id, style: .polyline)]
        let board = ClueBoard(name: "Existing board", cards: cards, connections: edges)
        let original = WorkspaceDocument(schemaVersion: 2, selectedBoardID: board.id, boards: [board])
        let oldBytes = try JSONEncoder().encode(original)
        let repository = WorkspaceRepository(directoryURL: directory)
        try oldBytes.write(to: repository.documentURL)
        let loadedDocument = try await repository.load()
        let loaded = try #require(loadedDocument)
        #expect(loaded.schemaVersion == WorkspaceDocument.currentSchemaVersion)
        #expect(loaded.boards == original.boards)
        #expect(loaded.boards[0].connections == edges)
        #expect(loaded.boards[0].connections.allSatisfy { !$0.hasBoundPorts && $0.aPort == nil && $0.bPort == nil })
        #expect(try Data(contentsOf: repository.documentURL) == oldBytes)
        try await repository.save(loaded)
        let reopenedDocument = try await WorkspaceRepository(directoryURL: directory).load()
        #expect(reopenedDocument == loaded)
    }

    @Test func migrationStillDetectsOutsideChangesBeforeSaving() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = WorkspaceRepository(directoryURL: directory)
        let legacy = Data("{\"schemaVersion\":1,\"boards\":[]}".utf8)
        try legacy.write(to: repository.documentURL)
        let loadedDocument = try await repository.load()
        let loaded = try #require(loadedDocument)
        let external = Data("{\"schemaVersion\":1,\"boards\":[],\"outside\":true}".utf8)
        try external.write(to: repository.documentURL)
        do {
            try await repository.save(loaded)
            Issue.record("Migration overwrote outside changes")
        } catch { #expect(error as? WorkspaceRepositoryError == .externallyModified) }
        #expect(try Data(contentsOf: repository.documentURL) == external)
    }

    @Test func schemaThreeAddsAppearanceWithoutChangingTypesOrSavedPins() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cards = [ClueCard(header: "A"), ClueCard(header: "B"), ClueCard(header: "C")]
        let pinned = Connection(a: cards[0].id, b: cards[1].id, style: .curve, aPort: .top, bPort: .bottom)
        let unbound = Connection(a: cards[1].id, b: cards[2].id, style: .straight)
        let board = ClueBoard(name: "Existing", cards: cards, connections: [pinned, unbound])
        let document = WorkspaceDocument(schemaVersion: 3, selectedBoardID: board.id, boards: [board])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
        var boards = try #require(json["boards"] as? [[String: Any]])
        var edges = try #require(boards[0]["connections"] as? [[String: Any]])
        for index in edges.indices {
            edges[index].removeValue(forKey: "type")
            edges[index].removeValue(forKey: "appearance")
        }
        boards[0]["connections"] = edges
        json["boards"] = boards
        let original = try JSONSerialization.data(withJSONObject: json)
        let repository = WorkspaceRepository(directoryURL: directory)
        try original.write(to: repository.documentURL)

        let loaded = try #require(try await repository.load())
        #expect(loaded.schemaVersion == WorkspaceDocument.currentSchemaVersion)
        #expect(loaded.boards[0].cards == cards)
        #expect(loaded.boards[0].connections[0] == pinned)
        #expect(loaded.boards[0].connections[0].appearance == .standard)
        #expect(loaded.boards[0].connections[1] == unbound)
        #expect(loaded.boards[0].connections[1].type == .free)
        #expect(loaded.boards[0].connections[1].appearance == .freeDefault)
        #expect(try Data(contentsOf: repository.documentURL) == original)
        try await repository.save(loaded)
        let reopened = try await WorkspaceRepository(directoryURL: directory).load()
        #expect(reopened == loaded)
    }

    @Test func schemaFourSeparatesFreeTypeFromShapeAndKeepsRelationshipsAndPaint() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cards = (0..<5).map { ClueCard(header: "Existing \($0)", content: [ContentBlock(kind: .text, text: "Preserve user content")]) }
        let paint = ConnectionAppearance(width: 4, color: ConnectionColor(red: 0.15, green: 0.35, blue: 0.75),
                                         opacity: 0.48, pattern: .longDashed)
        let edges = [
            Connection(a: cards[0].id, b: cards[1].id, style: .curve, aPort: .top, bPort: .bottom, appearance: paint),
            Connection(a: cards[0].id, b: cards[2].id, style: .straight, aPort: .right, bPort: .left, appearance: paint, type: .free),
            Connection(a: cards[0].id, b: cards[3].id, style: .polyline, appearance: paint),
            Connection(a: cards[0].id, b: cards[4].id, style: .curve, aPort: .left, appearance: paint)
        ]
        let board = ClueBoard(name: "Existing", cards: cards, connections: edges)
        let document = WorkspaceDocument(schemaVersion: 4, selectedBoardID: board.id, boards: [board])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
        var boards = try #require(json["boards"] as? [[String: Any]])
        var legacyEdges = try #require(boards[0]["connections"] as? [[String: Any]])
        for index in legacyEdges.indices { legacyEdges[index].removeValue(forKey: "type") }
        legacyEdges[1]["style"] = "free"
        boards[0]["connections"] = legacyEdges
        json["boards"] = boards
        let bytes = try JSONSerialization.data(withJSONObject: json)
        let repository = WorkspaceRepository(directoryURL: directory)
        try bytes.write(to: repository.documentURL)
        let loaded = try #require(try await repository.load())
        #expect(loaded.schemaVersion == WorkspaceDocument.currentSchemaVersion)
        #expect(loaded.boards[0].cards == cards)
        #expect(loaded.boards[0].connections == edges)
        #expect(loaded.boards[0].connections.map(\.type) == [.anchored, .free, .free, .free])
        #expect(loaded.boards[0].connections.map(\.style) == [.curve, .straight, .polyline, .curve])
        #expect(loaded.boards[0].connections.allSatisfy { $0.appearance == paint })
        #expect(try Data(contentsOf: repository.documentURL) == bytes)
        try await repository.save(loaded)
        let reopened = try await WorkspaceRepository(directoryURL: directory).load()
        #expect(reopened == loaded)
    }

    @Test func explicitAnchoredTypeProvidesEditableDefaultsAndUnknownTypesAreProtected() async throws {
        let a = UUID(), b = UUID()
        var edge = Connection(a: a, b: b, type: .anchored)
        #expect(edge.type == .anchored && edge.aPort == .right && edge.bPort == .left)
        edge.aPort = .bottom
        edge.bPort = .top
        let encoded = try JSONEncoder().encode(edge)
        let decoded = try JSONDecoder().decode(Connection.self, from: encoded)
        #expect(decoded == edge)
        var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json["type"] = "unknown"
        let unknownType = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Connection.self, from: unknownType) }
        json["type"] = ConnectionType.anchored.rawValue
        json["style"] = "unknown"
        let unknownShape = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Connection.self, from: unknownShape) }
    }
}
