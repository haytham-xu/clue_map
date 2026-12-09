import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct BoardImportTests {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    @Test func importsSampleInEmptySpaceWithNativeContentAndOneUndo() async throws {
        try await fixture { store, host, surface, original in
            let input = try String(contentsOf: root.appendingPathComponent("examples/ai-research.clue-map.json"), encoding: .utf8)
            let existingBounds = surface.canvas.fullCardBounds.values.map { $0 }
                + surface.canvas.frameBounds.values.map { $0 }
            try await store.importBoardJSON(input, into: original.id)
            try await settle(host)
            let board = try #require(store.currentBoard)
            let cards = Array(board.cards.dropFirst(original.cards.count))
            let frames = Array(board.frames.dropFirst(original.frames.count))
            #expect(cards.count == 3 && frames.count == 2 && board.connections.count == original.connections.count + 4)
            #expect(Array(board.cards.prefix(original.cards.count)) == original.cards)
            #expect(Array(board.frames.prefix(original.frames.count)) == original.frames)
            #expect(board.name == original.name && board.references.hasPrefix(original.references))
            #expect(board.references.contains("A calmer research workflow"))
            #expect(cards.filter(\.isNote).count == 1)
            let importedIDs = Set(cards.map(\.id) + frames.map(\.id))
            #expect(store.selectedElementIDs == importedIDs)
            #expect(board.connections.suffix(4).allSatisfy { importedIDs.contains($0.a) && importedIDs.contains($0.b) })
            let rectangles = importedIDs.compactMap { surface.canvas.nodeBounds[$0] }
            #expect(rectangles.count == 5)
            for (index, rect) in rectangles.enumerated() {
                #expect(existingBounds.allSatisfy { !rect.intersects($0) })
                #expect(rectangles.dropFirst(index + 1).allSatisfy { !rect.intersects($0) })
            }
            #expect(surface.canvas.routedLines.count == board.connections.count)
            store.undo()
            try await settle(host)
            #expect(store.currentBoard?.cards == original.cards && store.currentBoard?.frames == original.frames)
            #expect(store.currentBoard?.connections == original.connections && store.currentBoard?.references == original.references)
            #expect(store.currentBoard?.layerOrder == original.layerOrder)
            store.redo()
            try await settle(host)
            #expect(store.currentBoard?.cards == board.cards && store.currentBoard?.frames == board.frames)
            #expect(store.currentBoard?.connections == board.connections)
            await store.flush()
            #expect(try await store.repository.load()?.boards.first?.cards == board.cards)
        }
    }

    @Test func repeatedImportsIgnoreCoordinatesAndAvoidLongNativeCards() async throws {
        try await fixture { store, host, surface, original in
            let input = """
            {"format":"clue-map","version":1,"nodes":[
            {"id":"a","type":"card","title":"Long research","x":0,"y":0,"width":200,
             "content":[{"type":"markdown","text":"\(String(repeating: "A finding with supporting context. ", count: 100))"}]},
            {"id":"b","type":"card","title":"Peer","x":0,"y":0},
            {"id":"c","type":"shape","shape":"ellipse","text":"Next step","x":0,"y":0},
            {"id":"d","type":"text","text":"\(String(repeating: "Remember the source. ", count: 20))","x":0,"y":0}
            ],"edges":[{"from":"a","to":"b"}]}
            """
            for _ in 0..<2 {
                try await store.importBoardJSON(input, into: original.id)
                try await settle(host)
            }
            let board = try #require(store.currentBoard)
            #expect(board.cards.count == original.cards.count + 4)
            #expect(board.frames.count == original.frames.count + 4)
            let ids = board.cards.map(\.id) + board.frames.map(\.id)
            #expect(Set(ids).count == ids.count)
            let importedIDs = Set(ids).subtracting(original.cards.map(\.id) + original.frames.map(\.id))
            let rectangles = importedIDs.compactMap { surface.canvas.nodeBounds[$0] }
            for (index, rect) in rectangles.enumerated() {
                #expect(rectangles.dropFirst(index + 1).allSatisfy { !rect.intersects($0) })
                #expect(original.cards.allSatisfy { rect.minX > $0.position.x + ClueCardGeometry.displayWidth(for: $0) })
            }
            #expect(board.cards.prefix(original.cards.count).elementsEqual(original.cards))
        }
    }

    @Test func malformedCancelledAndStaleDestinationImportsNeverChangeBoards() async throws {
        try await fixture { store, host, surface, original in
            let input = #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"Imported"}]}"#
            let before = store.workspace.boards
            do {
                try await store.importBoardJSON(input.replacingOccurrences(of: "\"title\"", with: "\"typo\""), into: original.id)
                Issue.record("Invalid input unexpectedly imported")
            } catch { #expect(error is BoardExchangeError) }
            #expect(store.workspace.boards == before)
            let task = Task { try await store.importBoardJSON(input, into: original.id) }
            task.cancel()
            do { try await task.value; Issue.record("Cancelled import unexpectedly succeeded") }
            catch { #expect(error is CancellationError) }
            #expect(store.workspace.boards == before)
            store.beginBoardImport()
            #expect(store.boardImportRequest?.boardID == original.id)
            store.boardImportRequest = nil
            store.createBoard(name: "Other Board")
            let other = store.workspace.boards
            do { try await store.importBoardJSON(input, into: original.id); Issue.record("Stale destination accepted") }
            catch { #expect(error is BoardExchangeError) }
            #expect(store.workspace.boards == other)
        }
    }

    @Test func fileInputIsUTF8BoundedAndUsesTheSameParser() async throws {
        let url = root.appendingPathComponent("examples/ai-research.clue-map.json")
        let value = try await Task.detached { try BoardImportFile.read(url) }.value
        #expect(try BoardExchange.decode(value).nodes.count == 5)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let invalid = directory.appendingPathComponent("invalid.json")
        try Data([0xff, 0xfe, 0xff]).write(to: invalid)
        #expect(throws: BoardExchangeError.self) { try BoardImportFile.read(invalid) }
        let oversized = directory.appendingPathComponent("large.json")
        try Data(repeating: 32, count: BoardExchange.maximumBytes + 1).write(to: oversized)
        #expect(throws: BoardExchangeError.self) { try BoardImportFile.read(oversized) }
        #expect(throws: BoardExchangeError.self) { try BoardImportFile.read(directory) }
    }

    @Test func compactImportToolbarKeepsEveryNativeButtonSeparate() async throws {
        try await fixture { store, host, _, board in
            store.inspectCard(board.cards[0].id)
            host.window?.setContentSize(CGSize(width: 960, height: 720))
            try await settle(host)
            let identifiers = ["clue-map-shape-filledRoundedRectangle", "clue-map-shape-roundedRectangle",
                "clue-map-shape-ellipse", "clue-map-shape-text", "clue-map-import-board",
                "clue-map-add-media", "clue-map-new-card", "clue-map-references-toggle", "clue-map-inspector-toggle"]
            let buttons = views(NSButton.self, in: host)
            let bounds = try identifiers.map { identifier in
                let button = try #require(buttons.first { $0.identifier?.rawValue == identifier })
                return button.convert(button.bounds, to: host)
            }
            for (index, rect) in bounds.enumerated() {
                #expect(host.bounds.contains(rect))
                #expect(bounds.dropFirst(index + 1).allSatisfy { !rect.intersects($0) })
            }
        }
    }

    private func fixture(_ work: @MainActor (AppStore, NSHostingView<MainView>, ClueCanvasScrollView, ClueBoard) async throws -> Void) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let card = ClueCard(header: "Existing evidence", content: [ContentBlock(kind: .text, text: "Do not move this Card.")],
            details: [ContentBlock(kind: .text, text: "Expanded supporting notes stay in place.")],
            position: MapPoint(x: -160, y: -80), isDetailsExpanded: true, width: 280, automaticallySizesWidth: false)
        let frame = ClueFrame(title: "Existing area", position: MapPoint(x: 350, y: -160), width: 400, height: 500,
            shape: .roundedRectangle)
        let board = ClueBoard(name: "Import destination", cards: [card], references: "Keep these references.", frames: [frame])
        try await WorkspaceRepository(directoryURL: directory).save(WorkspaceDocument(selectedBoardID: board.id, boards: [board]))
        let store = AppStore(directoryURL: directory, preferences: nil)
        await store.load()
        let host = NSHostingView(rootView: MainView(store: store))
        let window = NSWindow(contentRect: CGRect(x: -10000, y: -10000, width: 1400, height: 900),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { store.boardImportRequest = nil; store.clearSelection(); window.close() }
        try await settle(host)
        let surface = try #require(views(ClueCanvasScrollView.self, in: host).first)
        do {
            try await work(store, host, surface, board)
            await store.flush()
        } catch { await store.flush(); throw error }
        try FileManager.default.removeItem(at: directory)
    }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }
    private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        view.layoutSubtreeIfNeeded()
    }
}
