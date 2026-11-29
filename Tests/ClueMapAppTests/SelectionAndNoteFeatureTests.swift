import AppKit
import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor
struct SelectionAndNoteFeatureTests {
    @Test func batchMovementIsOneUndoAndKeepsUnrelatedCheckpointedContent() async throws {
        let a = ClueCard(header: "A", position: MapPoint(x: 10, y: 20), isNote: true)
        let b = ClueCard(header: "B", position: MapPoint(x: 110, y: 220), isNote: true)
        let other = ClueCard(header: "Other note", isNote: true)
        let frame = ClueFrame(position: MapPoint(x: -40, y: -30))
        try await fixture(cards: [a, b, other], frames: [frame]) { context in
            let store = context.store
            let manager = store.undoManager
            manager.removeAllActions()
            store.selectElements([a.id, b.id, frame.id])
            store.moveElements([a.id: MapPoint(x: 20, y: 40), b.id: MapPoint(x: 120, y: 240), frame.id: MapPoint(x: -30, y: -10)], final: false)
            store.moveElements([a.id: MapPoint(x: 60, y: 80), b.id: MapPoint(x: 160, y: 280), frame.id: MapPoint(x: 10, y: 30)], final: false)
            #expect(!manager.canUndo)
            let destinationA = MapPoint(x: 70, y: 90)
            let destinationB = MapPoint(x: 170, y: 290)
            let destinationFrame = MapPoint(x: 20, y: 40)
            store.moveElements([a.id: destinationA, b.id: destinationB, frame.id: destinationFrame], final: true)
            var otherDraft = other
            otherDraft.header = "Keep this unrelated edit"
            store.saveNote(NoteID(boardID: context.board.id, cardID: other.id), draft: otherDraft, final: false)
            manager.undo()
            #expect(card(store, a.id)?.position == a.position && card(store, b.id)?.position == b.position)
            #expect(store.currentBoard?.frames.first?.position == frame.position)
            #expect(card(store, other.id)?.header == otherDraft.header)
            #expect(!manager.canUndo && manager.canRedo)
            manager.redo()
            #expect(card(store, a.id)?.position == destinationA && card(store, b.id)?.position == destinationB)
            #expect(store.currentBoard?.frames.first?.position == destinationFrame)
            #expect(card(store, a.id)?.header == a.header && card(store, other.id)?.header == otherDraft.header)
        }
    }

    @Test func groupingExpandsSingleSelectionAndUngroupingIsReversible() async throws {
        let a = ClueCard(header: "A")
        let b = ClueCard(header: "B")
        let frame = ClueFrame()
        try await fixture(cards: [a, b], frames: [frame]) { context in
            let store = context.store
            store.selectElements([a.id, frame.id])
            store.groupSelection()
            let group = try #require(store.currentBoard?.groups.first)
            #expect(Set(group.memberIDs) == [a.id, frame.id])
            store.selectCard(a.id)
            #expect(store.selectedElementIDs == [a.id, frame.id])
            store.selectFrame(frame.id)
            #expect(store.selectedElementIDs == [a.id, frame.id])
            store.ungroupSelection()
            #expect(store.currentBoard?.groups.isEmpty == true)
            store.selectCard(a.id)
            #expect(store.selectedElementIDs == [a.id])
            store.undoManager.undo()
            #expect(store.currentBoard?.groups == [group])
            store.undoManager.redo()
            #expect(store.currentBoard?.groups.isEmpty == true)
            #expect(store.currentBoard?.cards.count == 2 && store.currentBoard?.frames.count == 1)
        }
    }

    @Test func deletingMixedGroupRemovesIncidentEdgesAndUndoRestoresMembership() async throws {
        let a = ClueCard(header: "Grouped card")
        let b = ClueCard(header: "Outside card")
        let frame = ClueFrame(fillColor: .accent)
        let ab = Connection(a: a.id, b: b.id)
        let af = Connection(a: a.id, b: frame.id)
        let group = ClueGroup(memberIDs: [frame.id, a.id])
        try await fixture(cards: [a, b], frames: [frame], connections: [ab, af], groups: [group]) { context in
            let store = context.store
            store.selectCard(a.id)
            store.undoManager.removeAllActions()
            store.deleteSelection()
            #expect(store.currentBoard?.cards == [b])
            #expect(store.currentBoard?.frames.isEmpty == true && store.currentBoard?.groups.isEmpty == true)
            #expect(store.currentBoard?.connections.isEmpty == true)
            #expect(store.currentBoard?.orderedElementIDs == [b.id])
            store.undoManager.undo()
            #expect(store.currentBoard?.cards == [a, b] && store.currentBoard?.frames == [frame])
            #expect(store.currentBoard?.groups == [group] && store.currentBoard?.connections == [ab, af])
            await store.flush()
            let saved = try await WorkspaceRepository(directoryURL: context.directory).load()
            #expect(saved?.boards.first?.groups == [group])
            #expect(saved?.boards.first?.orderedElementIDs == context.board.orderedElementIDs)
        }
    }

