import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor
struct OutsideSelectionCanvasTests {
    @Test func outsideBackgroundClickClearsCardFrameGroupAndConnectionFocus() async throws {
        let first = card("First", x: -300, y: -80)
        let second = card("Second", x: 160, y: 80)
        let frame = ClueFrame(position: MapPoint(x: -340, y: -200), width: 700, height: 430)
        let edge = Connection(a: first.id, b: second.id, type: .free)
        let board = ClueBoard(name: "Focus", cards: [first, second], connections: [edge], frames: [frame],
            groups: [ClueGroup(memberIDs: [first.id, frame.id])], layerOrder: [frame.id, first.id, second.id])
        let surface = surface(); let window = window(surface); defer { window.close() }
        let outside = CGPoint(x: -500, y: 300)
        for (ids, connection) in [(Set([second.id]), Optional<UUID>.none), (Set([frame.id, first.id]), nil),
                                  (Set([first.id, second.id, frame.id]), nil), (Set<UUID>(), edge.id)] {
            var selections: [Set<UUID>] = []
            surface.apply(configuration(board, selected: ids, connection: connection, selection: { selections.append($0) }))
            try await settle(surface)
            let before = surface.canvas.board
            surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: outside, surface: surface, window: window))
            surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: outside, surface: surface, window: window))
            #expect(surface.canvas.selectedElementIDs.isEmpty)
            #expect(selections.last?.isEmpty == true)
            #expect(surface.canvas.board == before, "Finishing focus must not modify or remove the selected entities")
        }
    }

    @Test func hollowShapeInteriorAndOutsideNameRemainPartOfTheSelectedFrame() async throws {
        let surface = surface(); let window = window(surface); defer { window.close() }
        for shape in [FrameShape.rectangle, .roundedRectangle, .ellipse, .diamond] {
            let frame = ClueFrame(title: "Category", position: MapPoint(x: -220, y: -120), width: 440, height: 240,
                shape: shape, titlePosition: .bottomRight, titlePlacement: .outside)
            let board = ClueBoard(name: "Hollow selection", frames: [frame])
            var changes: [Set<UUID>] = []
            surface.apply(configuration(board, selected: [frame.id], selection: { changes.append($0) }))
            try await settle(surface)
            try click(CGPoint(), surface: surface, window: window)
            #expect(surface.canvas.selectedElementIDs == [frame.id])
            let cleared = changes.contains { $0.isEmpty }
            #expect(!cleared)
            let label = try #require(surface.canvas.frameTitleBounds(for: frame.id))
            try click(CGPoint(x: label.midX, y: label.midY), surface: surface, window: window)
            #expect(surface.canvas.selectedElementIDs == [frame.id])
            #expect(surface.canvas.board?.frames == [frame])
        }
    }

    @Test func aGapInsideMultiSelectionRetainsFocusButShiftOutsideClickCompletesIt() async throws {
        let first = card("Left", x: -300, y: -80)
        let second = card("Right", x: 180, y: 80)
        let board = ClueBoard(name: "Multi-selection region", cards: [first, second])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var changes: [Set<UUID>] = []
        surface.apply(configuration(board, selected: [first.id, second.id], selection: { changes.append($0) }))
        try await settle(surface)
        try click(CGPoint(x: 0, y: 30), surface: surface, window: window)
        #expect(surface.canvas.selectedElementIDs == [first.id, second.id] && changes.isEmpty)
        try click(CGPoint(x: -500, y: 300), surface: surface, window: window, flags: .shift)
        #expect(surface.canvas.selectedElementIDs.isEmpty && changes.last?.isEmpty == true)
        #expect(surface.canvas.board?.cards == [first, second])
    }

    @Test func shiftMarqueeStillExtendsSelectionBeforeAnOutsideClickCompletesIt() async throws {
        let first = card("Already selected", x: -350, y: -150)
        let second = card("Additional", x: 100, y: 50)
        let third = card("Unselected", x: 320, y: -150)
        let board = ClueBoard(name: "Shift marquee", cards: [first, second, third])
        let surface = surface(); let window = window(surface); defer { window.close() }
        surface.apply(configuration(board, selected: [first.id])); try await settle(surface)
        let start = CGPoint(x: 60, y: 20), end = CGPoint(x: 290, y: 190)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window, flags: .shift))
        #expect(surface.canvas.selectedElementIDs == [first.id])
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window, flags: .shift))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window, flags: .shift))
        #expect(surface.canvas.selectedElementIDs == [first.id, second.id])
        try click(CGPoint(x: -500, y: 300), surface: surface, window: window)
        #expect(surface.canvas.selectedElementIDs.isEmpty)
        #expect(surface.canvas.board?.cards == [first, second, third])
    }

    @Test func visibleDetailsBelongToTheirSelectedCard() async throws {
        let clue = ClueCard(header: "Expanded", details: [ContentBlock(kind: .text, text: "Visible supporting detail")],
            position: MapPoint(x: -250, y: -180), isDetailsExpanded: true, width: 260, height: 100, automaticallySizesWidth: false)
        let board = ClueBoard(name: "Visible Details", cards: [clue])
        let surface = surface(); let window = window(surface); defer { window.close() }
        surface.apply(configuration(board, selected: [clue.id])); try await settle(surface)
        let shell = try #require(surface.canvas.cardBounds[clue.id])
        let details = try #require(surface.canvas.detailsBounds[clue.id])
        #expect(details.maxY > shell.maxY)
        try click(CGPoint(x: details.midX, y: details.minY + min(details.height / 2, 20)), surface: surface, window: window)
        #expect(surface.canvas.selectedElementIDs == [clue.id])
        #expect(surface.canvas.board?.cards.first?.details == clue.details)
    }

    @Test func aNewOutsideClickCommitsAnInterruptedCollectiveResizeInsteadOfCancellingIt() async throws {
        let clue = card("Resize", x: -250, y: -140)
        let frame = ClueFrame(position: MapPoint(x: 80, y: 30), width: 140, height: 100)
        let board = ClueBoard(name: "Complete resize", cards: [clue], frames: [frame])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var resizeUpdates: [([UUID: CanvasElementGeometry], Bool)] = [], cancels = 0
        surface.apply(configuration(board, selected: [clue.id, frame.id],
            resize: { resizeUpdates.append(($0, $1)) }, cancel: { cancels += 1 }))
        try await settle(surface)
        let handle = try #require(surface.canvas.selectionResizeHandle)
        let end = CGPoint(x: handle.x + 80, y: handle.y + 40)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: handle, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        let live = try #require(surface.canvas.board)
        #expect(resizeUpdates.last?.1 == false && live.cards[0].width > clue.width)
        try click(CGPoint(x: -500, y: 300), surface: surface, window: window)
        #expect(cancels == 0 && resizeUpdates.filter(\.1).count == 1)
        let committed = try #require(surface.canvas.board?.cards.first)
        #expect(committed.position == live.cards[0].position && abs(committed.width - live.cards[0].width) < 1)
        #expect(abs((committed.height ?? 0) - (live.cards[0].height ?? 0)) < 1 && committed.header == live.cards[0].header)
        #expect(surface.canvas.board?.frames == live.frames)
        #expect(surface.canvas.selectedElementIDs.isEmpty)
    }

    private func card(_ title: String, x: Double, y: Double) -> ClueCard {
        ClueCard(header: title, position: MapPoint(x: x, y: y), width: 160, height: 100, automaticallySizesWidth: false)
    }
    private func configuration(_ board: ClueBoard, selected: Set<UUID> = [], connection: UUID? = nil,
        selection: @escaping (Set<UUID>) -> Void = { _ in },
        resize: @escaping ([UUID: CanvasElementGeometry], Bool) -> Void = { _, _ in }, cancel: @escaping () -> Void = {}) -> MapCanvasView {
        let directory = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let assets = AssetRepository(directoryURL: directory)
        return MapCanvasView(board: board, selectedCardID: nil, selectedConnectionID: connection,
            actions: CanvasActions(selectCard: { _ in }, selectConnection: { _ in }, moveCard: { _, _, _ in }, connect: { _, _, _, _ in },
                editCard: { _ in }, toggleDetails: { _ in }, deleteSelection: {}, paste: { _ in }, dropFiles: { _, _, _ in },
                viewportChanged: { _ in }, visibleCenterChanged: { _ in }, newCard: { _ in }, selectElements: selection,
                moveElements: { _, _ in }, updateTextFrame: { _, _, _ in }, resizeElements: resize, cancelElementResize: cancel),
            cardContent: { card, selected in AnyView(ClueCardView(card: card, selected: selected, assets: assets,
                edit: {}, toggleDetails: {}, openLink: { _ in }, openImage: { _ in })) },
            selectedElementIDs: selected, editTrigger: .doubleClick)
    }
    private func surface() -> ClueCanvasScrollView {
        _ = NSApplication.shared
        return ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
    }
    private func window(_ surface: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: surface.frame.width, height: surface.frame.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = surface
        return window
    }
    private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(100)); view.layoutSubtreeIfNeeded()
    }
    private func click(_ point: CGPoint, surface: ClueCanvasScrollView, window: NSWindow, flags: NSEvent.ModifierFlags = []) throws {
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window, flags: flags))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window, flags: flags))
    }
    private func mouse(_ type: NSEvent.EventType, at point: CGPoint, surface: ClueCanvasScrollView, window: NSWindow,
                       flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: surface.canvas.convert(surface.worldToView(point), to: nil),
            modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }
}
