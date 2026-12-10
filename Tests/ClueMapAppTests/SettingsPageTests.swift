import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct SettingsPageTests {
    @Test func editorDimensionsResolveBothUnitsIndependentlyAndRespectMinimums() throws {
        var settings = CardEditorWindowSettings()
        #expect(settings.size(relativeTo: CGSize(width: 1400, height: 900)) == CGSize(width: 1000, height: 730))
        settings.width = .init(value: 80, unit: .percent)
        settings.height = .init(value: 620, unit: .points)
        #expect(settings.size(relativeTo: CGSize(width: 1400, height: 900)) == CGSize(width: 1120, height: 620))
        settings.height = .init(value: 75, unit: .percent)
        #expect(settings.size(relativeTo: CGSize(width: 1200, height: 800)) == CGSize(width: 960, height: 600))
        #expect(settings.size(relativeTo: CGSize(width: 800, height: 600)) == CGSize(width: 720, height: 500))
        #expect(try JSONDecoder().decode(CardEditorWindowSettings.self, from: JSONEncoder().encode(settings)) == settings)
        for value in [Double.nan, .infinity, -1, 0, 101] {
            #expect(!CardEditorWindowSettings.Dimension(value: value, unit: .percent).isValid)
        }
    }

    @Test func devPreferencesPersistAndInvalidValuesLeaveSavedSettingsIntact() throws {
        let suite = "ClueMapDevSettings-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AppStore(directoryURL: directory, preferences: preferences)
        store.updateCardEditorWindowSettings { $0.width = .init(value: 85, unit: .percent); $0.height.value = 650 }
        let valid = store.cardEditorWindowSettings
        #expect(AppStore(directoryURL: directory, preferences: preferences).cardEditorWindowSettings == valid)
        #expect(AppStore(directoryURL: directory, preferences: nil).cardEditorWindowSettings == CardEditorWindowSettings())
        store.updateCardEditorWindowSettings { $0.width.value = 101 }
        #expect(store.errorMessage != nil && store.cardEditorWindowSettings == valid)
        #expect(AppStore(directoryURL: directory, preferences: preferences).cardEditorWindowSettings == valid)
        let corrupt = Data("invalid".utf8)
        preferences.set(corrupt, forKey: CardEditorWindowSettings.preferenceKey)
        let reloaded = AppStore(directoryURL: directory, preferences: preferences)
        #expect(reloaded.errorMessage != nil && reloaded.cardEditorWindowSettings == CardEditorWindowSettings())
        #expect(preferences.data(forKey: CardEditorWindowSettings.preferenceKey) == corrupt)
    }

    @Test func settingsNavigationPreservesBoardAndCameraAndReturnsToCurrentMode() async throws {
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory, preferences: nil)
        await store.load()
        let id = try #require(store.createCard(header: "Keep me"))
        store.editCard(id)
        let before = store.workspace
        store.showSettings()
        #expect(store.isSettingsVisible && store.editor == nil && store.workspace == before)
        store.setMode(.whiteboard)
        #expect(!store.isSettingsVisible && store.workspace == before)
        store.setMode(.notes)
        store.showSettings(); store.closeSettings()
        #expect(!store.isSettingsVisible && store.mode == .notes)
        store.showSettings()
        store.showCardInWhiteboard(NoteID(boardID: try #require(store.currentBoard?.id), cardID: id))
        #expect(!store.isSettingsVisible && store.mode == .whiteboard && store.selectedCardID == id)
        #expect(store.selectedNote == nil)
        await store.flush()
    }
}