    @Test func layerCommandsKeepSelectionOrderAndSelectionDoesNotPromoteElements() async throws {
        let a = ClueCard(header: "A")
        let b = ClueCard(header: "B")
        let c = ClueCard(header: "C")
        let frame = ClueFrame()
        try await fixture(cards: [a, b, c], frames: [frame], layerOrder: [frame.id, a.id, b.id, c.id]) { context in
            let store = context.store
            store.selectCard(b.id)
            #expect(store.currentBoard?.orderedElementIDs == context.board.orderedElementIDs)
            store.selectElements([a.id, c.id])
            store.changeLayer(.bringToFront)
            #expect(store.currentBoard?.orderedElementIDs == [frame.id, b.id, a.id, c.id])
            store.changeLayer(.sendToBack)
            #expect(store.currentBoard?.orderedElementIDs == [a.id, c.id, frame.id, b.id])
            store.changeLayer(.bringForward)
            #expect(store.currentBoard?.orderedElementIDs == [frame.id, a.id, c.id, b.id])
            store.changeLayer(.sendBackward)
            #expect(store.currentBoard?.orderedElementIDs == [a.id, c.id, frame.id, b.id])
            store.undoManager.undo()
            #expect(store.currentBoard?.orderedElementIDs == [frame.id, a.id, c.id, b.id])
            store.undoManager.redo()
            #expect(store.currentBoard?.orderedElementIDs == [a.id, c.id, frame.id, b.id])
        }
    }

    @Test func ghostCreationUsesNaturalSectionsAndOpensAnUnmarkedChildEditorWithEdge() async throws {
        let parent = ClueCard(header: "Parent", content: [ContentBlock(kind: .text, text: "Keep parent text")],
            details: [ContentBlock(kind: .text, text: "Keep parent details")], width: 160, height: 60, references: "Parent source", isNote: true)
        try await fixture(cards: [parent]) { context in
            let store = context.store
            store.undoManager.removeAllActions()
            let position = MapPoint(x: 500, y: -40)
            store.createLinkedCard(from: parent.id, at: position, size: CGSize(width: 420, height: 250))
            let child = try #require(store.currentBoard?.cards.first { $0.id != parent.id })
            let edge = try #require(store.currentBoard?.connections.first)
            #expect(card(store, parent.id) == parent)
            #expect(child.header.isEmpty && child.content.count == 1 && child.content.first?.kind == .text && child.content.first?.text.isEmpty == true)
            #expect(child.details.count == 1 && child.details.first?.kind == .text && child.details.first?.text.isEmpty == true && child.references.isEmpty)
            #expect(child.width == ClueCard.defaultWidth && child.height == nil && child.position == position)
            #expect(!child.isNote && child.automaticallySizesWidth)
            #expect(store.editor?.id == child.id && store.editor?.headerPlaceholder == parent.header)
            #expect(edge.a == parent.id && edge.b == child.id && edge.type == .free)
            #expect(NotesProjection.entries(workspace: store.workspace).map(\.reference.cardID) == [parent.id])
            store.undoManager.undo()
            #expect(store.currentBoard?.cards == [parent] && store.currentBoard?.connections.isEmpty == true)
            #expect(store.editor == nil)
            #expect(!store.undoManager.canUndo)
            store.undoManager.redo()
            #expect(card(store, child.id) == child && store.currentBoard?.connections == [edge])
        }
    }

    @Test func cardsRequireExplicitNoteFlagAndNewNoteIsOptedIn() async throws {
        let ordinary = ClueCard(header: "Canvas only")
        let note = ClueCard(header: "Listed note", isNote: true)
        try await fixture(cards: [ordinary, note]) { context in
            let store = context.store
            #expect(NotesProjection.entries(workspace: store.workspace).map(\.reference.cardID) == [note.id])
            let newCardID = try #require(store.createCard(header: "Another card"))
            #expect(card(store, newCardID)?.isNote == false)
            store.setMode(.notes)
            let newNote = try #require(store.createNote())
            #expect(card(store, newNote.cardID)?.isNote == true)
            #expect(store.selectedNote == newNote)
            #expect(Set(NotesProjection.entries(workspace: store.workspace).map(\.reference.cardID)) == [note.id, newNote.cardID])
        }
    }

