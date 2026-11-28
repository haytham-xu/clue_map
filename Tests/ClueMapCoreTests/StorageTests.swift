import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import ClueMapCore

struct StorageTests {
    private func temporaryDirectory() throws -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func imageData() throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 128, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 96))
        let image = try #require(context.makeImage())
        let output = try #require(CFDataCreateMutable(nil, 0))
        let destination = try #require(CGImageDestinationCreateWithData(
            output, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    @Test func missingWorkspaceDoesNotCreateEmptyFile() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = WorkspaceRepository(directoryURL: directory)
        let loaded = try await repository.load()
        #expect(loaded == nil)
        #expect(!FileManager.default.fileExists(atPath: repository.documentURL.path))
    }

    @Test func roundTripKeepsBoardsMixedContentAndPositionsIndependent() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let assets = AssetRepository(directoryURL: directory.appendingPathComponent("assets"))
        let asset = try assets.importImage(data: imageData())
        let cardA = ClueCard(
            header: "Wiki 摘录",
            content: [ContentBlock(kind: .text, text: "原文与自己的想法"),
                      ContentBlock(kind: .link, text: "来源", url: "https://example.com"),
                      ContentBlock(kind: .image, assetID: asset)],
            details: [ContentBlock(kind: .text, text: "折叠备注")],
            position: MapPoint(x: 245, y: 180), isDetailsExpanded: true
        )
        let neighbor = ClueCard(header: "同事的话", position: MapPoint(x: 740, y: 190))
        let projectA = ClueBoard(
            name: "Project A", cards: [cardA, neighbor],
            connections: [Connection(a: cardA.id, b: neighbor.id)],
            viewport: CanvasViewport(origin: MapPoint(x: 70, y: 95), magnification: 0.85)
        )
        let projectB = ClueBoard(name: "Project B", cards: [ClueCard(header: "独立材料")])
        let document = WorkspaceDocument(selectedBoardID: projectA.id, boards: [projectA, projectB])
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(document)
        let reopened = try await WorkspaceRepository(directoryURL: directory).load()
        #expect(reopened == document)
        #expect(reopened?.boards[1].connections.isEmpty == true)
        #expect(reopened?.boards[0].cards[0].details[0].text == "折叠备注")
        #expect(try Data(contentsOf: assets.url(for: asset)) == imageData())
    }

    @Test func corruptWorkspaceCannotBeOverwrittenAfterFailedLoad() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = WorkspaceRepository(directoryURL: directory)
        let corrupt = Data("{ broken json".utf8)
        try corrupt.write(to: repository.documentURL)
        do {
            _ = try await repository.load()
            Issue.record("Corrupt JSON was accepted")
        } catch {
            #expect(error is WorkspaceRepositoryError)
        }
        do {
            try await repository.save(WorkspaceDocument())
            Issue.record("A corrupt workspace was overwritten")
        } catch {
            #expect(error as? WorkspaceRepositoryError == .protectedDocument)
        }
        #expect(try Data(contentsOf: repository.documentURL) == corrupt)
    }

    @Test func unsupportedSchemaIsPreservedEvenIfSaveComesFirst() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = WorkspaceRepository(directoryURL: directory)
        let future = Data("{\"schemaVersion\":99,\"futureBoards\":[]}".utf8)
        try future.write(to: repository.documentURL)
        do {
            try await repository.save(WorkspaceDocument())
            Issue.record("An unsupported schema was overwritten")
        } catch {
            #expect(error as? WorkspaceRepositoryError == .unsupportedSchema(99))
        }
        #expect(try Data(contentsOf: repository.documentURL) == future)
    }

    @Test func invalidConnectionDoesNotReplaceLastGoodWorkspace() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = WorkspaceRepository(directoryURL: directory)
        let first = ClueCard(header: "first")
        let board = ClueBoard(name: "valid", cards: [first])
        let valid = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
        try await repository.save(valid)
        let original = try Data(contentsOf: repository.documentURL)
        var invalid = valid
        invalid.boards[0].connections = [Connection(a: first.id, b: UUID())]
        do {
            try await repository.save(invalid)
            Issue.record("A dangling connection was saved")
        } catch {
            #expect(error is WorkspaceRepositoryError)
        }
        #expect(try Data(contentsOf: repository.documentURL) == original)
    }

    @Test func customAppearanceAndFreeTypeRoundTripTogether() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cards = (0...ConnectionPattern.allCases.count).map { ClueCard(header: "Card \($0)") }
        let edges = ConnectionPattern.allCases.enumerated().map { index, pattern in
            Connection(a: cards[0].id, b: cards[index + 1].id, style: index == 0 ? .straight : .curve,
                aPort: index == 0 ? nil : .right, bPort: index == 0 ? nil : .left,
                appearance: ConnectionAppearance(width: 3.5, color: ConnectionColor(red: 0.23, green: 0.47, blue: 0.81),
                    opacity: 0.42, pattern: pattern), type: index == 0 ? .free : .anchored)
        }
        let board = ClueBoard(name: "Appearance", cards: cards, connections: edges)
        let document = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(document)
        let reopened = try await WorkspaceRepository(directoryURL: directory).load()
        #expect(reopened == document)
        #expect(reopened?.boards[0].connections[0].type == .free)
        #expect(reopened?.boards[0].connections[0].style == .straight)
        #expect(reopened?.boards[0].connections.map(\.appearance.pattern) == ConnectionPattern.allCases)
    }

    @Test func invalidAppearanceCannotReplaceValidData() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cards = [ClueCard(header: "A"), ClueCard(header: "B")]
        let edge = Connection(a: cards[0].id, b: cards[1].id, style: .straight, type: .free)
        let board = ClueBoard(name: "Safe", cards: cards, connections: [edge])
        let document = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(document)
        let original = try Data(contentsOf: repository.documentURL)
        let invalidAppearances = [
            ConnectionAppearance(width: -.infinity), ConnectionAppearance(width: -1),
            ConnectionAppearance(opacity: 1.5), ConnectionAppearance(opacity: .nan),
            ConnectionAppearance(color: ConnectionColor(red: 1.5, green: 0.5, blue: 0.5))
        ]
        for appearance in invalidAppearances {
            var invalid = document
            invalid.boards[0].connections[0].appearance = appearance
            do {
                try await repository.save(invalid)
                Issue.record("Invalid appearance replaced valid data")
            } catch { #expect(error is WorkspaceRepositoryError) }
            #expect(try Data(contentsOf: repository.documentURL) == original)
        }
    }

    @Test func malformedStoredAppearanceProtectsOriginalBytes() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cards = [ClueCard(header: "A"), ClueCard(header: "B")]
        let board = ClueBoard(name: "Safe", cards: cards, connections: [Connection(a: cards[0].id, b: cards[1].id, style: .straight, type: .free)])
        let document = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
        var boards = try #require(json["boards"] as? [[String: Any]])
        var connections = try #require(boards[0]["connections"] as? [[String: Any]])
        var appearance = try #require(connections[0]["appearance"] as? [String: Any])
        appearance["opacity"] = 2
        connections[0]["appearance"] = appearance
        boards[0]["connections"] = connections
        json["boards"] = boards
        let bytes = try JSONSerialization.data(withJSONObject: json)
        let repository = WorkspaceRepository(directoryURL: directory)
        try bytes.write(to: repository.documentURL)
        do {
            _ = try await repository.load()
            Issue.record("Invalid appearance loaded")
        } catch { #expect(error is WorkspaceRepositoryError) }
        do {
            try await repository.save(document)
            Issue.record("Invalid stored appearance was overwritten")
        } catch { #expect(error as? WorkspaceRepositoryError == .protectedDocument) }
        #expect(try Data(contentsOf: repository.documentURL) == bytes)
    }

    @Test func externalChangesAreNotClobbered() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(WorkspaceDocument())
        let external = try JSONEncoder().encode(WorkspaceDocument(boards: [ClueBoard(name: "external")]))
        try external.write(to: repository.documentURL)
        do {
            try await repository.save(WorkspaceDocument(boards: [ClueBoard(name: "local")]))
            Issue.record("External edits were overwritten")
        } catch {
            #expect(error as? WorkspaceRepositoryError == .externallyModified)
        }
        #expect(try Data(contentsOf: repository.documentURL) == external)
    }

    @Test func importedImageSurvivesOriginalFileRemovalAndHasBoundedPreview() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let assets = AssetRepository(directoryURL: directory.appendingPathComponent("assets"))
        let original = directory.appendingPathComponent("original.png")
        let bytes = try imageData()
        try bytes.write(to: original)
        let asset = try assets.importImage(at: original)
        try FileManager.default.removeItem(at: original)
        #expect(try Data(contentsOf: assets.url(for: asset)) == bytes)
        let preview = try assets.thumbnailData(assetID: asset, maxPixelSize: 24)
        let source = try #require(CGImageSourceCreateWithData(preview as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 24)
        #expect(image.height == 18)
    }

    @Test func invalidImageAndTraversalReferencesAreRejected() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let assets = AssetRepository(directoryURL: directory.appendingPathComponent("assets"))
        #expect(throws: AssetRepositoryError.invalidImage) {
            try assets.importImage(data: Data("not an image".utf8))
        }
        for reference in ["../workspace.json", "subdir/image.png", "%2e%2e/image.png"] {
            #expect(throws: AssetRepositoryError.invalidIdentifier) {
                try assets.url(for: reference)
            }
        }
        let outside = directory.appendingPathComponent("outside.png")
        try imageData().write(to: outside)
        let linkID = UUID().uuidString.lowercased() + ".png"
        try FileManager.default.createDirectory(at: assets.directoryURL, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: assets.directoryURL.appendingPathComponent(linkID), withDestinationURL: outside
        )
        #expect(throws: AssetRepositoryError.invalidIdentifier) {
            try assets.url(for: linkID)
        }
    }
}
