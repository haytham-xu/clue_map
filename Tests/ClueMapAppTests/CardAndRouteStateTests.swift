import AppKit
import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor
struct CardAndRouteStateTests {
    @Test func closingDrainsExternalVideoImportAndRejectsNewEditors() async throws {
        try await withStore { store, directory in
            let id = try #require(store.createCard(header: "Existing"))
            let movie = directory.appendingPathComponent("source-video.mp4")
            try await AppSmokeTest.makeVideoFixture(at: movie)
            store.importMedia([movie])
            store.prepareForTermination()
            store.editCard(id)
            #expect(store.editor == nil && store.isClosing)
            #expect(store.createCard() == nil)
            await store.flush()
            #expect(store.currentBoard?.cards.contains { $0.content.first?.kind == .video } == true)
            let loaded = try await WorkspaceRepository(directoryURL: directory).load()
            #expect(loaded == store.workspace)
            store.cancelTermination()
            #expect(!store.isClosing)
        }
    }

    @Test func resizeUpdatesLiveAndCommitsOneUndoWithoutChangingContentOrPosition() async throws {
        try await withStore { store, directory in
            let id = try #require(store.createCard(blocks: [ContentBlock(kind: .text, text: "Keep this clue")], header: "Resizable"))
            let original = try #require(store.currentBoard?.cards.first)
            store.undoManager.removeAllActions()
            store.resizeCard(id, width: 450, height: 240, final: false)
            #expect(store.currentBoard?.cards.first?.width == 450)
            #expect(store.currentBoard?.cards.first?.height == 240)
            store.resizeCard(id, width: 540, height: 280, final: true)
            let resized = try #require(store.currentBoard?.cards.first)
            #expect(resized.position == original.position && resized.content == original.content)
            store.undo()
            #expect(store.currentBoard?.cards.first == original)
            #expect(!store.undoManager.canUndo)
            store.redo()
            #expect(store.currentBoard?.cards.first == resized)
            await store.flush()
            let reopened = try await WorkspaceRepository(directoryURL: directory).load()
            #expect(reopened?.boards.first?.cards.first == resized)
        }
    }

    @Test func cancelledResizeRestoresNaturalHeightAndOtherBoardStaysIndependent() async throws {
        try await withStore { store, _ in
            let a = try #require(store.currentBoard?.id)
            let id = try #require(store.createCard(header: "A"))
            let original = try #require(store.currentBoard?.cards.first)
            store.undoManager.removeAllActions()
            store.resizeCard(id, width: 500, height: 230, final: false)
            store.cancelCardResize(id)
            #expect(store.currentBoard?.cards.first == original)
            #expect(store.currentBoard?.cards.first?.height == nil)
            #expect(!store.undoManager.canUndo)
            store.createBoard(name: "B")
            _ = store.createCard(header: "Keep B")
            let other = try #require(store.currentBoard)
            store.selectBoard(a)
            store.resizeCard(id, width: 500, height: 230, final: true)
            store.undo()
            #expect(store.workspace.boards.first(where: { $0.id == other.id }) == other)
        }
    }

    @Test func freeRouteDragIsLiveUndoableAndKeepsAnchoredGuidesForSwitchingBack() async throws {
        try await withStore { store, directory in
            let a = try #require(store.createCard(header: "A"))
            let b = try #require(store.createCard(header: "B"))
            store.connectFreely(a, b)
            let edge = try #require(store.currentConnection)
            let anchors = [MapPoint(x: 180, y: 260), MapPoint(x: 420, y: 260)]
            _ = store.updateConnection(edge.id) { $0.waypoints = anchors }
            store.undoManager.removeAllActions()
            let guide = [MapPoint(x: 280, y: 180)]
            store.setFreeConnectionWaypoints(edge.id, waypoints: guide, final: false)
            #expect(store.currentConnection?.freeWaypoints == guide)
            store.setFreeConnectionWaypoints(edge.id, waypoints: guide, final: true)
            #expect(store.currentConnection?.waypoints == anchors)
            store.undo()
            #expect(store.currentConnection?.freeWaypoints.isEmpty == true)
            #expect(!store.undoManager.canUndo)
            store.redo()
            #expect(store.currentConnection?.freeWaypoints == guide)
            store.resetConnectionRoute(edge.id)
            #expect(store.currentConnection?.freeWaypoints.isEmpty == true)
            #expect(store.currentConnection?.waypoints == anchors)
            _ = store.updateConnection(edge.id) { $0.type = .anchored; $0.style = .curve }
            store.setConnectionWaypoints(edge.id, waypoints: guide, final: true)
            #expect(store.currentConnection?.waypoints == guide)
            store.resetConnectionRoute(edge.id)
            #expect(store.currentConnection?.waypoints.isEmpty == true)
            await store.flush()
            #expect(try await WorkspaceRepository(directoryURL: directory).load() == store.workspace)
        }
    }

    @Test func delayedCardSaveDoesNotCloseAnotherEditorOrUndoNewSize() async throws {
        try await withStore { store, _ in
            let a = try #require(store.createCard(header: "A"))
            var draft = try #require(store.currentBoard?.cards.first)
            draft.header = "Saved A"
            let b = try #require(store.createCard(header: "B"))
            store.resizeCard(a, width: 480, height: 180, final: true)
            store.editCard(b)
            store.saveCard(draft)
            #expect(store.editor?.id == b)
            #expect(store.currentBoard?.cards.first?.header == "Saved A")
            #expect(store.currentBoard?.cards.first?.width == 480 && store.currentBoard?.cards.first?.height == 180)
            store.editor = nil
        }
    }

    private func withStore(_ body: (AppStore, URL) async throws -> Void) async throws {
        _ = NSApplication.shared
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapAppTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory)
        await store.load()
        try await body(store, directory)
        await store.flush()
    }
}