    @Test func noteCheckboxCancelAndSavedUndoKeepCardIdentityAndContents() async throws {
        let original = ClueCard(header: "Canvas only", content: [ContentBlock(kind: .markdown, text: "# Source")])
        try await fixture(cards: [original]) { context in
            let store = context.store
            let reference = NoteID(boardID: context.board.id, cardID: original.id)
            let cancelled = session(store, reference: reference, card: original)
            cancelled.draft.isNote = true
            cancelled.cancel(); cancelled.requestSave()
            #expect(card(store, original.id) == original)
            #expect(NotesProjection.entries(workspace: store.workspace).isEmpty)
            store.undoManager.removeAllActions()
            let saved = session(store, reference: reference, card: original)
            defer { saved.cancel() }
            saved.draft.isNote = true
            saved.requestSave()
            #expect(card(store, original.id)?.isNote == true)
            #expect(card(store, original.id)?.content == original.content)
            store.undoManager.undo()
            #expect(card(store, original.id) == original)
            #expect(NotesProjection.entries(workspace: store.workspace).isEmpty)
            store.undoManager.redo()
            #expect(NotesProjection.entries(workspace: store.workspace).map(\.reference.cardID) == [original.id])
        }
    }

    @Test func unmarkingNoteKeepsItsClosingImportAndDoesNotStealNextNoteSelection() async throws {
        let block = ContentBlock(kind: .text, text: "Original material")
        let a = ClueCard(header: "A", content: [block], isNote: true)
        let b = ClueCard(header: "B", isNote: true)
        try await fixture(cards: [a, b]) { context in
            let store = context.store
            let reference = NoteID(boardID: context.board.id, cardID: a.id)
            store.setMode(.notes); store.selectNote(reference)
            let draft = session(store, reference: reference, card: a)
            defer { draft.cancel() }
            #expect(draft.beginImport())
            draft.draft.isNote = false
            draft.draft.header = "Unmarked while importing"
            draft.checkpoint()
            #expect(card(store, a.id)?.isNote == false && draft.importsInFlight == 1)
            #expect(store.selectedNote?.cardID == b.id)
            draft.requestSave()
            let imported = ContentBlock(kind: .markdown, text: "## Imported source")
            draft.completeImport([imported], isDetails: false, anchor: .after(block.id, in: a.content))
            #expect(card(store, a.id)?.header == "Unmarked while importing")
            #expect(card(store, a.id)?.content == [block, imported] && card(store, a.id)?.isNote == false)
            #expect(store.selectedNote?.cardID == b.id)
            #expect(NotesProjection.entries(workspace: store.workspace).map(\.reference.cardID) == [b.id])
        }
    }

    @Test func manualWidthOptOutAtSameWidthIsSavedAndUndoRestoresAutomaticSizing() async throws {
        let original = ClueCard(header: "Automatic", content: [ContentBlock(kind: .text, text: String(repeating: "Reading text. ", count: 40))])
        try await fixture(cards: [original]) { context in
            let store = context.store
            let reference = NoteID(boardID: context.board.id, cardID: original.id)
            store.undoManager.removeAllActions()
            let draft = session(store, reference: reference, card: original)
            defer { draft.cancel() }
            #expect(draft.updateGeometry(.width, value: original.width))
            #expect(!draft.draft.automaticallySizesWidth && draft.geometryEdits == [.width])
            draft.requestSave()
            #expect(card(store, original.id)?.width == original.width && card(store, original.id)?.automaticallySizesWidth == false)
            store.undoManager.undo()
            #expect(card(store, original.id) == original && !store.undoManager.canUndo)
            store.undoManager.redo()
            #expect(card(store, original.id)?.automaticallySizesWidth == false)
        }
    }

