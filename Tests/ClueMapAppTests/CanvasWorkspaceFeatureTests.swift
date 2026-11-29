import AppKit
import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct CanvasWorkspaceFeatureTests {
    @Test func frameMovesIndependentlyAndConnectionsSurviveUndoAndReopen() async throws {
        try await fixture { store, reference, directory in
            let cardBefore = try #require(store.selectedNoteCard ?? store.currentBoard?.cards.first)
            let frameID = try #require(store.createFrame())
            let initial = try #require(store.currentFrame)
            store.moveFrame(frameID, to: MapPoint(x: 700, y: -200), final: false)
            store.moveFrame(frameID, to: MapPoint(x: 700, y: -200), final: true)
            #expect(store.currentBoard?.cards.first?.position == cardBefore.position)
            store.undoManager.undo()
            #expect(store.currentFrame == nil || store.currentBoard?.frames.first?.position == initial.position)
            store.undoManager.redo()
            #expect(store.currentBoard?.frames.first?.position == MapPoint(x: 700, y: -200))
            store.connect(frameID, from: .left, reference.cardID, to: .right)
            let edge = try #require(store.currentBoard?.connections.first)
            store.selectFrame(frameID); store.deleteSelection()
            #expect(store.currentBoard?.frames.isEmpty == true && store.currentBoard?.connections.isEmpty == true)
            store.undoManager.undo()
            #expect(store.currentBoard?.connections == [edge])
            await store.flush()
            let reopened = try await WorkspaceRepository(directoryURL: directory).load()
            #expect(reopened?.boards.first?.frames.count == 1 && reopened?.boards.first?.connections == [edge])
            #expect(NotesProjection.entries(workspace: store.workspace).count == 1)
        }
    }
    @Test func editorSavesOnlyExplicitGeometryAndReferencesAsOneUndo() async throws {
        try await fixture { store, reference, _ in
            let original = try #require(store.currentBoard?.cards.first)
            var draft = original
            draft.width = 12; draft.position.x = -480; draft.position.y = 99_000
            draft.references = "Reference A\nReference B"
            _ = store.saveEditorDraft(reference, draft: draft, destinationBoardID: reference.boardID, final: true, geometryEdits: [.width, .x])
            #expect(store.currentBoard?.cards.first?.width == 12)
            #expect(store.currentBoard?.cards.first?.position == MapPoint(x: -480, y: original.position.y))
            #expect(store.currentBoard?.cards.first?.references == draft.references)
            store.undoManager.undo()
            #expect(store.currentBoard?.cards.first == original)
        }
    }
    @Test func laterCanvasMovementWinsOverAClosingEditorsCoordinates() async throws {
        try await fixture { store, reference, _ in
            let card = try #require(store.currentBoard?.cards.first)
            let session = session(store, reference, card)
            defer { session.cancel() }
            #expect(session.beginImport())
            #expect(session.updateGeometry(.width, value: 24))
            #expect(session.updateGeometry(.x, value: -400))
            session.requestSave()
            let latest = MapPoint(x: 700, y: -300)
            store.moveCard(reference.cardID, to: latest, final: false)
            store.moveCard(reference.cardID, to: latest, final: true)
            session.completeImport([ContentBlock(kind: .text, text: "Late material")], isDetails: false, anchor: .start(in: card.content))
            #expect(store.currentBoard?.cards.first?.position == latest)
            #expect(store.currentBoard?.cards.first?.width == 24)
            #expect(store.currentBoard?.cards.first?.content.first?.text == "Late material")
            store.undoManager.undo()
            #expect(store.currentBoard?.cards.first?.position == latest)
        }
    }
    @Test func referencesPanelUpdatesClosingDraftWithoutReplacingItsBody() async throws {
        try await fixture { store, reference, _ in
            let card = try #require(store.currentBoard?.cards.first)
            let session = session(store, reference, card)
            defer { session.cancel() }
            #expect(session.beginImport())
            session.draft.header = "Unsaved title"
            session.requestSave()
            store.setCardReferences(reference, text: "Updated citation", final: true)
            session.completeImport([ContentBlock(kind: .text, text: "Imported body")], isDetails: false, anchor: .start(in: card.content))
            #expect(store.currentBoard?.cards.first?.header == "Unsaved title")
            #expect(store.currentBoard?.cards.first?.references == "Updated citation")
            #expect(store.currentBoard?.cards.first?.content.first?.text == "Imported body")
        }
    }
    @Test func structuralUndoFinishesBoardReferencesBeforeUndoingEarlierActions() async throws {
        try await fixture { store, reference, _ in
            store.setBoardReferences(reference.boardID, text: "Board citation")
            store.undo()
            #expect(store.currentBoard?.references.isEmpty == true)
            #expect(store.currentBoard?.cards.count == 1)
            store.redo()
            #expect(store.currentBoard?.references == "Board citation")
        }
    }
    @Test func pausedFrameSliderIsOneUndoGesture() async throws {
        try await fixture { store, _, _ in
            let id = try #require(store.createFrame())
            let original = try #require(store.currentFrame).appearance.width
            store.undoManager.removeAllActions()
            store.setFrameEditingGesture(true)
            store.updateFrame(id, coalescing: true) { $0.appearance.width = 3 }
            try await Task.sleep(for: .milliseconds(520))
            #expect(!store.undoManager.canUndo)
            store.updateFrame(id, coalescing: true) { $0.appearance.width = 5 }
            store.setFrameEditingGesture(false)
            store.undoManager.undo()
            #expect(store.currentBoard?.frames.first?.appearance.width == original)
            #expect(!store.undoManager.canUndo)
        }
    }
    @Test func renamedBoardDraftCommitsOnQuitAndCancelKeepsOriginalName() async throws {
        try await fixture { store, reference, directory in
            let original = try #require(store.currentBoard?.name)
            store.stageBoardRename(reference.boardID, name: "Cancelled name")
            store.cancelPendingBoardRename(); store.commitPendingBoardRename()
            #expect(store.currentBoard?.name == original)
            store.stageBoardRename(reference.boardID, name: "Committed at quit")
            store.prepareForTermination(); await store.flush()
            let saved = try await WorkspaceRepository(directoryURL: directory).load()
            #expect(saved?.boards.first?.name == "Committed at quit")
        }
    }
    private func session(_ store: AppStore, _ reference: NoteID, _ card: ClueCard) -> CardDraftSession {
        CardDraftSession.reusable(card: card, namespace: store.noteNamespace(for: reference), reportError: { _ in }, location: reference,
            editorSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3, geometryEdits: $4) }, save: { _ in })
    }
    private func fixture(_ work: (AppStore, NoteID, URL) async throws -> Void) async throws {
        _ = NSApplication.shared
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        let store = AppStore(directoryURL: directory)
        await store.load()
        let id = try #require(store.createCard(header: "A note", isNote: true))
        let reference = NoteID(boardID: try #require(store.currentBoard?.id), cardID: id)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await work(store, reference, directory); await store.flush()
    }
}
