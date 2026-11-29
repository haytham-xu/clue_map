import AppKit
import ClueMapCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ClueMap

@Suite(.serialized) @MainActor
struct FolderTransferTests {
    @Test func movePreservesCardGeometryAndUndoRestoresExactIncidentConnections() async throws {
        try await withFixture { store, fixture, _ in
            let original = fixture.a.cards[0]
            let destination = try #require(store.moveNote(fixture.reference, to: fixture.b.id))
            #expect(destination.boardID == fixture.b.id && destination.cardID == original.id)
            #expect(card(store, destination) == original)
            #expect(card(store, fixture.reference, resolving: false) == nil)
            #expect(board(store, fixture.a.id)?.connections == [fixture.a.connections.last!])
            #expect(store.currentBoard?.id == fixture.b.id && store.selectedNote == destination)
            store.undo()
            #expect(card(store, fixture.reference, resolving: false) == original)
            #expect(board(store, fixture.a.id)?.connections == fixture.a.connections)
            #expect(board(store, fixture.b.id) == fixture.b)
            #expect(store.undoManager.canRedo)
            store.redo()
            #expect(card(store, destination) == original)
            #expect(card(store, fixture.reference, resolving: false) == nil)
            #expect(board(store, fixture.a.id)?.connections == [fixture.a.connections.last!])
        }
    }

    @Test func deltaUndoRedoPreservesUnrelatedEditsInBothFolders() async throws {
        try await withFixture { store, fixture, _ in
            let moved = try #require(store.moveNote(fixture.reference, to: fixture.b.id))
            let moveManager = store.undoManager
            let otherA = NoteID(boardID: fixture.a.id, cardID: fixture.a.cards[1].id)
            let otherB = NoteID(boardID: fixture.b.id, cardID: fixture.b.cards[0].id)
            var draftA = try #require(card(store, otherA))
            var draftB = try #require(card(store, otherB))
            draftA.header = "Keep A's unrelated text"
            draftB.header = "Keep B's unrelated text"
            store.saveNote(otherA, draft: draftA, final: false)
            store.saveNote(otherB, draft: draftB, final: false)
            moveManager.undo()
            #expect(card(store, otherA)?.header == draftA.header)
            #expect(card(store, otherB)?.header == draftB.header)
            #expect(card(store, fixture.reference, resolving: false) != nil)
            moveManager.redo()
            #expect(card(store, otherA)?.header == draftA.header)
            #expect(card(store, otherB)?.header == draftB.header)
            #expect(card(store, moved) == fixture.a.cards[0])
        }
    }

    @Test func successiveMovesUndoAndRedoAcrossFollowedFolders() async throws {
        try await withFixture { store, fixture, _ in
            let movedB = try #require(store.moveNote(fixture.reference, to: fixture.b.id))
            let movedC = try #require(store.moveNote(movedB, to: fixture.c.id))
            #expect(store.resolveNoteReference(fixture.reference) == movedC)
            store.undo()
            #expect(store.resolveNoteReference(fixture.reference) == movedB)
            store.undo()
            #expect(store.resolveNoteReference(movedC) == fixture.reference)
            #expect(card(store, fixture.reference, resolving: false) != nil)
            store.redo()
            #expect(card(store, movedB, resolving: false) != nil)
            store.redo()
            #expect(card(store, movedC, resolving: false) != nil)
        }
    }

    @Test func panelFolderSelectionIsStagedAndCancelDiscardsIt() async throws {
        try await withFixture(mode: .whiteboard) { store, fixture, _ in
            let session = makeSession(store, fixture.reference, fixture.a.cards[0])
            defer { session.cancel() }
            session.destinationBoardID = fixture.b.id
            session.draft.header = "Uncommitted title"
            #expect(card(store, fixture.reference, resolving: false) == fixture.a.cards[0])
            session.cancel()
            session.requestSave()
            #expect(card(store, fixture.reference, resolving: false) == fixture.a.cards[0])
            #expect(board(store, fixture.b.id) == fixture.b)
        }
    }