    @Test func movingGroupedNotePrunesSourceGroupAndUndoRestoresGroupAndLayerPosition() async throws {
        let a = ClueCard(header: "Moving note", isNote: true)
        let b = ClueCard(header: "Remaining note", isNote: true)
        let frame = ClueFrame()
        let group = ClueGroup(memberIDs: [frame.id, a.id, b.id])
        let edge = Connection(a: a.id, b: frame.id)
        try await fixture(cards: [a, b], frames: [frame], connections: [edge], groups: [group], layerOrder: [frame.id, a.id, b.id]) { context in
            let store = context.store
            store.createBoard(name: "Destination")
            let destinationID = try #require(store.currentBoard?.id)
            let otherID = try #require(store.createCard(header: "Existing destination card"))
            store.selectBoard(context.board.id)
            store.undoManager.removeAllActions()
            let source = NoteID(boardID: context.board.id, cardID: a.id)
            let moved = try #require(store.moveNote(source, to: destinationID))
            let remaining = try #require(board(store, context.board.id)?.groups.first)
            #expect(remaining.id == group.id && Set(remaining.memberIDs) == [frame.id, b.id])
            #expect(board(store, context.board.id)?.orderedElementIDs == [frame.id, b.id])
            #expect(board(store, context.board.id)?.connections.isEmpty == true)
            #expect(board(store, destinationID)?.groups.isEmpty == true && card(store, moved.cardID, in: destinationID) == a)
            store.undo()
            #expect(board(store, context.board.id)?.groups == [group])
            #expect(board(store, context.board.id)?.orderedElementIDs == [frame.id, a.id, b.id])
            #expect(board(store, context.board.id)?.connections == [edge])
            #expect(board(store, destinationID)?.orderedElementIDs == [otherID])
            store.redo()
            #expect(board(store, context.board.id)?.groups.first?.memberIDs.contains(a.id) == false)
            #expect(board(store, destinationID)?.orderedElementIDs == [otherID, a.id])
            await store.flush()
            let reopened = try await WorkspaceRepository(directoryURL: context.directory).load()
            #expect(reopened?.boards.first(where: { $0.id == context.board.id })?.orderedElementIDs == [frame.id, b.id])
        }
    }

    @Test func editTriggerDefaultsToSingleClickAndPersistsInIsolatedPreferences() async throws {
        try await fixture { context in
            #expect(context.store.cardEditTrigger == .singleClick)
            context.store.cardEditTrigger = .doubleClick
            let reopened = AppStore(directoryURL: context.directory, preferences: context.preferences)
            #expect(reopened.cardEditTrigger == .doubleClick)
            reopened.cardEditTrigger = .rightClick
            let next = AppStore(directoryURL: context.directory, preferences: context.preferences)
            #expect(next.cardEditTrigger == .rightClick)
        }
    }

    private struct Fixture {
        let store: AppStore
        let board: ClueBoard
        let directory: URL
        let preferences: UserDefaults
    }

    private func fixture(cards: [ClueCard] = [], frames: [ClueFrame] = [], connections: [Connection] = [],
                         groups: [ClueGroup] = [], layerOrder: [UUID] = [],
                         work: @MainActor (Fixture) async throws -> Void) async throws {
        _ = NSApplication.shared
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        let preferenceDomain = "ClueMap.SelectionTests." + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: preferenceDomain))
        preferences.removePersistentDomain(forName: preferenceDomain)
        let board = ClueBoard(name: "Selection test board", cards: cards, connections: connections, frames: frames, groups: groups, layerOrder: layerOrder)
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(WorkspaceDocument(selectedBoardID: board.id, boards: [board]))
        let store = AppStore(directoryURL: directory, preferences: preferences)
        await store.load()
        defer {
            preferences.removePersistentDomain(forName: preferenceDomain)
            try? FileManager.default.removeItem(at: directory)
        }
        let context = Fixture(store: store, board: board, directory: directory, preferences: preferences)
        do { try await work(context); await store.flush() }
        catch { await store.flush(); throw error }
    }

    private func card(_ store: AppStore, _ id: UUID, in boardID: UUID? = nil) -> ClueCard? {
        store.workspace.boards.first { $0.id == (boardID ?? store.currentBoard?.id) }?.cards.first { $0.id == id }
    }
    private func board(_ store: AppStore, _ id: UUID) -> ClueBoard? { store.workspace.boards.first { $0.id == id } }
    private func session(_ store: AppStore, reference: NoteID, card: ClueCard) -> CardDraftSession {
        CardDraftSession.reusable(card: card, namespace: store.noteNamespace(for: reference), reportError: { _ in }, location: reference,
            editorSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3, geometryEdits: $4) }, save: { _ in })
    }
}
