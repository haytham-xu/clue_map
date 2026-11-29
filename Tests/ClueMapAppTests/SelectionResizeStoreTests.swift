import AppKit
import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor
struct SelectionResizeStoreTests {
    @Test func mixedResizeIsLiveAndOneGeometryUndoKeepsUnrelatedContent() async throws {
        let a = ClueCard(header: "A", content: [ContentBlock(kind: .text, text: "Original material")],
            position: MapPoint(x: 10, y: 20), width: 200, isNote: true)
        let b = ClueCard(header: "B", position: MapPoint(x: 310, y: 220), width: 180, height: 80, automaticallySizesWidth: false)
        let frame = ClueFrame(title: "Cluster", position: MapPoint(x: -40, y: -30), width: 600, height: 400,
            shape: .ellipse, text: "Center text", fillColor: .accent, titlePosition: .bottomRight, titlePlacement: .inside)
        try await fixture(cards: [a, b], frames: [frame]) { store, board, _ in
            let manager = store.undoManager
            store.selectElements([a.id, b.id, frame.id]); manager.removeAllActions()
            let first = [a.id: geometry(30, 50, 300, 180), b.id: geometry(430, 320, 240, 140), frame.id: geometry(-40, -30, 800, 520)]
            store.resizeElements(first, final: false)
            #expect(card(store, a.id)?.position == first[a.id]?.position && card(store, a.id)?.width == 300)
            #expect(store.currentBoard?.frames[0].width == 800 && !manager.canUndo)
            var content = try #require(card(store, a.id)); content.header = "Keep this newer title"
            content.content.append(ContentBlock(kind: .markdown, text: "## Keep this source"))
            store.saveNote(NoteID(boardID: board.id, cardID: a.id), draft: content, final: false)
            let final = [a.id: geometry(40, 60, 350, 210), b.id: geometry(500, 350, 290, 160), frame.id: geometry(-40, -30, 940, 630)]
            store.resizeElements(final, final: true)
            #expect(card(store, a.id)?.height == 210 && card(store, a.id)?.automaticallySizesWidth == false)
            #expect(store.currentBoard?.groups == board.groups && store.currentBoard?.orderedElementIDs == board.orderedElementIDs)
            manager.undo()
            #expect(card(store, a.id)?.position == a.position && card(store, a.id)?.width == a.width && card(store, a.id)?.height == a.height)
            #expect(card(store, a.id)?.automaticallySizesWidth == a.automaticallySizesWidth)
            #expect(card(store, a.id)?.header == content.header && card(store, a.id)?.content == content.content)
            #expect(card(store, b.id) == b && store.currentBoard?.frames[0] == frame)
            #expect(!manager.canUndo && manager.canRedo)
            manager.redo()
            #expect(card(store, a.id)?.width == 350 && card(store, a.id)?.content == content.content)
            #expect(store.currentBoard?.frames[0].position == final[frame.id]?.position && store.currentBoard?.frames[0].width == 940)
            #expect(store.currentBoard?.frames[0].titlePosition == .bottomRight && store.currentBoard?.frames[0].titlePlacement == .inside)
        }
    }

    @Test func cancellationRestoresNaturalSizingAndLeavesCheckpointedText() async throws {
        let a = ClueCard(header: "Automatic", position: MapPoint(x: 20, y: 30), width: 200, isNote: true)
        let frame = ClueFrame(title: "Frame", width: 500, height: 300)
        try await fixture(cards: [a], frames: [frame]) { store, board, _ in
            store.selectElements([a.id, frame.id]); store.undoManager.removeAllActions()
            store.resizeElements([a.id: geometry(70, 100, 400, 220), frame.id: geometry(0, 0, 750, 450)], final: false)
            var edited = try #require(card(store, a.id)); edited.header = "Keep checkpointed text"
            store.saveNote(NoteID(boardID: board.id, cardID: a.id), draft: edited, final: false)
            store.cancelElementResize()
            #expect(card(store, a.id)?.position == a.position && card(store, a.id)?.width == a.width)
            #expect(card(store, a.id)?.height == nil && card(store, a.id)?.automaticallySizesWidth == true)
            #expect(card(store, a.id)?.header == edited.header && store.currentBoard?.frames[0] == frame)
            #expect(!store.undoManager.canUndo)
            store.cancelElementResize()
            #expect(card(store, a.id)?.header == edited.header)
        }
    }

