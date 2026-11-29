import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct FrameCanvasTests {
    @Test func hollowFrameKeepsCardHitTargetsAndBackgroundPixels() async throws {
        _ = NSApplication.shared
        let card = ClueCard(header: "Inside the frame", content: [ContentBlock(kind: .text, text: "The card keeps its own surface.")],
                            position: MapPoint(x: -140, y: -70), width: 280, height: 140)
        let frame = ClueFrame(title: "A visual group", position: MapPoint(x: -350, y: -200), width: 640, height: 400,
                              appearance: ConnectionAppearance(width: 4, opacity: 1, pattern: .solid))
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1100, height: 800))
        let window = makeWindow(surface); defer { window.close() }
        var board = ClueBoard(name: "Frame test", cards: [card])
        surface.apply(configuration(board))
        try await settle(surface)
        let emptyPoint = CGPoint(x: -250, y: 150)
        let emptyPixels = try pixels(in: surface.canvas, around: surface.worldToView(emptyPoint))
        board.frames = [frame]
        surface.apply(configuration(board))
        try await settle(surface)
        #expect(surface.canvas.frameBounds[frame.id] == CGRect(x: -350, y: -200, width: 640, height: 400))
        #expect(surface.canvas.nodeBounds.count == 2 && surface.canvas.cardBounds.count == 1)
        #expect(try pixels(in: surface.canvas, around: surface.worldToView(emptyPoint)) == emptyPixels,
                "The frame interior must keep the original canvas pixels")
        let cardHit = try #require(surface.canvas.hitTest(surface.worldToView(CGPoint(x: 0, y: 30))))
        #expect(cardHit !== surface.canvas, "An enclosing frame must not steal its card's hit target")
        #expect(surface.canvas.hitTest(surface.worldToView(emptyPoint)) === surface.canvas)
        var selected: UUID?
        surface.apply(configuration(board, frameSelection: { selected = $0 }))
        let border = CGPoint(x: -350, y: 0)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: border, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: border, surface: surface, window: window))
        #expect(selected == frame.id)
    }

    @Test func framePortsCreateAnchoredConnectionsAndHollowFramesDoNotDetourThem() async throws {
        _ = NSApplication.shared
        let frame = ClueFrame(title: "Source frame", position: MapPoint(x: -450, y: -230), width: 300, height: 460)
        let other = ClueFrame(title: "Transparent corridor", position: MapPoint(x: -100, y: -190), width: 300, height: 380)
        let card = ClueCard(header: "Target card", position: MapPoint(x: 250, y: -70), width: 200, height: 140)
        var board = ClueBoard(name: "Mixed endpoints", cards: [card], frames: [frame, other])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = makeWindow(surface); defer { window.close() }
        var captured: (UUID, ConnectionPort, UUID, ConnectionPort)?
        surface.apply(configuration(board, selectedFrame: frame.id, connect: { captured = ($0, $1, $2, $3) }))
        try await settle(surface)
        let start = try #require(surface.canvas.portPoint(for: frame.id, port: .right))
        let end = try #require(surface.canvas.portPoint(for: card.id, port: .left))
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        #expect(captured?.0 == frame.id && captured?.1 == .right && captured?.2 == card.id && captured?.3 == .left)
        let edge = Connection(a: frame.id, b: card.id, aPort: .right, bPort: .left)
        board.connections = [edge]
        surface.apply(configuration(board, selectedFrame: frame.id, selectedConnection: edge.id))
        try await readyPath(edge.id, surface: surface)
        let path = try #require(surface.canvas.connectionPath(for: edge.id))
        #expect(path.points.first == start && path.points.last == end)
        #expect(path.points.allSatisfy { abs($0.y - start.y) < 0.01 }, "A hollow unrelated frame must not create a detour")
    }

    @Test func freeConnectionsCanFinishOnFrameBordersButNotEmptyInteriors() async throws {
        _ = NSApplication.shared
        let first = ClueFrame(title: "First", position: MapPoint(x: -450, y: -180), width: 280, height: 360)
        let second = ClueFrame(title: "Second", position: MapPoint(x: 150, y: -180), width: 280, height: 360)
        let board = ClueBoard(name: "Frame to frame", frames: [first, second])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = makeWindow(surface); defer { window.close() }
        var captured: (UUID, UUID)?
        surface.apply(configuration(board, selectedFrame: first.id, type: .free, free: { captured = ($0, $1) }))
        try await settle(surface)
        let start = try #require(surface.canvas.portPoint(for: first.id, port: .right))
        let interior = CGPoint(x: 290, y: 0)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: interior, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: interior, surface: surface, window: window))
        #expect(captured?.0 == nil, "Only a frame's border/ports participate in connection drops")
        let border = try #require(surface.canvas.portPoint(for: second.id, port: .left))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: border, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: border, surface: surface, window: window))
        #expect(captured?.0 == first.id && captured?.1 == second.id)
    }

    @Test func movingAndResizingFramePreservesContainedCardsAndCommitsOneGesture() async throws {
        _ = NSApplication.shared
        let card = ClueCard(header: "Stays put", position: MapPoint(x: -140, y: -70), width: 280, height: 140)
        let frame = ClueFrame(title: "Move this label", position: MapPoint(x: -400, y: -220), width: 800, height: 440)
        let board = ClueBoard(name: "Frame gestures", cards: [card], frames: [frame])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = makeWindow(surface); defer { window.close() }
        var moves: [(MapPoint, Bool)] = []
        var sizes: [(Double, Double, Bool)] = []
        surface.apply(configuration(board, moveFrame: { _, point, final in moves.append((point, final)) },
            resizeFrame: { _, width, height, final in sizes.append((width, height, final)) }))
        try await settle(surface)
        let cardBefore = surface.canvas.cardBounds[card.id]
        let label = CGPoint(x: -375, y: -232), moved = CGPoint(x: label.x + 40, y: label.y + 30)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: label, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: moved, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: moved, surface: surface, window: window))
        #expect(moves.last?.0 == MapPoint(x: -360, y: -190) && moves.filter { $0.1 }.count == 1)
        #expect(surface.canvas.cardBounds[card.id] == cardBefore)
        let bounds = try #require(surface.canvas.frameBounds[frame.id])
        let corner = CGPoint(x: bounds.maxX, y: bounds.maxY), resized = CGPoint(x: corner.x + 110, y: corner.y + 90)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: corner, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: resized, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: resized, surface: surface, window: window))
        #expect(sizes.last?.0 == 910 && sizes.last?.1 == 530 && sizes.filter { $0.2 }.count == 1)
        #expect(surface.canvas.cardBounds[card.id] == cardBefore)
    }

    @Test func tinyCardsKeepExactWidthNearestChosenPortsAndCornerResizing() async throws {
        _ = NSApplication.shared
        let thin = ClueCard(header: "Thin", content: [ContentBlock(kind: .text, text: "Small card")],
                            position: MapPoint(x: -160, y: -70), width: 8, height: 140, automaticallySizesWidth: false)
        let target = ClueCard(header: "Target", position: MapPoint(x: 200, y: -70), width: 200, height: 140)
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let window = makeWindow(surface); defer { window.close() }
        var connection: (ConnectionPort, ConnectionPort)?
        var size: (Double, Double?)?
        var edits = 0
        surface.apply(configuration(ClueBoard(name: "Tiny cards", cards: [thin, target]), selectedCard: thin.id,
            connect: { _, start, _, end in connection = (start, end) }, resizeCard: { _, width, height, _ in size = (width, height) },
            editCard: { _ in edits += 1 }))
        try await settle(surface)
        #expect(surface.canvas.cardBounds[thin.id]?.width == 8)
        let startingHeight = try #require(surface.canvas.cardBounds[thin.id]?.height)
        let start = try #require(surface.canvas.portPoint(for: thin.id, port: .left))
        let end = try #require(surface.canvas.portPoint(for: target.id, port: .left))
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        #expect(connection?.0 == .left && connection?.1 == .left && edits == 0)
        let body = CGPoint(x: -156, y: 30)
        let hit = try #require(surface.canvas.hitTest(surface.worldToView(body)))
        hit.mouseDown(with: try mouse(.leftMouseDown, at: body, surface: surface, window: window))
        hit.mouseUp(with: try mouse(.leftMouseUp, at: body, surface: surface, window: window))
        #expect(edits == 0)
        hit.mouseDown(with: try mouse(.leftMouseDown, at: body, surface: surface, window: window, clicks: 2))
        hit.mouseUp(with: try mouse(.leftMouseUp, at: body, surface: surface, window: window, clicks: 2))
        #expect(edits == 1)
        let rectangle = try #require(surface.canvas.cardBounds[thin.id])
        let corner = CGPoint(x: rectangle.maxX, y: rectangle.maxY), resized = CGPoint(x: corner.x + 40, y: corner.y + 20)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: corner, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: resized, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: resized, surface: surface, window: window))
        #expect(size?.0 == 48 && size?.1 == Double(startingHeight + 20))
    }

    @Test func framePaintChangesKeepReadyRoutesWhileFrameMovementUpdatesEndpoints() async throws {
        _ = NSApplication.shared
        var frame = ClueFrame(title: "Source", position: MapPoint(x: -400, y: -200), width: 250, height: 400)
        let card = ClueCard(header: "Target", position: MapPoint(x: 200, y: -70), width: 200, height: 140)
        let edge = Connection(a: frame.id, b: card.id, aPort: .right, bPort: .left)
        var board = ClueBoard(name: "Frame routing", cards: [card], connections: [edge], frames: [frame])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1100, height: 800))
        let window = makeWindow(surface); defer { window.close() }
        surface.apply(configuration(board))
        try await readyPath(edge.id, surface: surface)
        let path = try #require(surface.canvas.connectionPath(for: edge.id))
        let border = surface.worldToView(CGPoint(x: -400, y: -100))
        let before = try pixels(in: surface.canvas, around: border)
        frame.appearance.width = 6; frame.appearance.pattern = .dotted; frame.appearance.opacity = 1
        frame.appearance.color = ConnectionColor(red: 0.2, green: 0.5, blue: 0.7)
        board.frames = [frame]
        surface.apply(configuration(board)); try await settle(surface)
        #expect(surface.canvas.connectionPath(for: edge.id) == path)
        #expect(try pixels(in: surface.canvas, around: border) != before)
        surface.canvas.moveHostedFrame(frame.id, to: CGPoint(x: -380, y: -170), final: true)
        try await readyPath(edge.id, surface: surface)
        let updated = try #require(surface.canvas.connectionPath(for: edge.id))
        #expect(updated.points.first == surface.canvas.portPoint(for: frame.id, port: .right))
        #expect(updated.points.last == surface.canvas.portPoint(for: card.id, port: .left))
    }

    private func configuration(_ board: ClueBoard, selectedCard: UUID? = nil, selectedFrame: UUID? = nil,
        selectedConnection: UUID? = nil, type: ConnectionType = .anchored,
        frameSelection: @escaping (UUID?) -> Void = { _ in },
        connect: @escaping (UUID, ConnectionPort, UUID, ConnectionPort) -> Void = { _, _, _, _ in },
        free: @escaping (UUID, UUID) -> Void = { _, _ in },
        moveFrame: @escaping (UUID, MapPoint, Bool) -> Void = { _, _, _ in },
        resizeFrame: @escaping (UUID, Double, Double, Bool) -> Void = { _, _, _, _ in },
        resizeCard: @escaping (UUID, Double, Double?, Bool) -> Void = { _, _, _, _ in },
        editCard: @escaping (UUID) -> Void = { _ in }) -> MapCanvasView {
        let assets = AssetRepository(directoryURL: FileManager.default.temporaryDirectory)
        return MapCanvasView(board: board, selectedCardID: selectedCard, selectedConnectionID: selectedConnection,
            actions: CanvasActions(selectCard: { _ in }, selectConnection: { _ in }, moveCard: { _, _, _ in }, connect: connect,
                editCard: editCard, toggleDetails: { _ in }, deleteSelection: {}, paste: { _ in }, dropFiles: { _, _, _ in },
                viewportChanged: { _ in }, visibleCenterChanged: { _ in }, newCard: { _ in }, connectFreely: free,
                resizeCard: resizeCard, selectFrame: frameSelection, moveFrame: moveFrame, resizeFrame: resizeFrame),
            cardContent: { card, selected in AnyView(ClueCardView(card: card, selected: selected, assets: assets,
                edit: {}, toggleDetails: {}, openLink: { _ in }, openImage: { _ in })) },
            newConnectionType: type, selectedFrameID: selectedFrame, editTrigger: .doubleClick)
    }

    private func makeWindow(_ surface: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: surface.frame.width, height: surface.frame.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = surface
        return window
    }
    private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(80)); view.layoutSubtreeIfNeeded()
    }
    private func readyPath(_ id: UUID, surface: ClueCanvasScrollView) async throws {
        try await settle(surface)
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while surface.canvas.connectionPath(for: id) == nil && ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(15)); surface.layoutSubtreeIfNeeded()
        }
    }
    private func mouse(_ type: NSEvent.EventType, at point: CGPoint, surface: ClueCanvasScrollView, window: NSWindow, clicks: Int = 1) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: surface.canvas.convert(surface.worldToView(point), to: nil),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: clicks, pressure: 1))
    }
    private func pixels(in view: NSView, around point: CGPoint) throws -> Data {
        let region = CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: region))
        view.cacheDisplay(in: region, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}
