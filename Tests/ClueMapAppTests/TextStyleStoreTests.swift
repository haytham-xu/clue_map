import AppKit
import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct TextStyleStoreTests {
    private let titleStyle = TextStyle(family: "Avenir Next", size: 26, weight: .bold)
    private let bodyStyle = TextStyle(size: 18, weight: .medium)
    private let referenceStyle = TextStyle(family: "Menlo", size: 12, weight: .light)

    @Test func noteFormattingCheckpointsAndUndoPreserveCanvasGeometryAndText() async throws {
        let source = original()
        try await fixture(source) { store, board, _ in
            let reference = NoteID(boardID: board.id, cardID: source.id)
            store.setMode(.notes); store.selectNote(reference)
            let manager = store.undoManager; manager.removeAllActions()
            var styled = source
            styled.headerTextStyle = titleStyle; styled.referencesTextStyle = referenceStyle
            styled.content[0].textStyle = bodyStyle; styled.details[0].textStyle = titleStyle
            styled.position = MapPoint(x: 999, y: -999); styled.width = 700; styled.height = 600
            store.saveNote(reference, draft: styled, final: false)
            let applied = try #require(card(store, reference))
            #expect(applied.headerTextStyle == titleStyle && applied.content[0].textStyle == bodyStyle)
            #expect(applied.referencesTextStyle == referenceStyle && applied.details[0].textStyle == titleStyle)
            #expect(applied.header == source.header && applied.references == source.references)
            #expect(applied.position == source.position && applied.width == source.width && applied.height == source.height)
            #expect(applied.automaticallySizesWidth == source.automaticallySizesWidth && applied.isDetailsExpanded == source.isDetailsExpanded)
            #expect(!manager.canUndo)
            store.finishNoteEditing(reference)
            manager.undo()
            #expect(card(store, reference) == source && !manager.canUndo)
            manager.redo()
            #expect(card(store, reference)?.headerTextStyle == titleStyle && card(store, reference)?.referencesTextStyle == referenceStyle)
        }
    }

    @Test func aCancelledPanelNeverCommitsStagedFontsWhileSavingKeepsBlankHeaderStyle() {
        let source = original()
        var saved: [ClueCard] = []
        let cancelled = CardDraftSession(card: source, save: { saved.append($0) })
        cancelled.draft.headerTextStyle = titleStyle; cancelled.draft.content[0].textStyle = bodyStyle
        #expect(cancelled.beginImport()); cancelled.cancel()
        cancelled.completeImport([ContentBlock(kind: .image, assetID: "selected.png")], isDetails: false, anchor: .start(in: source.content))
        cancelled.requestSave()
        #expect(saved.isEmpty)
        let kept = CardDraftSession(card: source, save: { saved.append($0) })
        kept.draft.header = "  "; kept.draft.headerTextStyle = titleStyle
        kept.draft.content[0].textStyle = bodyStyle
        kept.draft.content.append(ContentBlock(kind: .text, textStyle: referenceStyle))
        kept.requestSave()
        #expect(saved.count == 1 && saved[0].header.isEmpty && saved[0].headerTextStyle == titleStyle)
        #expect(saved[0].content.count == source.content.count && saved[0].content[0].textStyle == bodyStyle)
    }

    @Test func closingImportKeepsFontStylesAfterTransferUndoReturnsItsCapturedOwner() async throws {
        let source = original(), destination = ClueBoard(name: "Another folder")
        try await fixture(source, extras: [destination]) { store, board, _ in
            let reference = NoteID(boardID: board.id, cardID: source.id)
            store.editCard(source.id)
            var finals = 0
            let editing = session(store, source, reference) { finals += 1 }
            defer { editing.cancel() }
            #expect(editing.beginImport())
            editing.draft.headerTextStyle = titleStyle; editing.draft.content[0].textStyle = bodyStyle
            editing.draft.referencesTextStyle = referenceStyle
            editing.checkpoint()
            editing.destinationBoardID = destination.id; editing.checkpoint()
            let moved = try #require(editing.location)
            #expect(moved.boardID == destination.id && card(store, moved)?.headerTextStyle == titleStyle)
            store.undo()
            #expect(editing.location == reference && card(store, reference)?.content[0].textStyle == bodyStyle)
            editing.requestSave()
            let imported = ContentBlock(kind: .text, text: "Late text", textStyle: referenceStyle)
            editing.completeImport([imported], isDetails: true, anchor: .start(in: editing.draft.details))
            let result = try #require(card(store, reference))
            #expect(finals == 1 && result.headerTextStyle == titleStyle && result.referencesTextStyle == referenceStyle)
            #expect(result.details.first == imported && result.content[0].textStyle == bodyStyle)
            #expect(result.position == source.position && result.width == source.width && result.height == source.height)
            #expect(store.workspace.boards.first { $0.id == destination.id }?.cards.isEmpty == true)
        }
    }

    @Test func referencesTextAndFontShareOneBoardUndoAndKeepOtherEntities() async throws {
        let source = original(), frame = ClueFrame(title: "Other object")
        try await fixture(source, frames: [frame]) { store, board, _ in
            let manager = store.undoManager; manager.removeAllActions()
            store.setBoardReferences(board.id, text: "Edited citations")
            store.setBoardReferencesTextStyle(board.id, style: referenceStyle)
            #expect(!manager.canUndo && store.currentBoard?.referencesTextStyle == referenceStyle)
            store.finishReferencesEditing()
            manager.undo()
            #expect(store.currentBoard?.references == board.references && store.currentBoard?.referencesTextStyle == nil)
            #expect(store.currentBoard?.cards == [source] && store.currentBoard?.frames == [frame] && !manager.canUndo)
            manager.redo()
            #expect(store.currentBoard?.references == "Edited citations" && store.currentBoard?.referencesTextStyle == referenceStyle)
        }
    }

    @Test func cardReferenceFontSynchronizationPreservesClosingDraftTextAndOtherOwners() async throws {
        let source = original()
        try await fixture(source) { store, board, _ in
            let reference = NoteID(boardID: board.id, cardID: source.id)
            store.editCard(source.id)
            let editing = session(store, source, reference)
            defer { editing.cancel() }
            #expect(editing.beginImport())
            editing.draft.header = "Staged text"; editing.draft.headerTextStyle = titleStyle
            editing.draft.content[0].textStyle = bodyStyle
            editing.requestSave()
            let otherReference = NoteID(boardID: UUID(), cardID: source.id)
            let other = CardDraftSession.reusable(card: source, namespace: store.noteNamespace(for: otherReference), reportError: { _ in },
                location: otherReference, save: { _ in })
            defer { other.cancel() }
            store.setCardReferencesTextStyle(reference, style: referenceStyle)
            #expect(editing.draft.header == "Staged text" && editing.draft.headerTextStyle == titleStyle)
            #expect(editing.draft.content[0].textStyle == bodyStyle && editing.draft.referencesTextStyle == referenceStyle)
            #expect(other.draft.referencesTextStyle == nil)
            editing.completeImport([], isDetails: false, anchor: .start(in: editing.draft.content))
            let result = try #require(card(store, reference))
            #expect(result.header == "Staged text" && result.headerTextStyle == titleStyle && result.referencesTextStyle == referenceStyle)
            #expect(result.content[0].textStyle == bodyStyle && result.position == source.position && result.width == source.width)
        }
    }

    @Test func resetReferencesToInheritedTypographySurvivesSaveAndUndo() async throws {
        var source = original(); source.referencesTextStyle = referenceStyle
        try await fixture(source) { store, board, directory in
            let reference = NoteID(boardID: board.id, cardID: source.id), manager = store.undoManager
            manager.removeAllActions()
            store.setCardReferencesTextStyle(reference, style: nil)
            store.setCardReferences(reference, text: "Updated sources", final: true)
            #expect(card(store, reference)?.referencesTextStyle == nil)
            await store.flush()
            let persisted = try #require(try await WorkspaceRepository(directoryURL: directory).load())
            #expect(persisted.boards[0].cards[0].referencesTextStyle == nil && persisted.boards[0].cards[0].references == "Updated sources")
            manager.undo()
            #expect(card(store, reference) == source && !manager.canUndo)
        }
    }

    @Test func invalidFontSettingsAreRejectedBeforeChangingWorkspaceOrLayout() async throws {
        let source = original(), frame = ClueFrame(title: "Keep Frame", text: "Keep text")
        try await fixture(source, frames: [frame]) { store, board, _ in
            let reference = NoteID(boardID: board.id, cardID: source.id), before = store.workspace
            var invalid = source; invalid.headerTextStyle = TextStyle(size: .infinity)
            store.saveCard(invalid); store.saveNote(reference, draft: invalid, final: true)
            #expect(store.saveEditorDraft(reference, draft: invalid, destinationBoardID: board.id, final: true) == nil)
            store.setBoardReferencesTextStyle(board.id, style: TextStyle(size: 0))
            store.setCardReferencesTextStyle(reference, style: TextStyle(family: " "))
            store.updateFrame(frame.id) { $0.textStyle = TextStyle(size: 513) }
            #expect(store.workspace == before)
        }
    }

    private func original() -> ClueCard {
        ClueCard(header: "Original", content: [ContentBlock(kind: .text, text: "Original body")],
            details: [ContentBlock(kind: .markdown, text: "Original details")], position: MapPoint(x: 20, y: 30),
            isDetailsExpanded: true, width: 230, height: 200, references: "Original citations", isNote: true, automaticallySizesWidth: false)
    }
    private func card(_ store: AppStore, _ reference: NoteID) -> ClueCard? {
        store.workspace.boards.first { $0.id == reference.boardID }?.cards.first { $0.id == reference.cardID }
    }
    private func session(_ store: AppStore, _ card: ClueCard, _ reference: NoteID, final: @escaping () -> Void = {}) -> CardDraftSession {
        CardDraftSession.reusable(card: card, namespace: store.noteNamespace(for: reference), reportError: { _ in }, location: reference,
            editorSave: { owner, draft, destination, finishing, fields in
                if finishing { final() }
                return store.saveEditorDraft(owner, draft: draft, destinationBoardID: destination, final: finishing, geometryEdits: fields)
            }, save: { _ in })
    }
    private func fixture(_ source: ClueCard, frames: [ClueFrame] = [], extras: [ClueBoard] = [],
                         work: (AppStore, ClueBoard, URL) async throws -> Void) async throws {
        _ = NSApplication.shared
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        let board = ClueBoard(name: "Fonts", cards: [source], references: "Original board citations", frames: frames)
        try await WorkspaceRepository(directoryURL: directory).save(WorkspaceDocument(selectedBoardID: board.id, boards: [board] + extras))
        let store = AppStore(directoryURL: directory, preferences: nil); await store.load()
        defer { try? FileManager.default.removeItem(at: directory) }
        do { try await work(store, board, directory); await store.flush() }
        catch { await store.flush(); throw error }
    }
}
