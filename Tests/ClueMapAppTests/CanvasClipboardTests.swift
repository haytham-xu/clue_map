import AppKit
import ClueMapCore
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct CanvasClipboardTests {
    @Test func nativeClipboardPastesExactCardAcrossBoardsAndPersistsOneUndo() async throws {
        _ = NSApplication.shared
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory, preferences: nil)
        await store.load()
        let id = try #require(store.createCard(header: "Original"))
        var original = try #require(store.currentBoard?.cards.first)
        original.width = 243; original.height = 329; original.automaticallySizesWidth = false
        original.headerTextStyle = TextStyle(size: 29, weight: .bold)
        original.content = [ContentBlock(kind: .markdown, text: "## Exact source"),
                            ContentBlock(kind: .image, assetID: UUID().uuidString.lowercased() + ".png")]
        original.details = [ContentBlock(kind: .text, text: "Details")]
        original.isDetailsExpanded = true; original.isNote = true; original.references = "Retained"
        store.saveCard(original)
        store.resizeCard(id, width: original.width, height: original.height, final: true)
        store.toggleDetails(id)
        original = try #require(store.currentBoard?.cards.first)
        store.selectCard(id)
        let clipboard = NSPasteboard.withUniqueName(); defer { clipboard.releaseGlobally() }
        store.copySelection(to: clipboard)
        #expect(clipboard.data(forType: AppStore.canvasClipboardType) != nil)
        store.createBoard(name: "Destination")
        store.paste(at: MapPoint(x: 30, y: 70), from: clipboard)
        let pasted = try #require(store.currentBoard?.cards.first)
        var restored = pasted
        restored.id = original.id; restored.position = original.position
        for index in restored.content.indices { restored.content[index].id = original.content[index].id }
        for index in restored.details.indices { restored.details[index].id = original.details[index].id }
        #expect(restored == original && pasted.id != original.id)
        #expect(store.selectedElementIDs == [pasted.id] && store.editor == nil)
        store.undo(); #expect(store.currentBoard?.cards.isEmpty == true)
        store.redo(); #expect(store.currentBoard?.cards == [pasted])
        await store.flush()
        #expect(try await store.repository.load()?.boards.last?.cards == [pasted])
        #expect(store.workspace.boards[0].cards == [original])
    }

    @Test func creationPreferenceDefaultsToCardPersistsAndRejectsStaleBoard() async throws {
        _ = NSApplication.shared
        let suite = "ClueMapCreationTests-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory, preferences: preferences)
        await store.load()
        #expect(store.canvasCreationKind == .card)
        let boardID = try #require(store.currentBoard?.id)
        store.createCanvasResource(at: MapPoint(x: 100, y: 80), in: boardID)
        #expect(store.currentBoard?.cards.count == 1 && store.editor != nil)
        store.closeCardPopup()
        store.canvasCreationKind = .ellipse
        store.createCanvasResource(at: MapPoint(x: 400, y: 300), in: boardID)
        #expect(store.currentFrame?.shape == .ellipse && store.currentBoard?.cards.count == 1)
        #expect(AppStore(directoryURL: directory, preferences: preferences).canvasCreationKind == .ellipse)
        #expect(AppStore(directoryURL: directory, preferences: nil).canvasCreationKind == .card)
        store.createBoard(name: "Other")
        store.createCanvasResource(at: MapPoint(), in: boardID)
        #expect(store.currentBoard?.cards.isEmpty == true && store.currentBoard?.frames.isEmpty == true)
        await store.flush()
    }
}
