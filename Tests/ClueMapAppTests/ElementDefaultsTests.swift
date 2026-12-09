import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct ElementDefaultsTests {
    private func directory() -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        return root.appendingPathComponent(UUID().uuidString)
    }

    @Test func everyNewElementIsFrontmostAndUndoRestoresPreviousLayerOrder() async throws {
        let directory = directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory, preferences: nil); await store.load()
        let first = try #require(store.createPresetFrame())
        let card = try #require(store.createCard(header: "Card"))
        let text = try #require(store.createFrame(shape: .text))
        #expect(store.currentBoard?.orderedElementIDs == [first, card, text])
        store.selectFrame(first); store.changeLayer(.bringToFront)
        let before = try #require(store.currentBoard)
        let next = try #require(store.createFrame(shape: .ellipse))
        #expect(store.currentBoard?.orderedElementIDs == before.orderedElementIDs + [next])
        store.undo(); #expect(store.currentBoard?.layerOrder == before.layerOrder)
        store.redo(); #expect(store.currentBoard?.orderedElementIDs.last == next)
        let parent = try #require(store.currentBoard?.frames.first { $0.id == first })
        store.createLinkedFrame(from: parent.id, at: MapPoint(x: 300, y: 200), in: before.id)
        #expect(store.currentBoard?.orderedElementIDs.last == store.selectedFrameID)
        let selectedOrder = store.currentBoard?.layerOrder
        store.selectCard(card)
        #expect(store.currentBoard?.layerOrder == selectedOrder)
        await store.flush()
    }

    @Test func customCardSizesPersistApplyToNewCardsAndKeepExistingGeometry() async throws {
        let directory = directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "ClueMapCardDefaults-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite)); defer { preferences.removePersistentDomain(forName: suite) }
        let store = AppStore(directoryURL: directory, preferences: preferences); await store.load()
        let oldID = try #require(store.createCard())
        let old = try #require(store.currentBoard?.cards.first)
        store.updateCardPreset { $0.width = 410; $0.height = 220; $0.automaticallySizesWidth = false }
        let id = try #require(store.createCard(at: MapPoint(x: 100, y: 200), staggered: false))
        let new = try #require(store.currentBoard?.cards.first { $0.id == id })
        #expect(new.width == 410 && new.height == 220 && !new.automaticallySizesWidth)
        #expect(new.position == MapPoint(x: -105, y: 90))
        #expect(store.currentBoard?.cards.first { $0.id == oldID } == old)
        #expect(AppStore(directoryURL: directory, preferences: preferences).cardPreset == store.cardPreset)
        let valid = store.cardPreset
        store.updateCardPreset { $0.width = 0; $0.height = -.infinity }
        #expect(store.cardPreset == valid)
        store.updateCardPreset { $0 = CardPresetSettings() }
        #expect(store.cardPreset.height == nil && store.cardPreset.automaticallySizesWidth)
        await store.flush()
    }

    @Test func maximumBlockEditorHeightPersistsWithInjectedPreferencesAndRejectsInvalidValues() throws {
        let suite = "ClueMapEditorHeight-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let directory = directory()
        let store = AppStore(directoryURL: directory, preferences: preferences)
        store.maximumEditorBlockHeight = 620
        #expect(AppStore(directoryURL: directory, preferences: preferences).maximumEditorBlockHeight == 620)
        store.maximumEditorBlockHeight = -.infinity
        #expect(store.maximumEditorBlockHeight == 620)
        #expect(AppStore(directoryURL: directory, preferences: nil).maximumEditorBlockHeight == CardEditorSettings.defaultMaximumHeight)
    }

    @Test func inlineTextAlignmentUpdatesWithoutChangingTextSelectionOrUndo() throws {
        let editor = CanvasInlineTextEditor(text: "First line\nSecond line", identifier: "alignment-test") { _ in }
        editor.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        editor.textView.setSelectedRange(NSRange(location: 3, length: 4))
        let selected = editor.textView.selectedRanges
        for horizontal in FrameTextHorizontalAlignment.allCases {
            for vertical in FrameTextVerticalAlignment.allCases {
                editor.configure(scale: 1, horizontal: horizontal, vertical: vertical)
                editor.layoutSubtreeIfNeeded()
                #expect(editor.textView.string == "First line\nSecond line" && editor.textView.selectedRanges == selected)
                #expect(editor.textView.alignment == FrameTextLayout.paragraphAlignment(horizontal))
                let lastStyle = editor.textView.textStorage?.attribute(.paragraphStyle,
                    at: editor.textView.string.utf16.count - 1, effectiveRange: nil) as? NSParagraphStyle
                #expect(lastStyle?.alignment == FrameTextLayout.paragraphAlignment(horizontal))
                #expect(editor.textView.undoManager?.canUndo == false)
                if vertical == .top { #expect(editor.textView.textContainerInset.height == 12) }
                if vertical == .bottom { #expect(editor.textView.textContainerInset.height > 100) }
            }
        }
        editor.invalidate()
    }

    @Test func languageChangesKeepDraftsDataAndNativeControlsIntact() async throws {
        _ = NSApplication.shared
        defer { AppLocalization.shared.language = .english }
        let directory = directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory, preferences: nil); await store.load()
        let id = try #require(store.createCard(header: "Settings"))
        store.editCard(id)
        let host = NSHostingView(rootView: MainView(store: store))
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 1400, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { store.closeCardPopup(); window.close() }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(100))
        let popup = try #require(NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "clue-map-card-editor-window" })
        let form = try #require(popup.contentView)
        form.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        form.layoutSubtreeIfNeeded()
        let title = try #require(views(NSTextField.self, form).first {
            $0.identifier?.rawValue == "clue-map-editor-title" || $0.accessibilityIdentifier() == "clue-map-editor-title" || $0.stringValue == "Settings"
        })
        #expect(popup.makeFirstResponder(title))
        let text = try #require(title.currentEditor() as? NSTextView)
        text.setSelectedRange(NSRange(location: 2, length: 3))
        let selection = text.selectedRange()
        let before = store.workspace
        store.language = .chinese
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(100))
        #expect(L10n.text("Settings") == "设置" && L10n.text("Left") == "靠左")
        #expect(popup.title == "卡片编辑器")
        #expect(views(NSTextField.self, form).contains { $0 === title })
        #expect(title.stringValue == "Settings" && store.workspace == before)
        #expect(title.currentEditor() === text && text.selectedRange() == selection)
        store.language = .english
        try await Task.sleep(for: .milliseconds(100))
        #expect(L10n.text("Settings") == "Settings" && title.stringValue == "Settings")
        await store.flush()
    }

    private func views<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] {
        ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { views(type, $0) }
    }

    @Test func languagePreferenceAndStandardMenusSwitchInBothDirections() async throws {
        _ = NSApplication.shared
        let suite = "ClueMapLanguageTests-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        let originalMenu = NSApp.mainMenu
        defer { preferences.removePersistentDomain(forName: suite); NSApp.mainMenu = originalMenu; AppLocalization.shared.language = .english }
        let menu = NSMenu()
        let file = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        let submenu = NSMenu(); submenu.addItem(NSMenuItem(title: "Copy", action: nil, keyEquivalent: ""))
        file.submenu = submenu; menu.addItem(file); NSApp.mainMenu = menu
        let store = AppStore(directoryURL: directory(), preferences: preferences)
        store.language = .chinese; AppLocalization.shared.refreshSystemUI()
        #expect(file.title == "文件" && submenu.items[0].title == "复制")
        #expect(preferences.string(forKey: AppLanguage.preferenceKey) == AppLanguage.chinese.rawValue)
        #expect(AppStore(directoryURL: directory(), preferences: preferences).language == .chinese)
        store.language = .english; AppLocalization.shared.refreshSystemUI()
        #expect(file.title == "File" && submenu.items[0].title == "Copy")
        #expect(AppStore(directoryURL: directory(), preferences: nil).language == .english)
    }
}
