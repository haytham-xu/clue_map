import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct FramePresetTests {
    @Test func defaultsCreateCompactOpaqueFramesAndUndoAtomically() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory, preferences: nil)
        await store.load()
        store.createBoard(name: "Preset")
        let original = try #require(store.currentBoard)
        let id = try #require(store.createPresetFrame(at: MapPoint(x: 200, y: 100)))
        let frame = try #require(store.currentFrame)
        #expect(frame.id == id && frame.shape == .roundedRectangle && frame.title.isEmpty && frame.text.isEmpty)
        #expect(frame.width == 140 && frame.height == 64 && frame.position == MapPoint(x: 130, y: 68))
        #expect(frame.cornerRadius == 10)
        #expect(frame.fillColor == ConnectionColor(red: 1, green: 1, blue: 1) && frame.fillOpacity == 1)
        #expect(frame.appearance.pattern == .solid && frame.appearance.opacity == 1 && frame.appearance.width == 1.5)
        #expect(frame.appearance.color == FramePresetSettings().appearance.color)
        #expect(store.isFrameInspectorVisible && store.selectedElementIDs == [id])
        store.undo()
        #expect(store.currentBoard?.frames == original.frames)
        store.redo()
        #expect(store.currentBoard?.frames.last == frame)
        store.updateFramePreset { $0.width = 240; $0.filled = false }
        #expect(store.currentBoard?.frames.last == frame, "Changing defaults must not edit existing Frames")
        _ = store.createPresetFrame()
        #expect(store.currentFrame?.width == 240 && store.currentFrame?.fillColor == nil)
        _ = store.createFrame(shape: .roundedRectangle)
        #expect(store.currentFrame?.width == ClueFrame.defaultWidth && store.currentFrame?.fillColor == nil)
        await store.flush()
        #expect(try await store.repository.load()?.boards.last?.frames.contains(frame) == true)
    }

    @Test func preferencesPersistAllFieldsAndRejectInvalidChanges() throws {
        let suite = "ClueMapFramePresetTests-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AppStore(directoryURL: directory, preferences: preferences)
        store.updateFramePreset {
            $0.width = 180; $0.height = 90; $0.filled = false; $0.cornerRadius = 9
            $0.fillColor = ConnectionColor(red: 0.2, green: 0.4, blue: 0.6); $0.fillOpacity = 0.45
            $0.appearance = ConnectionAppearance(width: 3, color: .accent, opacity: 0.8, pattern: .dotted)
        }
        let saved = store.framePreset
        #expect(AppStore(directoryURL: directory, preferences: preferences).framePreset == saved)
        for invalid in [0.0, -1, Double.infinity, Double.nan] {
            store.updateFramePreset { $0.width = invalid }
            #expect(store.framePreset == saved && store.errorMessage != nil)
        }
        store.updateFramePreset { $0.fillOpacity = 1.1 }
        #expect(store.framePreset == saved)
        store.updateFramePreset { $0.appearance.width = 20 }
        #expect(store.framePreset == saved)
        store.updateFramePreset { $0.cornerRadius = -1 }
        #expect(store.framePreset == saved)
        var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        legacy.removeValue(forKey: "cornerRadius")
        #expect(try JSONDecoder().decode(FramePresetSettings.self,
            from: JSONSerialization.data(withJSONObject: legacy)).cornerRadius == 18)
        #expect(AppStore(directoryURL: directory, preferences: nil).framePreset == FramePresetSettings())
        preferences.set(Data("invalid".utf8), forKey: FramePresetSettings.preferenceKey)
        let corrupt = AppStore(directoryURL: directory, preferences: preferences)
        #expect(corrupt.errorMessage != nil && corrupt.framePreset == FramePresetSettings())
        #expect(preferences.data(forKey: FramePresetSettings.preferenceKey) == Data("invalid".utf8))
    }

    @Test func previousBuiltInHeightMigratesWithoutDiscardingOtherPresetValues() throws {
        let suite = "ClueMapFramePresetHeightMigration-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        var old = FramePresetSettings()
        old.height = 60
        old.fillOpacity = 0.6
        preferences.set(try JSONEncoder().encode(old), forKey: FramePresetSettings.preferenceKey)

        let store = AppStore(directoryURL: FileManager.default.temporaryDirectory, preferences: preferences)
        #expect(store.framePreset.width == 140 && store.framePreset.height == 64)
        #expect(store.framePreset.fillOpacity == 0.6)
        #expect(try JSONDecoder().decode(FramePresetSettings.self,
            from: #require(preferences.data(forKey: FramePresetSettings.preferenceKey))).height == 64)
    }

    @Test func toolbarHasFourDirectOrderedActionsInBothSizes() {
        _ = NSApplication.shared
        for compact in [false, true] {
            var selected: FrameToolbar.Item?
            let host = NSHostingView(rootView: FrameToolbar(compact: compact) { selected = $0 })
            host.frame = CGRect(x: 0, y: 0, width: 160, height: 40)
            host.layoutSubtreeIfNeeded()
            let buttons = views(NSButton.self, in: host)
            #expect(buttons.map { $0.identifier?.rawValue } == FrameToolbar.Item.allCases.map(\.identifier))
            #expect(buttons.count == 4 && buttons.last?.accessibilityLabel() == "Add Text")
            for (button, item) in zip(buttons, FrameToolbar.Item.allCases) {
                #expect(button.image != nil && button.menu == nil && button.title.isEmpty)
                button.performClick(nil)
                #expect(selected == item)
            }

        }
    }

    @Test func linkedFramesCopyOnlyGeometryAndStyleAndUndoWithTheirFreeEdge() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory, preferences: nil)
        await store.load(); store.createBoard(name: "Linked Frames")
        let boardID = try #require(store.currentBoard?.id)
        let parentID = try #require(store.createPresetFrame())
        store.updateFrame(parentID) {
            $0.title = "Do not copy"; $0.text = "Private parent content"; $0.cornerRadius = 4
            $0.titleTextStyle = TextStyle(size: 24); $0.textStyle = TextStyle(size: 20)
        }
        let parent = try #require(store.currentFrame)
        store.createLinkedFrame(from: parentID, at: MapPoint(x: 200, y: 0), in: boardID)
        let child = try #require(store.currentFrame)
        #expect(child.id != parentID && child.title.isEmpty && child.text.isEmpty)
        #expect(child.width == parent.width && child.height == parent.height && child.cornerRadius == 4)
        #expect(child.appearance == parent.appearance && child.fillColor == parent.fillColor && child.fillOpacity == parent.fillOpacity)
        #expect(child.titleTextStyle == parent.titleTextStyle && child.textStyle == parent.textStyle)
        #expect(child.position == MapPoint(x: 200, y: 0) && store.isFrameInspectorVisible)
        let edge = try #require(store.currentBoard?.connections.last)
        #expect(edge.a == parentID && edge.b == child.id && edge.type == .free)
        store.undo()
        #expect(store.currentBoard?.frames == [parent] && store.currentBoard?.connections.isEmpty == true)
        store.redo()
        #expect(store.currentBoard?.frames == [parent, child] && store.currentBoard?.connections == [edge])
        store.updateFrame(child.id) { $0.cornerRadius = -1 }
        #expect(store.currentBoard?.frames.last == child && store.errorMessage != nil)
        store.createBoard(name: "Other")
        store.createLinkedFrame(from: parentID, at: MapPoint(), in: boardID)
        #expect(store.currentBoard?.frames.isEmpty == true && store.currentBoard?.connections.isEmpty == true)
        await store.flush()
    }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }
}
