import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct FrameTitleInspectorTests {
    @Test func nameIsOptionalAndEveryPositionAndPlacementUpdatesTheSelectedFrameLive() async throws {
        try await withInspector { store, host, _, frames in
            let frame = frames[0]
            let title = try #require(nativeViews(NSTextField.self, in: host).first { $0.identifier?.rawValue == "clue-map-frame-title" })
            #expect(title.stringValue.isEmpty && title.placeholderString == "Frame name (optional)")
            title.stringValue = "Selected category"
            title.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: title))
            try await settle(host)
            #expect(store.currentFrame?.title == "Selected category")
            let placement = try #require(placementControl(in: host))
            #expect(placement.segmentCount == 2)
            #expect(placement.label(forSegment: 0) == "Inside" && placement.label(forSegment: 1) == "Outside")
            for (segment, value) in FrameTitlePlacement.allCases.enumerated() {
                placement.selectedSegment = segment
                if let action = placement.action { NSApp.sendAction(action, to: placement.target, from: placement) }
                try await settle(host)
                #expect(store.currentFrame?.titlePlacement == value)
                for position in FrameTitlePosition.allCases {
                    try #require(positionButton(position, in: host)).performClick(nil)
                    try await settle(host)
                    #expect(store.currentFrame?.titlePosition == position)
                    #expect(store.currentFrame?.titlePlacement == value)
                    #expect(store.selectedFrameID == frame.id && store.isFrameInspectorVisible)
                    #expect(store.currentFrame?.position == frame.position)
                    #expect(store.currentFrame?.width == frame.width && store.currentFrame?.height == frame.height)
                }
            }
            title.stringValue = ""
            title.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: title))
            try await settle(host)
            #expect(store.currentFrame?.title.isEmpty == true)
            #expect(store.currentBoard?.frames[1] == frames[1])
        }
    }

    @Test func changingInspectorSelectionRetargetsNativeNameActions() async throws {
        try await withInspector { store, host, _, frames in
            try #require(positionButton(.bottomRight, in: host)).performClick(nil)
            store.selectFrame(frames[1].id)
            try await settle(host)
            try #require(positionButton(.topCenter, in: host)).performClick(nil)
            let placement = try #require(placementControl(in: host))
            placement.selectedSegment = 0
            if let action = placement.action { NSApp.sendAction(action, to: placement.target, from: placement) }
            try await settle(host)
            #expect(store.currentFrame?.id == frames[1].id && store.isFrameInspectorVisible)
            #expect(store.currentFrame?.titlePosition == .topCenter && store.currentFrame?.titlePlacement == .inside)
            #expect(store.currentBoard?.frames[0].titlePosition == .bottomRight)
            #expect(store.currentBoard?.frames[0].titlePlacement == .outside)
            #expect(store.currentBoard?.frames[0].title.isEmpty == true)
            #expect(store.currentFrame?.title == frames[1].title)
        }
    }

    @Test func positionChoicesUseTwoRowsAndThreeColumnsWithinTheCompactInspector() async throws {
        try await withInspector { _, host, _, _ in
            let buttons = try FrameTitlePosition.allCases.map { try #require(positionButton($0, in: host)) }
            let rectangles = buttons.map { $0.convert($0.bounds, to: host) }
            #expect(rectangles.allSatisfy { $0.minX >= 0 && $0.maxX <= host.bounds.width + 1 && $0.width > 40 })
            for offset in [0, 3] {
                #expect(abs(rectangles[offset].midY - rectangles[offset + 1].midY) < 1)
                #expect(abs(rectangles[offset].midY - rectangles[offset + 2].midY) < 1)
                #expect(rectangles[offset].maxX < rectangles[offset + 1].minX)
                #expect(rectangles[offset + 1].maxX < rectangles[offset + 2].minX)
            }
            #expect(abs(rectangles[0].midY - rectangles[3].midY) > 30)
            #expect(abs(rectangles[0].midX - rectangles[3].midX) < 1)
            #expect(abs(rectangles[1].midX - rectangles[4].midX) < 1)
            #expect(abs(rectangles[2].midX - rectangles[5].midX) < 1)
        }
    }

    private func withInspector(_ work: (AppStore, NSHostingView<FrameInspector>, NSWindow, [ClueFrame]) async throws -> Void) async throws {
        _ = NSApplication.shared
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        let frames = [ClueFrame(position: MapPoint(x: 10, y: 20)), ClueFrame(title: "Another category", shape: .ellipse)]
        let board = ClueBoard(name: "Frame inspector", frames: frames)
        try await WorkspaceRepository(directoryURL: directory).save(WorkspaceDocument(selectedBoardID: board.id, boards: [board]))
        let store = AppStore(directoryURL: directory, preferences: nil)
        await store.load(); store.selectFrame(frames[0].id)
        try #require(store.currentFrame?.id == frames[0].id)
        let host = NSHostingView(rootView: FrameInspector(store: store))
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 310, height: 660),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { window.close(); try? FileManager.default.removeItem(at: directory) }
        try await settle(host)
        do { try await work(store, host, window, frames); store.endFrameEdit(); await store.flush() }
        catch { store.endFrameEdit(); await store.flush(); throw error }
    }
    private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        view.layoutSubtreeIfNeeded()
    }
    private func nativeViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { nativeViews(type, in: $0) }
    }
    private func positionButton(_ position: FrameTitlePosition, in host: NSView) -> NSButton? {
        let identifier = "clue-map-frame-title-position-" + position.rawValue
        return nativeViews(NSButton.self, in: host).first { $0.identifier?.rawValue == identifier }
    }
    private func placementControl(in host: NSView) -> NSSegmentedControl? {
        nativeViews(NSSegmentedControl.self, in: host).first {
            $0.segmentCount == 2 && $0.label(forSegment: 0) == "Inside" && $0.label(forSegment: 1) == "Outside"
        }
    }
}
