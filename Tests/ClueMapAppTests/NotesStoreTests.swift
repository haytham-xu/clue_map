import AppKit
import ClueMapCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ClueMap

@Suite(.serialized) @MainActor
struct NotesStoreTests {
    @Test func peerModesPersistWithoutChangingBoardsAndExplicitShowChoosesOwner() async throws {
        try await withFixture { store, fixture, directory in
            let boards = store.workspace.boards
            store.selectConnection(try #require(fixture.a.connections.first?.id))
            store.setMode(.notes)
            #expect(store.mode == .notes && !store.isConnectionInspectorVisible)
            #expect(store.workspace.boards == boards)
            store.showAllNotes()
            store.selectNote(fixture.bRef)
            store.setMode(.whiteboard)
            #expect(store.currentBoard?.id == fixture.a.id)
            #expect(store.canvasFocusNote == nil)
            #expect(store.workspace.boards == boards)
            store.showNoteInWhiteboard(fixture.bRef)
            #expect(store.currentBoard?.id == fixture.b.id)
            #expect(store.selectedCardID == fixture.bRef.cardID && store.canvasFocusNote == fixture.bRef)
            #expect(store.workspace.boards == boards)
            store.setMode(.notes)
            #expect(store.canvasFocusNote == nil)
            await store.flush()
            let reopened = AppStore(directoryURL: directory)
            await reopened.load()
            #expect(reopened.mode == .notes && reopened.currentBoard?.id == fixture.b.id)
            #expect(reopened.workspace.boards == boards)
            await reopened.flush()
        }
    }

    @Test func autosaveOnlyUpdatesContentAndCommitsOneUndoAtFinish() async throws {
        try await withFixture { store, fixture, _ in
            store.setMode(.notes)
            let original = try #require(store.selectedNoteCard)
            store.undoManager.removeAllActions()
            var draft = original
            draft.header = "First checkpoint"
            draft.position = MapPoint(x: -90_000, y: 80_000)
            draft.width = 900
            draft.height = 400
            draft.isDetailsExpanded = false
            store.saveNote(fixture.aRef, draft: draft, final: false)
            draft.header = "Last checkpoint"
            draft.content = [ContentBlock(kind: .text, text: "A complete note")]
            store.saveNote(fixture.aRef, draft: draft, final: false)
            let edited = try #require(store.selectedNoteCard)
            #expect(edited.header == "Last checkpoint" && edited.content == draft.content)
            #expect(edited.position == original.position && edited.width == original.width && edited.height == original.height)
            #expect(edited.isDetailsExpanded == original.isDetailsExpanded)
            #expect(!store.undoManager.canUndo)
            store.finishNoteEditing(fixture.aRef)
            #expect(store.undoManager.canUndo)
            store.undo()
            #expect(store.selectedNoteCard == original && !store.undoManager.canUndo)
            store.redo()
            #expect(store.selectedNoteCard == edited)
        }
    }

    @Test func allNotesResolvesDuplicateCardIDsAndScopedPanelSaveKeepsOtherEditor() async throws {
        try await withFixture { store, fixture, _ in
            #expect(fixture.aRef.cardID == fixture.bRef.cardID)
            store.setMode(.notes)
            store.showAllNotes()
            store.selectNote(fixture.bRef)
            var editedB = try #require(store.selectedNoteCard)
            editedB.header = "Changed only B"
            store.saveNote(fixture.bRef, draft: editedB, final: true)
            #expect(card(store, fixture.aRef)?.header == fixture.a.cards.first?.header)
            #expect(card(store, fixture.bRef)?.header == "Changed only B")
            store.showNoteInWhiteboard(fixture.bRef)
            store.editCard(fixture.bRef.cardID)
            #expect(store.editor?.reference == fixture.bRef)
            var delayedA = try #require(card(store, fixture.aRef))
            delayedA.header = "Late scoped A"
            store.saveCard(delayedA, in: fixture.a.id)
            #expect(card(store, fixture.aRef)?.header == "Late scoped A")
            #expect(card(store, fixture.bRef)?.header == "Changed only B")
            #expect(store.editor?.reference == fixture.bRef)
            store.resizeCard(fixture.bRef.cardID, width: 510, height: 250, final: true)
            #expect(card(store, fixture.bRef)?.width == 510)
            #expect(card(store, fixture.aRef)?.width == fixture.a.cards.first?.width)
            store.editor = nil
        }
    }

    @Test func allNotesDeleteAndUndoUseDeletedOwnerAfterSelectionMoves() async throws {
        try await withFixture { store, fixture, _ in
            store.setMode(.notes)
            store.showAllNotes()
            store.selectNote(fixture.bRef)
            store.undoManager.removeAllActions()
            store.deleteSelection()
            #expect(card(store, fixture.bRef) == nil)
            #expect(card(store, fixture.aRef) == fixture.a.cards.first)
            store.selectNote(fixture.aRef)
            store.undo()
            #expect(card(store, fixture.bRef) == fixture.b.cards.first)
            #expect(store.workspace.boards.first(where: { $0.id == fixture.a.id }) == fixture.a)
            store.redo()
            #expect(card(store, fixture.bRef) == nil)
            #expect(card(store, fixture.aRef) == fixture.a.cards.first)
        }
    }

    @Test func deletingPendingDraftCancelsItsLateImportWithoutCreatingAnotherCard() async throws {
        try await withFixture { store, fixture, _ in
            store.setMode(.notes)
            store.showAllNotes()
            store.selectNote(fixture.bRef)
            let original = try #require(store.selectedNoteCard)
            let session = draftSession(store, fixture.bRef, original)
            defer { session.cancel() }
            #expect(session.beginImport())
            session.draft.header = "Last edit before deletion"
            session.checkpoint()
            store.deleteNote(fixture.bRef)
            session.requestSave()
            session.completeImport([ContentBlock(kind: .text, text: "Late content")], isDetails: false,
                                   anchor: .start(in: original.content))
            #expect(card(store, fixture.bRef) == nil)
            #expect(store.workspace.boards.first(where: { $0.id == fixture.b.id })?.cards.isEmpty == true)
            #expect(card(store, fixture.aRef) == fixture.a.cards.first)
            store.undo()
            #expect(card(store, fixture.bRef)?.header == "Last edit before deletion")
            #expect(card(store, fixture.bRef)?.content.contains(where: { $0.text == "Late content" }) == false)
        }
    }

    @Test func lateImportSavesOriginalOwnerAndDoesNotEmitAnUndoReloadForAnotherNote() async throws {
        try await withFixture { store, fixture, _ in
            store.setMode(.notes)
            let originalA = try #require(store.selectedNoteCard)
            let session = draftSession(store, fixture.aRef, originalA)
            defer { session.cancel() }
            #expect(session.beginImport())
            session.draft.header = "Saved A before import"
            session.checkpoint()
            session.requestSave()
            store.showAllNotes()
            store.selectNote(fixture.bRef)
            var editedB = try #require(store.selectedNoteCard)
            editedB.header = "Keep the new B text"
            store.saveNote(fixture.bRef, draft: editedB, final: true)
            let revisionBeforeImport = store.undoRevision
            session.completeImport([ContentBlock(kind: .text, text: "Imported to A")], isDetails: false,
                                   anchor: .after(originalA.content[0].id, in: originalA.content))
            #expect(card(store, fixture.aRef)?.header == "Saved A before import")
            #expect(card(store, fixture.aRef)?.content.last?.text == "Imported to A")
            #expect(card(store, fixture.bRef)?.header == "Keep the new B text")
            #expect(store.selectedNote == fixture.bRef && store.undoRevision == revisionBeforeImport)
            store.undo()
            #expect(card(store, fixture.aRef)?.content.contains(where: { $0.text == "Imported to A" }) == false)
            #expect(card(store, fixture.bRef)?.header == "Keep the new B text")
            store.redo()
            #expect(card(store, fixture.aRef)?.content.last?.text == "Imported to A")
            #expect(card(store, fixture.bRef)?.header == "Keep the new B text")
        }
    }

    @Test func navigationCheckpointsCurrentDraftBeforeChangingMode() async throws {
        try await withFixture { store, fixture, _ in
            store.setMode(.notes)
            let current = try #require(store.selectedNoteCard)
            let session = draftSession(store, fixture.aRef, current)
            defer { session.cancel() }
            session.draft.header = "The latest visible draft"
            store.setMode(.whiteboard)
            #expect(card(store, fixture.aRef)?.header == "The latest visible draft")
            #expect(store.currentBoard?.viewport == fixture.a.viewport)
            session.cancel()
        }
    }

    @Test func finalNoteSaveIsAllowedWhileClosingAndNewActionsAreRejected() async throws {
        try await withFixture { store, fixture, directory in
            store.setMode(.notes)
            var draft = try #require(store.selectedNoteCard)
            draft.header = "Saved during quit"
            store.prepareForTermination()
            store.saveNote(fixture.aRef, draft: draft, final: true)
            #expect(store.createNote() == nil)
            store.deleteNote(fixture.aRef)
            #expect(card(store, fixture.aRef)?.header == "Saved during quit")
            await store.flush()
            let reopened = AppStore(directoryURL: directory)
            await reopened.load()
            #expect(reopened.mode == .notes)
            #expect(card(reopened, fixture.aRef)?.header == "Saved during quit")
            await reopened.flush()
        }
    }

    @Test func externalMediaInAllNotesKeepsOriginalOwnerAndDoesNotStealSelection() async throws {
        try await withFixture { store, fixture, _ in
            store.setMode(.notes)
            store.showAllNotes()
            store.selectNote(fixture.bRef)
            store.importImageData(try pngData())
            store.selectNote(fixture.aRef)
            await store.flush()
            let boardB = try #require(store.workspace.boards.first(where: { $0.id == fixture.b.id }))
            #expect(boardB.cards.count == fixture.b.cards.count + 1)
            let media = try #require(boardB.cards.last)
            #expect(media.header.isEmpty && media.content.first?.kind == .image)
            #expect(abs(media.position.x - fixture.b.viewport.origin.x) < 500)
            #expect(abs(media.position.y - fixture.b.viewport.origin.y) < 500)
            #expect(store.selectedNote == fixture.aRef)
            #expect(store.workspace.boards.first(where: { $0.id == fixture.a.id }) == fixture.a)
        }
    }

    @Test func deletedTargetedImportNeverTurnsIntoAStandaloneReplacement() async throws {
        try await withFixture { store, fixture, _ in
            store.setMode(.notes)
            store.showAllNotes()
            store.selectNote(fixture.bRef)
            store.importImageData(try pngData(), into: fixture.bRef.cardID)
            store.deleteNote(fixture.bRef)
            await store.flush()
            #expect(store.workspace.boards.first(where: { $0.id == fixture.b.id })?.cards.isEmpty == true)
            #expect(store.workspace.boards.first(where: { $0.id == fixture.a.id }) == fixture.a)
        }
    }

    @Test func rapidStructuralUndoRedoSynchronizesTheActiveOwnedDraft() async throws {
        try await withFixture { store, fixture, _ in
            store.setMode(.notes)
            let current = try #require(store.selectedNoteCard)
            let session = draftSession(store, fixture.aRef, current)
            defer { session.cancel() }
            session.draft.header = "Changed once"
            session.checkpoint()
            store.finishNoteEditing(fixture.aRef)
            #expect(session.beginImport())
            store.undo()
            #expect(session.draft.header == current.header && session.importsInFlight == 1)
            store.redo()
            #expect(session.draft.header == "Changed once" && session.importsInFlight == 1)
            #expect(card(store, fixture.aRef)?.header == "Changed once")
            session.cancel()
            session.completeImport([], isDetails: false, anchor: .start(in: current.content))
        }
    }

    @Test func undoSynchronizesAClosingDraftBeforeItsLateImportFinalSave() async throws {
        try await withFixture { store, fixture, _ in
            store.setMode(.notes)
            let current = try #require(store.selectedNoteCard)
            let session = draftSession(store, fixture.aRef, current)
            defer { session.cancel() }
            session.draft.header = "Changed before close"
            session.checkpoint()
            store.finishNoteEditing(fixture.aRef)
            #expect(session.beginImport())
            session.requestSave()
            store.undo()
            #expect(session.draft.header == current.header && session.importsInFlight == 1)
            session.completeImport([ContentBlock(kind: .text, text: "Wanted late material")], isDetails: false,
                                   anchor: .after(current.content[0].id, in: current.content))
            #expect(card(store, fixture.aRef)?.header == current.header)
            #expect(card(store, fixture.aRef)?.content.last?.text == "Wanted late material")
        }
    }

    private struct Fixture {
        let a: ClueBoard
        let b: ClueBoard
        var aRef: NoteID { NoteID(boardID: a.id, cardID: a.cards[0].id) }
        var bRef: NoteID { NoteID(boardID: b.id, cardID: b.cards[0].id) }
    }

    private func card(_ store: AppStore, _ reference: NoteID) -> ClueCard? {
        store.workspace.boards.first(where: { $0.id == reference.boardID })?.cards.first(where: { $0.id == reference.cardID })
    }

    private func draftSession(_ store: AppStore, _ reference: NoteID, _ card: ClueCard) -> CardDraftSession {
        CardDraftSession.reusable(card: card, namespace: store.noteNamespace(for: reference), reportError: { _ in },
            checkpoint: { store.saveNote(reference, draft: $0, final: false) },
            save: { store.saveNote(reference, draft: $0, final: true) })
    }

    private func withFixture(_ operation: (AppStore, Fixture, URL) async throws -> Void) async throws {
        _ = NSApplication.shared
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapNotesStoreTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sharedID = UUID()
        let aCard = ClueCard(id: sharedID, header: "Shared A", content: [ContentBlock(kind: .text, text: "Keep A text")],
            details: [ContentBlock(kind: .text, text: "A supporting note")], position: MapPoint(x: -700, y: 180),
            isDetailsExpanded: true, width: 420, height: 210, isNote: true)
        let mate = ClueCard(header: "A linked clue", position: MapPoint(x: 200, y: 180))
        let a = ClueBoard(name: "Project A", cards: [aCard, mate],
            connections: [Connection(a: aCard.id, b: mate.id, aPort: .right, bPort: .left)],
            viewport: CanvasViewport(origin: MapPoint(x: -300, y: 200), magnification: 0.85))
        let bCard = ClueCard(id: sharedID, header: "Shared B", content: [ContentBlock(kind: .text, text: "Keep B text")],
            details: [ContentBlock(kind: .text, text: "B supporting note")], position: MapPoint(x: 3_100, y: -2_000),
            width: 360, height: 180, isNote: true)
        let b = ClueBoard(name: "Project B", cards: [bCard],
            viewport: CanvasViewport(origin: MapPoint(x: 3_400, y: -1_900), magnification: 1.3))
        let fixture = Fixture(a: a, b: b)
        let document = WorkspaceDocument(selectedBoardID: a.id, boards: [a, b])
        try JSONEncoder().encode(document).write(to: directory.appendingPathComponent(WorkspaceRepository.documentFileName))
        let store = AppStore(directoryURL: directory)
        await store.load()
        #expect(store.isReady)
        do { try await operation(store, fixture, directory); await store.flush() }
        catch { await store.flush(); throw error }
    }

    private func pngData() throws -> Data {
        let context = try #require(CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.35, green: 0.6, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let image = try #require(context.makeImage())
        let output = try #require(CFDataCreateMutable(nil, 0))
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