    @Test func navigationFinishesOriginalBoardAndRejectsAnOldCallbackWithSharedIDs() async throws {
        let a = ClueCard(header: "Source", width: 200, height: 100)
        let b = ClueCard(header: "Peer", position: MapPoint(x: 300, y: 50), width: 200, height: 100)
        let otherA = ClueCard(id: a.id, header: "Destination identity", width: 160, height: 90)
        let otherB = ClueCard(id: b.id, header: "Destination peer", position: MapPoint(x: 220, y: 0), width: 170, height: 90)
        let destination = ClueBoard(name: "Other Board", cards: [otherA, otherB])
        try await fixture(cards: [a, b], extraBoards: [destination]) { store, board, _ in
            let sourceManager = store.undoManager
            store.selectElements([a.id, b.id]); sourceManager.removeAllActions()
            let resized = [a.id: geometry(0, 0, 300, 180), b.id: geometry(420, 70, 300, 180)]
            store.resizeElements(resized, final: false, in: board.id)
            store.selectBoard(destination.id)
            #expect(sourceManager.canUndo && card(store, a.id, in: board.id)?.width == 300)
            store.selectElements([a.id, b.id])
            store.resizeElements([a.id: geometry(900, 900, 700, 500), b.id: geometry(1400, 900, 700, 500)], final: true, in: board.id)
            #expect(store.currentBoard?.cards == [otherA, otherB])
            store.resizeElements([a.id: geometry(0, 0, 320, 200), b.id: geometry(440, 0, 340, 200)], final: false, in: destination.id)
            store.cancelElementResize(in: board.id)
            #expect(card(store, a.id)?.width == 320 && card(store, b.id)?.width == 340)
            store.cancelElementResize(in: destination.id)
            #expect(store.currentBoard?.cards == [otherA, otherB])
            sourceManager.undo()
            #expect(card(store, a.id, in: board.id) == a && card(store, b.id, in: board.id) == b)
            #expect(store.currentBoard?.id == destination.id && store.currentBoard?.cards == [otherA, otherB])
            sourceManager.redo()
            #expect(card(store, a.id, in: board.id)?.width == 300 && store.currentBoard?.cards == [otherA, otherB])
        }
    }

    @Test func anExternalGeometryFieldWinsOverAStaleResizeAndCancellation() async throws {
        let a = ClueCard(header: "Automatic", position: MapPoint(x: 20, y: 30), width: 200)
        let frame = ClueFrame(width: 500, height: 300)
        try await fixture(cards: [a], frames: [frame]) { store, board, _ in
            store.selectElements([a.id, frame.id]); store.undoManager.removeAllActions()
            store.resizeElements([a.id: geometry(70, 100, 400, 220), frame.id: geometry(0, 0, 750, 450)], final: false)
            var replacement = try #require(card(store, a.id)); replacement.position.x = 999
            _ = store.saveEditorDraft(NoteID(boardID: board.id, cardID: a.id), draft: replacement,
                destinationBoardID: board.id, final: false, geometryEdits: [.x])
            store.resizeElements([a.id: geometry(80, 120, 420, 230), frame.id: geometry(0, 0, 780, 460)], final: true)
            #expect(card(store, a.id)?.position == MapPoint(x: 999, y: a.position.y))
            #expect(card(store, a.id)?.width == a.width && card(store, a.id)?.height == nil && card(store, a.id)?.automaticallySizesWidth == true)
            #expect(store.currentBoard?.frames[0] == frame)
            store.cancelElementResize()
            #expect(card(store, a.id)?.position.x == 999)
        }
    }

    @Test func deletingAnActiveSelectionSettlesItsResizeAndLateEventsCannotRestoreIt() async throws {
        let a = ClueCard(header: "A", width: 200, height: 100)
        let frame = ClueFrame(title: "Cluster", width: 500, height: 300)
        try await fixture(cards: [a], frames: [frame]) { store, _, _ in
            store.selectElements([a.id, frame.id]); store.undoManager.removeAllActions()
            let resized = [a.id: geometry(0, 0, 300, 180), frame.id: geometry(0, 0, 700, 400)]
            store.resizeElements(resized, final: false)
            store.deleteSelection()
            store.resizeElements(resized, final: true); store.cancelElementResize()
            #expect(store.currentBoard?.cards.isEmpty == true && store.currentBoard?.frames.isEmpty == true)
            store.undoManager.undo()
            #expect(card(store, a.id)?.width == 300 && store.currentBoard?.frames[0].width == 700)
            store.undoManager.undo()
            #expect(card(store, a.id) == a && store.currentBoard?.frames[0] == frame)
            #expect(!store.undoManager.canUndo)
        }
    }

