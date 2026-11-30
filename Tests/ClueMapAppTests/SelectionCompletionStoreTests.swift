import AppKit
import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct SelectionCompletionStoreTests {
    @Test func clearingFocusClosesAndSavesTheFloatingDraftExactlyOnce() async throws {
        let source = ClueCard(header: "Original", content: [ContentBlock(kind: .text, text: "Existing material")],
            position: MapPoint(x: -180, y: -90), width: 200, height: 100, automaticallySizesWidth: false)
        let peer = ClueCard(header: "Unrelated", position: MapPoint(x: 220, y: 40))
        try await fixture(cards: [source, peer]) { store, board, _ in
            store.editCard(source.id)
            let reference = NoteID(boardID: board.id, cardID: source.id)
            var saves = 0
            let editing = session(store, reference, source, final: { saves += 1 })
            defer { editing.cancel() }
            editing.draft.header = "Completed edit"
            editing.draft.content.append(ContentBlock(kind: .markdown, text: "## Additional evidence"))
            store.clearSelection()
            #expect(saves == 1 && store.editor == nil)
            #expect(isUnfocused(store))
            let result = try #require(card(store, reference))
            #expect(result.header == "Completed edit" && result.content == editing.draft.content)
            #expect(result.position == source.position && result.width == source.width && result.height == source.height)
            #expect(store.currentBoard?.cards.first { $0.id == peer.id } == peer)
            store.clearSelection(); editing.requestSave()
            #expect(saves == 1 && card(store, reference) == result)
        }
    }

    @Test func pendingImportKeepsItsOriginalOwnerAfterFocusClearAndNavigation() async throws {
        let block = ContentBlock(kind: .text, text: "Existing section")
        let source = ClueCard(header: "Source", content: [block], position: MapPoint(x: 15, y: 35), width: 210)
        let other = ClueCard(header: "Destination contents")
        let destination = ClueBoard(name: "Other Board", cards: [other])
        try await fixture(cards: [source], extraBoards: [destination]) { store, board, _ in
            store.editCard(source.id)
            let reference = NoteID(boardID: board.id, cardID: source.id)
            var saves = 0
            let editing = session(store, reference, source, final: { saves += 1 })
            defer { editing.cancel() }
            #expect(editing.beginImport())
            editing.draft.header = "Save after import"
            store.clearSelection()
            #expect(store.editor == nil && isUnfocused(store) && saves == 0 && editing.importsInFlight == 1)
            store.selectBoard(destination.id)
            let imported = ContentBlock(kind: .markdown, text: "## Imported source")
            editing.completeImport([imported], isDetails: false, anchor: .after(block.id, in: source.content))
            let result = try #require(card(store, reference))
            #expect(saves == 1 && result.header == "Save after import" && result.content == [block, imported])
            #expect(result.position == source.position && result.width == source.width && result.height == source.height)
            #expect(store.currentBoard?.id == destination.id && store.currentBoard?.cards == [other])
            editing.requestSave(); store.clearSelection()
            #expect(saves == 1)
        }
    }

    @Test func aDeletedDismissedDraftCannotReturnFromItsPendingImport() async throws {
        let source = ClueCard(header: "Remove after dismiss", content: [ContentBlock(kind: .text, text: "Original")])
        try await fixture(cards: [source]) { store, board, _ in
            store.editCard(source.id)
            let reference = NoteID(boardID: board.id, cardID: source.id)
            let editing = session(store, reference, source)
            defer { editing.cancel() }
            #expect(editing.beginImport())
            editing.draft.header = "Pending edit"
            store.clearSelection(); store.selectCard(source.id); store.deleteSelection()
            editing.completeImport([ContentBlock(kind: .markdown, text: "## Late source")],
                isDetails: false, anchor: .start(in: source.content))
            #expect(store.editor == nil && card(store, reference) == nil && store.currentBoard?.cards.isEmpty == true)
            #expect(editing.importsInFlight == 0)
        }
    }

    @Test func focusClearFinishesReferencesAndFramePropertiesWithoutChangingGeometry() async throws {
        let source = ClueCard(header: "Keep body", content: [ContentBlock(kind: .text, text: "Evidence")],
            position: MapPoint(x: 50, y: 80), width: 230, height: 110, automaticallySizesWidth: false)
        let frame = ClueFrame(title: "Category", position: MapPoint(x: -40, y: -30), width: 520, height: 300)
        try await fixture(cards: [source], frames: [frame]) { store, board, _ in
            let manager = store.undoManager
            store.toggleReferencesInspector(); manager.removeAllActions()
            store.setBoardReferences(board.id, text: "Board source")
            #expect(!manager.canUndo)
            store.clearSelection()
            #expect(isUnfocused(store) && store.currentBoard?.references == "Board source" && manager.canUndo)
            manager.undo()
            #expect(store.currentBoard?.references == board.references && !manager.canUndo)
            manager.redo()
            let reference = NoteID(boardID: board.id, cardID: source.id)
            store.toggleReferencesInspector(); manager.removeAllActions()
            store.setCardReferences(reference, text: "Card source")
            store.clearSelection()
            #expect(isUnfocused(store) && card(store, reference)?.references == "Card source")
            #expect(card(store, reference)?.content == source.content && card(store, reference)?.position == source.position)
            manager.undo()
            #expect(card(store, reference)?.references == source.references && !manager.canUndo)
            store.selectFrame(frame.id); manager.removeAllActions()
            store.setFrameEditingGesture(true)
            store.updateFrame(frame.id, coalescing: true) {
                $0.title = "Completed category"; $0.titlePosition = .bottomRight; $0.titlePlacement = .inside
            }
            #expect(!manager.canUndo)
            store.clearSelection()
            let editedFrame = try #require(store.currentBoard?.frames.first)
            #expect(isUnfocused(store) && editedFrame.title == "Completed category" && editedFrame.titlePosition == .bottomRight)
            #expect(editedFrame.titlePlacement == .inside && editedFrame.position == frame.position)
            #expect(editedFrame.width == frame.width && editedFrame.height == frame.height)
            manager.undo()
            #expect(store.currentBoard?.frames == [frame] && !manager.canUndo)
            #expect(store.currentBoard?.cards == [source])
        }
    }

    @Test func focusClearCommitsTheLatestCollectiveResizeAsOneUndo() async throws {
        let source = ClueCard(header: "Original", content: [ContentBlock(kind: .text, text: "Keep contents")],
            position: MapPoint(x: 20, y: 30), width: 200, height: 100)
        let frame = ClueFrame(title: "Keep style", width: 500, height: 300, fillColor: .accent)
        try await fixture(cards: [source], frames: [frame]) { store, board, _ in
            let reference = NoteID(boardID: board.id, cardID: source.id), manager = store.undoManager
            store.selectElements([source.id, frame.id]); manager.removeAllActions()
            store.resizeElements([
                source.id: CanvasElementGeometry(position: MapPoint(x: 40, y: 60), width: 320, height: 180),
                frame.id: CanvasElementGeometry(position: MapPoint(x: -20, y: -10), width: 740, height: 440)
            ], final: false)
            #expect(!manager.canUndo)
            store.clearSelection()
            #expect(isUnfocused(store) && card(store, reference)?.width == 320 && store.currentBoard?.frames.first?.width == 740)
            #expect(card(store, reference)?.content == source.content && store.currentBoard?.frames.first?.fillColor == frame.fillColor)
            store.clearSelection()
            manager.undo()
            #expect(card(store, reference) == source && store.currentBoard?.frames == [frame] && !manager.canUndo)
            manager.redo()
            #expect(card(store, reference)?.width == 320 && store.currentBoard?.frames.first?.height == 440)
            #expect(store.selectedElementIDs == [source.id, frame.id] && store.editor == nil)
            #expect(!store.isFrameInspectorVisible && !store.isConnectionInspectorVisible && !store.isReferencesInspectorVisible)
        }
    }

    @Test func emptyElementSelectionUsesTheSameDraftAndReferencesCompletion() async throws {
        let source = ClueCard(header: "Original", content: [ContentBlock(kind: .text, text: "Keep this body")],
            position: MapPoint(x: 30, y: 40), width: 220, height: 100, automaticallySizesWidth: false)
        try await fixture(cards: [source]) { store, board, _ in
            let reference = NoteID(boardID: board.id, cardID: source.id)
            store.editCard(source.id)
            var saves = 0
            let editing = session(store, reference, source, final: { saves += 1 })
            defer { editing.cancel() }
            editing.draft.header = "Completed through empty selection"
            store.toggleReferencesInspector()
            store.setCardReferences(reference, text: "Keep citation")
            store.selectElements([])
            let result = try #require(card(store, reference))
            #expect(saves == 1 && store.editor == nil && isUnfocused(store))
            #expect(result.header == "Completed through empty selection" && result.references == "Keep citation")
            #expect(result.content == source.content && result.position == source.position && result.width == source.width && result.height == source.height)
            store.selectElements([]); editing.requestSave()
            #expect(saves == 1)
        }
    }

    private func session(_ store: AppStore, _ reference: NoteID, _ card: ClueCard,
                         final: @escaping () -> Void = {}) -> CardDraftSession {
        CardDraftSession.reusable(card: card, namespace: store.noteNamespace(for: reference), reportError: { _ in }, location: reference,
            editorSave: { owner, draft, destination, finishing, fields in
                if finishing { final() }
                return store.saveEditorDraft(owner, draft: draft, destinationBoardID: destination, final: finishing, geometryEdits: fields)
            }, save: { _ in })
    }
    private func card(_ store: AppStore, _ reference: NoteID) -> ClueCard? {
        store.workspace.boards.first { $0.id == reference.boardID }?.cards.first { $0.id == reference.cardID }
    }
    private func isUnfocused(_ store: AppStore) -> Bool {
        store.selectedElementIDs.isEmpty && store.selectedCardID == nil && store.selectedFrameID == nil
            && store.selectedConnectionID == nil && !store.isFrameInspectorVisible && !store.isConnectionInspectorVisible && !store.isReferencesInspectorVisible
    }
    private func fixture(cards: [ClueCard], frames: [ClueFrame] = [], extraBoards: [ClueBoard] = [],
                         work: @MainActor (AppStore, ClueBoard, URL) async throws -> Void) async throws {
        _ = NSApplication.shared
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        let board = ClueBoard(name: "Selection completion", cards: cards, frames: frames)
        try await WorkspaceRepository(directoryURL: directory).save(WorkspaceDocument(selectedBoardID: board.id, boards: [board] + extraBoards))
        let store = AppStore(directoryURL: directory, preferences: nil); await store.load()
        defer { try? FileManager.default.removeItem(at: directory) }
        do { try await work(store, board, directory); await store.flush() }
        catch { await store.flush(); throw error }
    }
}
