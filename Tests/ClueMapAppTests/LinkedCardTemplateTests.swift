import AppKit
import ClueMapCore
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct LinkedCardTemplateTests {
    @Test func removingLastContentResetsCanvasHeightAndUndoRestoresTheWholeEdit() async throws {
        let parent = ClueCard(header: "Only the title remains", content: [ContentBlock(kind: .text, text: "Body to remove")],
            details: [ContentBlock(kind: .text, text: "Keep these details")], width: 260, height: 420)
        try await withStore(parent: parent) { store in
            let owner = try #require(store.currentBoard?.id)
            let reference = NoteID(boardID: owner, cardID: parent.id)
            let session = CardDraftSession(card: parent, location: reference,
                editorSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3, geometryEdits: $4) },
                save: { _ in })
            session.draft.content.removeAll()
            session.collapseRemovedContent(from: parent)
            #expect(session.draft.height == nil && session.geometryEdits == [.height])
            #expect(ClueCardGeometry.fixedShellHeight(session.draft) == ClueCardGeometry.minimumHeight(session.draft))
            session.checkpoint(); session.requestSave()
            #expect(store.card(for: reference)?.height == nil && store.card(for: reference)?.content.isEmpty == true)
            #expect(store.card(for: reference)?.details == parent.details)
            store.undo()
            #expect(store.card(for: reference) == parent)
            store.redo()
            #expect(store.card(for: reference)?.height == nil && store.card(for: reference)?.content.isEmpty == true)
            await store.flush()
            let reopened = try await store.repository.load()
            #expect(reopened?.boards.first?.cards.first?.height == nil)
        }
    }

    @Test func explicitHeightAndUnchangedHeaderOnlyGeometryAreNotDiscarded() {
        let original = ClueCard(header: "Title", content: [ContentBlock(kind: .text, text: "Body")], height: 300)
        let session = CardDraftSession(card: original, save: { _ in })
        #expect(session.updateGeometry(.height, value: 500))
        session.draft.content = []
        session.collapseRemovedContent(from: original)
        #expect(session.draft.height == 500)
        let headerOnly = ClueCard(header: "Title", height: 300)
        let unchanged = CardDraftSession(card: headerOnly, save: { _ in })
        unchanged.draft.header = "Renamed"
        unchanged.collapseRemovedContent(from: headerOnly)
        #expect(unchanged.draft.height == 300 && unchanged.geometryEdits.isEmpty)
    }

    @Test func templateCopiesOnlyFirstSectionKindsAndPreviewDimensionsWithoutParentData() async throws {
        let parent = ClueCard(header: "Source title", content: [ContentBlock(kind: .markdown, text: "# Private source"), ContentBlock(kind: .image, assetID: UUID().uuidString + ".png")],
            details: [ContentBlock(kind: .link, text: "A source", url: "https://example.com"), ContentBlock(kind: .text, text: "Extra")],
            width: 700, height: 900, references: "Source references", isNote: true)
        try await withStore(parent: parent) { store in
            store.createLinkedCard(from: parent.id, at: MapPoint(x: 800, y: 50), size: CGSize(width: 1000, height: 1200))
            let child = try #require(store.currentBoard?.cards.first { $0.id != parent.id })
            #expect(child.content.count == 1 && child.content[0].kind == .markdown)
            #expect(child.details.count == 1 && child.details[0].kind == .link)
            #expect(child.content[0].id != parent.content[0].id && child.details[0].id != parent.details[0].id)
            #expect((child.content + child.details).allSatisfy { $0.text.isEmpty && $0.url.isEmpty && $0.assetID == nil })
            #expect(child.header.isEmpty && child.references.isEmpty && !child.isNote)
            #expect(child.width == 1000 && child.height == 1200 && !child.automaticallySizesWidth)
            #expect(store.editor?.headerPlaceholder == parent.header)
            #expect(store.currentBoard?.cards.first { $0.id == parent.id } == parent)
        }
    }

    @Test func tallerNaturalShellDimensionsPersistAndGlobalDefaultsDoNotResetThem() async throws {
        let parent = ClueCard(header: "Tall source", content: [ContentBlock(kind: .text, text: String(repeating: "Full content ", count: 800))])
        try await withStore(parent: parent) { store in
            store.updateCardPreset { $0.width = 180; $0.height = 80; $0.automaticallySizesWidth = false }
            store.createLinkedCard(from: parent.id, at: MapPoint(x: 800, y: 50), size: CGSize(width: 640, height: 2200))
            let child = try #require(store.currentBoard?.cards.first { $0.id != parent.id })
            store.closeCardPopup()
            store.updateCardPreset { $0.width = 300; $0.height = nil }
            await store.flush()
            let reopened = try await store.repository.load()
            let saved = reopened?.boards.first?.cards.first { $0.id == child.id }
            #expect(saved?.width == 640 && saved?.height == 2200 && saved?.automaticallySizesWidth == false)
            #expect(store.currentBoard?.cards.first { $0.id == parent.id } == parent)
        }
    }

    @Test func nonexistentSectionsStayAbsentAndWhitespaceTitleAddsNoHint() async throws {
        let parent = ClueCard(header: "   ")
        try await withStore(parent: parent) { store in
            store.createLinkedCard(from: parent.id, at: MapPoint())
            let child = try #require(store.currentBoard?.cards.first { $0.id != parent.id })
            #expect(child.content.isEmpty && child.details.isEmpty && child.header.isEmpty)
            #expect(store.editor?.headerPlaceholder == nil)
        }
    }

    @Test func fillingAnEmptyMediaSlotRetainsOneBlockThroughClosingImport() throws {
        let placeholder = ContentBlock(kind: .image)
        let source = ClueCard(header: "", content: [placeholder])
        var saved: ClueCard?
        let session = CardDraftSession(card: source, reportError: { _ in }, save: { saved = $0 })
        #expect(session.beginImport())
        session.requestSave()
        session.completeImport([ContentBlock(kind: .image, assetID: "selected.png")], isDetails: false,
            anchor: .after(placeholder.id, in: source.content), replacingBlockID: placeholder.id)
        #expect(saved?.content.count == 1 && saved?.content.first?.id == placeholder.id)
        #expect(saved?.content.first?.assetID == "selected.png")
    }

    @Test func removedMediaPlaceholderIsNeverRecreatedByLateReplacement() throws {
        let placeholder = ContentBlock(kind: .video)
        let source = ClueCard(header: "", details: [placeholder])
        let session = CardDraftSession(card: source, reportError: { _ in }, save: { _ in })
        #expect(session.beginImport()); session.draft.details = []
        let arriving = ContentBlock(kind: .video, assetID: "selected.mov")
        session.completeImport([arriving], isDetails: true, anchor: .after(placeholder.id, in: source.details), replacingBlockID: placeholder.id)
        #expect(session.draft.details.isEmpty && session.importsInFlight == 0)
        session.cancel()
    }

    @Test func competingMediaReplacementsKeepOnlyTheFirstAndFinishClosingSave() throws {
        let placeholder = ContentBlock(kind: .image)
        let source = ClueCard(header: "", content: [placeholder])
        var saved: [ClueCard] = []
        let session = CardDraftSession(card: source, reportError: { _ in }, save: { saved.append($0) })
        #expect(session.beginImport() && session.beginImport())
        session.requestSave()
        let anchor = ContentInsertionAnchor.after(placeholder.id, in: source.content)
        session.completeImport([ContentBlock(kind: .image, assetID: "first.png")], isDetails: false,
            anchor: anchor, replacingBlockID: placeholder.id)
        #expect(saved.isEmpty && session.importsInFlight == 1)
        session.completeImport([ContentBlock(kind: .image, assetID: "second.png")], isDetails: false,
            anchor: anchor, replacingBlockID: placeholder.id)
        #expect(saved.count == 1 && saved[0].content.count == 1 && session.importsInFlight == 0)
        #expect(saved[0].content[0].id == placeholder.id && saved[0].content[0].assetID == "first.png")
    }

    @Test func typeChangedMediaSlotRetainsLateAssetWithoutOverwritingText() throws {
        let placeholder = ContentBlock(kind: .video)
        let source = ClueCard(header: "", details: [placeholder])
        var saved: ClueCard?
        let session = CardDraftSession(card: source, reportError: { _ in }, save: { saved = $0 })
        #expect(session.beginImport())
        let replacement = ContentBlock(id: placeholder.id, kind: .text, text: "My replacement text")
        session.draft.details = [replacement]
        session.requestSave()
        session.completeImport([ContentBlock(kind: .video, assetID: "late.mov")], isDetails: true,
            anchor: .after(placeholder.id, in: source.details), replacingBlockID: placeholder.id)
        #expect(saved?.details.first?.id == replacement.id && saved?.details.first?.kind == .text)
        #expect(saved?.details.first?.text == replacement.text && saved?.details.first?.assetID == "late.mov")
        #expect(session.importsInFlight == 0)
    }

    @Test func textCommitUsesItsOwningBoardAndDoesNotResurrectDeletedElements() async throws {
        let parent = ClueCard(header: "Parent")
        try await withStore(parent: parent) { store in
            let owner = try #require(store.currentBoard?.id)
            let text = try #require(store.createFrame(shape: .text))
            #expect(store.isFrameInspectorVisible)
            store.createBoard(name: "Destination")
            store.saveFrameText(text, text: "Committed on source", in: owner)
            #expect(store.workspace.boards.first { $0.id == owner }?.frames.first?.text == "Committed on source")
            #expect(store.currentBoard?.frames.isEmpty == true)
            store.selectBoard(owner); store.selectFrame(text); store.deleteSelection()
            store.saveFrameText(text, text: "Late commit", in: owner)
            #expect(store.currentBoard?.frames.isEmpty == true)
        }
    }

    private func withStore(parent: ClueCard, work: @MainActor (AppStore) async throws -> Void) async throws {
        _ = NSApplication.shared
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        let board = ClueBoard(name: "Template", cards: [parent])
        try await WorkspaceRepository(directoryURL: directory).save(WorkspaceDocument(selectedBoardID: board.id, boards: [board]))
        let store = AppStore(directoryURL: directory, preferences: nil); await store.load()
        defer { try? FileManager.default.removeItem(at: directory) }
        do { try await work(store); await store.flush() } catch { await store.flush(); throw error }
    }
}