    @Test func closingImportsFollowGeometryUndoAndTerminationFinishesTheGesture() async throws {
        let a = ClueCard(header: "A", content: [ContentBlock(kind: .text, text: "Original")], width: 200)
        let frame = ClueFrame(width: 500, height: 300)
        try await fixture(cards: [a], frames: [frame]) { store, board, directory in
            let reference = NoteID(boardID: board.id, cardID: a.id)
            let draft = CardDraftSession.reusable(card: a, namespace: store.noteNamespace(for: reference), reportError: { _ in }, location: reference,
                editorSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3, geometryEdits: $4) }, save: { _ in })
            defer { draft.cancel() }
            #expect(draft.beginImport()); draft.requestSave()
            store.selectElements([a.id, frame.id]); store.undoManager.removeAllActions()
            let resized = [a.id: geometry(0, 0, 400, 240), frame.id: geometry(0, 0, 900, 500)]
            store.resizeElements(resized, final: true)
            #expect(draft.draft.width == 400 && draft.draft.height == 240 && draft.importsInFlight == 1)
            store.undoManager.undo()
            #expect(draft.draft.width == a.width && draft.draft.height == a.height && draft.draft.automaticallySizesWidth == a.automaticallySizesWidth)
            let imported = ContentBlock(kind: .markdown, text: "## Imported material")
            draft.completeImport([imported], isDetails: false, anchor: .after(a.content[0].id, in: a.content))
            #expect(card(store, a.id)?.content == a.content + [imported] && card(store, a.id)?.height == nil)
            store.selectElements([a.id, frame.id]); store.undoManager.removeAllActions()
            store.resizeElements(resized, final: false)
            store.prepareForTermination()
            #expect(store.isClosing && store.undoManager.canUndo)
            await store.flush()
            let saved = try #require(try await WorkspaceRepository(directoryURL: directory).load())
            #expect(saved.boards[0].cards[0].width == 400 && saved.boards[0].cards[0].content == a.content + [imported])
        }
    }

    @Test func invalidBatchIsAtomicAndNewFrameNamesRemainOptional() async throws {
        let a = ClueCard(header: "A", width: 200, height: 100)
        let frame = ClueFrame(width: 500, height: 300)
        try await fixture(cards: [a], frames: [frame]) { store, board, _ in
            store.selectElements([a.id, frame.id]); store.undoManager.removeAllActions()
            store.resizeElements([a.id: geometry(0, 0, 300, 180), frame.id: geometry(0, 0, .nan, 400)], final: true)
            #expect(store.currentBoard == board && !store.undoManager.canUndo)
            let created = try #require(store.createFrame(shape: .diamond))
            #expect(store.currentFrame?.id == created && store.currentFrame?.title.isEmpty == true && store.isFrameInspectorVisible)
            let text = try #require(store.createFrame(shape: .text))
            #expect(store.currentFrame?.id == text && !store.isFrameInspectorVisible)
        }
    }

    private func geometry(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CanvasElementGeometry {
        CanvasElementGeometry(position: MapPoint(x: x, y: y), width: width, height: height)
    }
    private func card(_ store: AppStore, _ id: UUID, in boardID: UUID? = nil) -> ClueCard? {
        store.workspace.boards.first { $0.id == (boardID ?? store.currentBoard?.id) }?.cards.first { $0.id == id }
    }
    private func fixture(cards: [ClueCard], frames: [ClueFrame] = [], extraBoards: [ClueBoard] = [],
                         work: @MainActor (AppStore, ClueBoard, URL) async throws -> Void) async throws {
        _ = NSApplication.shared
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        let board = ClueBoard(name: "Selection resizing", cards: cards, frames: frames)
        try await WorkspaceRepository(directoryURL: directory).save(WorkspaceDocument(selectedBoardID: board.id, boards: [board] + extraBoards))
        let store = AppStore(directoryURL: directory, preferences: nil); await store.load()
        defer { try? FileManager.default.removeItem(at: directory) }
        do { try await work(store, board, directory); await store.flush() }
        catch { await store.flush(); throw error }
    }
}