    @Test func finalPanelSaveMovesAndFocusesTheSameCardOnce() async throws {
        try await withFixture(mode: .whiteboard) { store, fixture, _ in
            store.editCard(fixture.reference.cardID)
            var saves: [Bool] = []
            let session = makeSession(store, fixture.reference, fixture.a.cards[0], flags: { saves.append($0) })
            session.destinationBoardID = fixture.b.id
            session.draft.header = "Saved with folder change"
            session.requestSave()
            session.requestSave()
            let target = NoteID(boardID: fixture.b.id, cardID: fixture.reference.cardID)
            #expect(saves == [true])
            #expect(card(store, target)?.header == "Saved with folder change")
            #expect(card(store, target)?.position == fixture.a.cards[0].position)
            #expect(store.editor == nil && store.canvasFocusNote == target)
            #expect(session.location == target && session.destinationBoardID == fixture.b.id)
        }
    }

    @Test func pendingDraftMovesReusesItsSessionAndFollowsUndoBeforeImportFinishes() async throws {
        try await withFixture { store, fixture, _ in
            let session = makeSession(store, fixture.reference, fixture.a.cards[0])
            defer { session.cancel() }
            #expect(session.beginImport())
            session.draft.header = "Typed before moving"
            session.destinationBoardID = fixture.b.id
            session.checkpoint()
            let target = try #require(session.location)
            let reopened = makeSession(store, target, try #require(card(store, target)))
            #expect(reopened === session && reopened.importsInFlight == 1)
            reopened.requestSave()
            store.undo()
            #expect(session.location == fixture.reference && session.importsInFlight == 1)
            session.completeImport([ContentBlock(kind: .text, text: "Late source material")], isDetails: false,
                                   anchor: .after(fixture.a.cards[0].content[0].id, in: fixture.a.cards[0].content))
            #expect(card(store, fixture.reference, resolving: false)?.header == "Typed before moving")
            #expect(card(store, fixture.reference, resolving: false)?.content.last?.text == "Late source material")
            #expect(card(store, target, resolving: false) == nil)
        }
    }

    @Test func immediateRedoRetargetsThePendingImportBackToDestination() async throws {
        try await withFixture { store, fixture, _ in
            let session = makeSession(store, fixture.reference, fixture.a.cards[0])
            defer { session.cancel() }
            #expect(session.beginImport())
            session.destinationBoardID = fixture.b.id
            session.checkpoint()
            let target = try #require(session.location)
            session.requestSave()
            store.undo()
            store.redo()
            #expect(session.location == target && session.destinationBoardID == fixture.b.id)
            session.completeImport([ContentBlock(kind: .text, text: "Late destination material")], isDetails: false,
                                   anchor: .start(in: fixture.a.cards[0].content))
            #expect(card(store, target, resolving: false)?.content.first?.text == "Late destination material")
            #expect(card(store, fixture.reference, resolving: false) == nil)
        }
    }

    @Test func invalidAndCollidingDestinationsKeepTypedContentInSource() async throws {
        try await withFixture { store, fixture, _ in
            var draft = fixture.a.cards[0]
            draft.header = "Keep this typed title"
            let saved = store.saveEditorDraft(fixture.reference, draft: draft, destinationBoardID: UUID(), final: true)
            #expect(saved == fixture.reference && card(store, fixture.reference)?.header == draft.header)
            #expect(store.errorMessage != nil)
        }
        try await withFixture(collision: true) { store, fixture, _ in
            var draft = fixture.a.cards[0]
            draft.header = "Keep collision edits"
            let collision = try #require(board(store, fixture.b.id)?.cards.last)
            let saved = store.saveEditorDraft(fixture.reference, draft: draft, destinationBoardID: fixture.b.id, final: true)
            #expect(saved == fixture.reference && card(store, fixture.reference)?.header == draft.header)
            #expect(board(store, fixture.b.id)?.cards.last == collision)
            #expect(store.errorMessage != nil)
        }
    }

    @Test func staleShowAndDeleteReferencesResolveAfterCheckpointMoves() async throws {
        try await withFixture { store, fixture, _ in
            store.showAllNotes()
            let session = makeSession(store, fixture.reference, fixture.a.cards[0])
            defer { session.cancel() }
            session.destinationBoardID = fixture.b.id
            store.showNoteInWhiteboard(fixture.reference)
            let target = NoteID(boardID: fixture.b.id, cardID: fixture.reference.cardID)
            #expect(store.mode == .whiteboard && store.currentBoard?.id == fixture.b.id)
            #expect(store.canvasFocusNote == target)
            #expect(store.notesShowsAll)
            store.setMode(.notes)
            store.deleteNote(fixture.reference)
            #expect(card(store, target, resolving: false) == nil)
            #expect(card(store, fixture.reference, resolving: false) == nil)
            #expect(board(store, fixture.b.id)?.cards == fixture.b.cards)
        }
    }

    @Test func targetedExternalImportFollowsMovedOwnerWithoutRecreatingSource() async throws {
        try await withFixture { store, fixture, _ in
            store.importImageData(try pngData(), into: fixture.reference.cardID)
            let target = try #require(store.moveNote(fixture.reference, to: fixture.b.id))
            await store.flush()
            #expect(card(store, fixture.reference, resolving: false) == nil)
            #expect(card(store, target, resolving: false)?.content.contains(where: { $0.kind == .image }) == true)
            #expect(board(store, fixture.a.id)?.cards.count == fixture.a.cards.count - 1)
        }
    }

    @Test func delayedPanelFolderSaveDoesNotStealANewerEditorAndFolderSelection() async throws {
        try await withFixture(mode: .whiteboard) { store, fixture, _ in
            store.editCard(fixture.reference.cardID)
            let session = makeSession(store, fixture.reference, fixture.a.cards[0])
            defer { session.cancel() }
            #expect(session.beginImport())
            session.destinationBoardID = fixture.b.id
            session.requestSave()
            store.selectBoard(fixture.c.id)
            let other = try #require(store.createCard(header: "Keep this newer editor"))
            store.editCard(other)
            session.completeImport([ContentBlock(kind: .text, text: "Late imported material")], isDetails: false,
                                   anchor: .start(in: fixture.a.cards[0].content))
            let target = NoteID(boardID: fixture.b.id, cardID: fixture.reference.cardID)
            #expect(card(store, target, resolving: false)?.content.first?.text == "Late imported material")
            #expect(card(store, fixture.reference, resolving: false) == nil)
            #expect(store.currentBoard?.id == fixture.c.id)
            #expect(store.editor?.reference == NoteID(boardID: fixture.c.id, cardID: other))
            store.editor = nil
        }
    }

    @Test func successfulFolderRetryClearsOnlyFolderErrors() async throws {
        try await withFixture(collision: true) { store, fixture, _ in
            let session = makeSession(store, fixture.reference, fixture.a.cards[0])
            defer { session.cancel() }
            session.destinationBoardID = fixture.b.id
            session.checkpoint()
            #expect(session.error != nil && session.location == fixture.reference)
            session.destinationBoardID = fixture.c.id
            session.checkpoint()
            #expect(session.error == nil && session.location?.boardID == fixture.c.id)
            #expect(session.beginImport())
            session.completeImport([], error: "Fixture import failed", isDetails: false,
                                   anchor: .start(in: fixture.a.cards[0].content))
            session.checkpoint()
            #expect(session.error == "Fixture import failed")
        }
    }

    @Test func immediateNewNoteUsesTheFolderSelectedBeforeItsCheckpoint() async throws {
        for allNotes in [false, true] {
            try await withFixture { store, fixture, _ in
                if allNotes { store.showAllNotes() }
                let session = makeSession(store, fixture.reference, fixture.a.cards[0])
                defer { session.cancel() }
                session.destinationBoardID = fixture.b.id
                let created = try #require(store.createNote())
                #expect(created.boardID == fixture.b.id && store.selectedNote == created)
                #expect(session.location?.boardID == fixture.b.id)
                #expect(store.notesShowsAll == allNotes)
                #expect(card(store, fixture.reference, resolving: false) == nil)
            }
        }
    }

    @Test func immediateTextPasteUsesTheMovedFolderAndKeepsClipboardContents() async throws {
        let clipboard = NSPasteboard.general
        let savedItems = (clipboard.pasteboardItems ?? []).map { original in
            let copy = NSPasteboardItem()
            for type in original.types { if let data = original.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        defer { clipboard.clearContents(); clipboard.writeObjects(savedItems) }
        for allNotes in [false, true] {
            try await withFixture { store, fixture, _ in
                if allNotes { store.showAllNotes() }
                let session = makeSession(store, fixture.reference, fixture.a.cards[0])
                defer { session.cancel() }
                session.destinationBoardID = fixture.b.id
                clipboard.clearContents(); clipboard.setString("Pasted note after choosing its folder", forType: .string)
                store.paste(at: MapPoint())
                #expect(store.selectedNote?.boardID == fixture.b.id)
                #expect(store.selectedNoteCard?.content.first?.text == "Pasted note after choosing its folder")
                #expect(card(store, fixture.reference, resolving: false) == nil)
            }
        }
    }

    @Test func pendingDraftReuseRefreshesGeometryWithoutDroppingEditsOrFolderChoice() async throws {
        try await withFixture { store, fixture, _ in
            let session = makeSession(store, fixture.reference, fixture.a.cards[0])
            defer { session.cancel() }
            #expect(session.beginImport())
            session.draft.header = "Keep unsaved text"
            session.destinationBoardID = fixture.b.id
            session.requestSave()
            store.resizeCard(fixture.reference.cardID, width: 640, height: 410, final: true)
            let resized = try #require(card(store, fixture.reference))
            let reused = makeSession(store, fixture.reference, resized)
            #expect(reused === session && reused.importsInFlight == 1)
            #expect(reused.draft.header == "Keep unsaved text" && reused.destinationBoardID == fixture.b.id)
            #expect(reused.draft.width == resized.width && reused.draft.height == resized.height)
        }
    }

    @Test func aDifferentSameIDCardCannotClaimAnotherCardsLiveAlias() async throws {
        try await withFixture(duplicateInC: true) { store, fixture, _ in
            let first = try #require(store.moveNote(fixture.reference, to: fixture.b.id))
            let second = NoteID(boardID: fixture.c.id, cardID: fixture.reference.cardID)
            #expect(store.moveNote(second, to: fixture.a.id) == nil)
            var edit = fixture.a.cards[0]
            edit.header = "First card edited through its original reference"
            store.saveNote(fixture.reference, draft: edit, final: true)
            #expect(card(store, first)?.header == edit.header)
            #expect(card(store, second)?.header == "Second identity")
            #expect(card(store, fixture.reference, resolving: false) == nil)
        }
    }

    @Test func deletedAliasesCannotBeReusedByDifferentCardsWhileOldImportsCanComplete() async throws {
        for useHistoricSource in [true, false] {
            try await withFixture(duplicateInC: true) { store, fixture, _ in
                store.importImageData(try pngData(), into: fixture.reference.cardID)
                let moved = try #require(store.moveNote(fixture.reference, to: fixture.b.id))
                store.deleteNote(moved)
                let second = NoteID(boardID: fixture.c.id, cardID: fixture.reference.cardID)
                #expect(store.moveNote(second, to: useHistoricSource ? fixture.a.id : fixture.b.id) == nil)
                var stale = fixture.a.cards[0]
                stale.header = "Old deleted card callback"
                store.saveNote(fixture.reference, draft: stale, final: true)
                await store.flush()
                #expect(card(store, second)?.header == "Second identity")
                #expect(card(store, second)?.content.isEmpty == true)
                #expect(card(store, moved, resolving: false) == nil)
            }
        }
    }

    @Test func olderFolderHistoryCannotRemoveOrCopyTransferredCards() async throws {
        try await withFixture(mode: .whiteboard) { store, fixture, _ in
            store.renameBoard(fixture.b.id, name: "Renamed before transfer")
            let moved = try #require(store.moveNote(fixture.reference, to: fixture.b.id))
            store.selectBoard(fixture.b.id)
            store.undo()
            #expect(card(store, moved, resolving: false) != nil)
            store.redo()
            #expect(card(store, moved, resolving: false) != nil)
        }
        try await withFixture(mode: .whiteboard) { store, fixture, _ in
            let moved = try #require(store.moveNote(fixture.reference, to: fixture.b.id))
            let transferHistory = store.undoManager
            var edited = try #require(card(store, moved))
            edited.header = "Edited after transfer"
            store.saveCard(edited, in: fixture.b.id)
            transferHistory.undo()
            store.selectBoard(fixture.b.id)
            store.undo()
            #expect(card(store, moved, resolving: false) == nil)
            #expect(card(store, fixture.reference, resolving: false)?.header == edited.header)
        }
    }

    private struct Fixture {
        let a: ClueBoard
        let b: ClueBoard
        let c: ClueBoard
        var reference: NoteID { NoteID(boardID: a.id, cardID: a.cards[0].id) }
    }

    private func makeSession(_ store: AppStore, _ reference: NoteID, _ card: ClueCard,
                             flags: ((Bool) -> Void)? = nil) -> CardDraftSession {
        CardDraftSession.reusable(card: card, namespace: store.noteNamespace(for: reference), reportError: { _ in },
            location: reference, folderSave: { location, draft, folder, final in
                flags?(final)
                return store.saveEditorDraft(location, draft: draft, destinationBoardID: folder, final: final)
            }, save: { store.saveNote(reference, draft: $0, final: true) })
    }

    private func board(_ store: AppStore, _ id: UUID) -> ClueBoard? { store.workspace.boards.first { $0.id == id } }
    private func card(_ store: AppStore, _ original: NoteID, resolving: Bool = true) -> ClueCard? {
        let reference = resolving ? store.resolveNoteReference(original) : original
        return board(store, reference.boardID)?.cards.first { $0.id == reference.cardID }
    }

    private func withFixture(mode: WorkspaceMode = .notes, collision: Bool = false, duplicateInC: Bool = false,
                             _ operation: (AppStore, Fixture, URL) async throws -> Void) async throws {
        _ = NSApplication.shared
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapFolderTransferTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let moving = ClueCard(header: "Moving note", content: [ContentBlock(kind: .text, text: "Keep the contents")],
            details: [ContentBlock(kind: .text, text: "Keep supporting material")],
            position: MapPoint(x: -400, y: 200), isDetailsExpanded: true, width: 420, height: 220, isNote: true)
        let otherA = ClueCard(header: "A other", position: MapPoint(x: 200, y: 200))
        let otherA2 = ClueCard(header: "A other two", position: MapPoint(x: 200, y: 600))
        let edge = Connection(a: moving.id, b: otherA.id, style: .curve, aPort: .right, bPort: .left,
            appearance: ConnectionAppearance(width: 3, opacity: 0.7, pattern: .longDashed),
            waypoints: [MapPoint(x: 100, y: 350)])
        let unrelated = Connection(a: otherA.id, b: otherA2.id, aPort: .bottom, bPort: .top)
        let a = ClueBoard(name: "Folder A", cards: [moving, otherA, otherA2], connections: [edge, unrelated])
        var bCards = [ClueCard(header: "B other", position: MapPoint(x: 2_000, y: 700))]
        if collision { bCards.append(ClueCard(id: moving.id, header: "Keep collision target")) }
        let b = ClueBoard(name: "Folder B", cards: bCards, viewport: CanvasViewport(origin: MapPoint(x: 2_000, y: 800)))
        let c = ClueBoard(name: "Folder C", cards: duplicateInC ? [ClueCard(id: moving.id, header: "Second identity", isNote: true)] : [])
        let fixture = Fixture(a: a, b: b, c: c)
        let document = WorkspaceDocument(selectedBoardID: a.id, boards: [a, b, c], mode: mode)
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
        context.setFillColor(CGColor(red: 0.4, green: 0.65, blue: 0.85, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let image = try #require(context.makeImage())
        let data = try #require(CFDataCreateMutable(nil, 0))
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
