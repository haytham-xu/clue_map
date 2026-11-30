import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) struct PinnedCanvasGeometryTests {
    @Test @MainActor func freeDragUpdatesVisibleCurveAndHandleBeforeMouseUpAndKeepsReleasePreview() async throws {
        _ = NSApplication.shared
        let source = ClueCard(header: "Source", position: MapPoint(x: -450, y: -100), width: 220, height: 120)
        let target = ClueCard(header: "Target", position: MapPoint(x: 150, y: -100), width: 220, height: 120)
        let obstacle = ClueCard(header: "Obstacle", position: MapPoint(x: -50, y: -150), width: 160, height: 200)
        let edge = Connection(a: source.id, b: target.id, type: .free)
        var board = ClueBoard(name: "Live Free curve", cards: [source, target, obstacle], connections: [edge])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = offscreenWindow(surface)
        defer { window.close() }
        var guides: [MapPoint] = []
        var finished = false
        func configure() {
            surface.apply(configuration(board, selected: nil, selectedConnection: edge.id,
                freeRoute: { _, points, final in guides = points; finished = final }))
        }
        configure()
        try await settleRoute(surface, id: edge.id)
        let canvas = surface.canvas
        let original = try #require(canvas.connectionPath(for: edge.id))
        let handle = try #require(canvas.freeHandles(for: edge.id).first)
        let obstacleBounds = try #require(canvas.cardBounds[obstacle.id])
        let direction: CGFloat = handle.point.y < obstacleBounds.midY ? -1 : 1
        var previous = original
        var destination = handle.point
        canvas.mouseDown(with: try event(.leftMouseDown, world: handle.point, canvas: canvas, window: window))
        for step in 1...8 {
            destination = CGPoint(x: handle.point.x + CGFloat(step) * 2, y: handle.point.y + CGFloat(step) * 4 * direction)
            canvas.mouseDragged(with: try event(.leftMouseDragged, world: destination, canvas: canvas, window: window))
            let current = try #require(canvas.connectionPath(for: edge.id))
            #expect(current != previous, "Visible geometry must change within mouseDragged, before route search or mouseUp")
            #expect(current.sampledPoints(stepsPerCurve: 100).contains { hypot($0.x - destination.x, $0.y - destination.y) < 0.001 })
            let control = try #require(canvas.freeHandles(for: edge.id).first(where: { $0.index == handle.index }))
            #expect(hypot(control.point.x - destination.x, control.point.y - destination.y) < 0.001)
            #expect(current.sampledPoints(stepsPerCurve: 100).allSatisfy { point in
                !canvas.cardBounds.values.contains { $0.insetBy(dx: 0.001, dy: 0.001).contains(point) }
            })
            #expect(!finished)
            if step < 8 {
                board.connections[0].freeWaypoints = guides
                configure()
                #expect(canvas.connectionPath(for: edge.id) == current, "A live model update must not replace the cheap preview")
            }
            previous = current
        }
        canvas.mouseUp(with: try event(.leftMouseUp, world: destination, canvas: canvas, window: window))
        #expect(finished)
        #expect(canvas.connectionPath(for: edge.id) == previous, "Keep the safe released curve until final routing completes")
        board.connections[0].freeWaypoints = guides
        configure()
        let expected = try #require(ObstacleRouter.connectionPaths(connections: board.connections,
            nodes: canvas.cardBounds.map { RoutingNode(id: $0.key, rect: $0.value) })[edge.id])
        try await settleCanonicalRoute(surface, id: edge.id, expected: expected)
        let final = try #require(canvas.connectionPath(for: edge.id))
        #expect(final == expected, "The committed preview must retire when final canonical routing arrives")
        #expect(final.sampledPoints(stepsPerCurve: 100).contains { hypot($0.x - destination.x, $0.y - destination.y) < 0.001 })
    }

    @Test @MainActor func freeDragFindsSafeOppositeDetourWhileHeldAndCancelRejectsLateResults() async throws {
        _ = NSApplication.shared
        let source = ClueCard(header: "Source", position: MapPoint(x: -450, y: -100), width: 220, height: 120)
        let target = ClueCard(header: "Target", position: MapPoint(x: 150, y: -100), width: 220, height: 120)
        let obstacle = ClueCard(header: "Obstacle", position: MapPoint(x: -50, y: -150), width: 160, height: 200)
        let edge = Connection(a: source.id, b: target.id, type: .free)
        let board = ClueBoard(name: "Opposite Free detour", cards: [source, target, obstacle], connections: [edge])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = offscreenWindow(surface)
        defer { window.close() }
        surface.apply(configuration(board, selected: nil, selectedConnection: edge.id))
        try await settleRoute(surface, id: edge.id)
        let canvas = surface.canvas
        let original = try #require(canvas.connectionPath(for: edge.id))
        let handle = try #require(canvas.freeHandles(for: edge.id).first)
        let rect = try #require(canvas.cardBounds[obstacle.id])
        let y = handle.point.y < rect.midY ? rect.maxY + 48 : rect.minY - 48
        var destination = CGPoint(x: rect.midX, y: y)
        canvas.mouseDown(with: try event(.leftMouseDown, world: handle.point, canvas: canvas, window: window))
        for step in 0..<6 {
            destination.x = rect.midX + CGFloat(step) * 2
            canvas.mouseDragged(with: try event(.leftMouseDragged, world: destination, canvas: canvas, window: window))
            try await Task.sleep(for: .milliseconds(3))
        }
        try await Task.sleep(for: .milliseconds(80))
        let current = try #require(canvas.connectionPath(for: edge.id))
        #expect(current != original)
        #expect(current.sampledPoints(stepsPerCurve: 100).contains { hypot($0.x - destination.x, $0.y - destination.y) < 0.001 },
                "Coalesced routing must reach the current guide while the gesture is held, without mouseUp or model publication")
        #expect(current.sampledPoints(stepsPerCurve: 100).allSatisfy { point in
            !canvas.cardBounds.values.contains { $0.insetBy(dx: 0.001, dy: 0.001).contains(point) }
        })
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53))
        canvas.keyDown(with: escape)
        #expect(canvas.connectionPath(for: edge.id) == original)
        try await Task.sleep(for: .milliseconds(80))
        #expect(canvas.connectionPath(for: edge.id) == original, "An old asynchronous drag must not overwrite the cancelled route")
    }

    @Test @MainActor func freeReleaseKeepsLastSafeCurveWithItsActualGuidesWhileReroutingIsPending() async throws {
        _ = NSApplication.shared
        let source = ClueCard(header: "Source", position: MapPoint(x: -450, y: -100), width: 220, height: 120)
        let target = ClueCard(header: "Target", position: MapPoint(x: 150, y: -100), width: 220, height: 120)
        let obstacle = ClueCard(header: "Obstacle", position: MapPoint(x: -50, y: -150), width: 160, height: 200)
        let edge = Connection(a: source.id, b: target.id, type: .free)
        var board = ClueBoard(name: "Free release handoff", cards: [source, target, obstacle], connections: [edge])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = offscreenWindow(surface)
        defer { window.close() }
        var guides: [MapPoint] = []
        func configure() {
            surface.apply(configuration(board, selected: nil, selectedConnection: edge.id,
                freeRoute: { _, points, _ in guides = points }))
        }
        configure()
        try await settleRoute(surface, id: edge.id)
        let canvas = surface.canvas
        let initial = try #require(canvas.connectionPath(for: edge.id))
        let handle = try #require(canvas.freeHandles(for: edge.id).first)
        let rect = try #require(canvas.cardBounds[obstacle.id])
        let direction: CGFloat = handle.point.y < rect.midY ? -1 : 1
        let safe = CGPoint(x: handle.point.x, y: handle.point.y + 24 * direction)
        canvas.mouseDown(with: try event(.leftMouseDown, world: handle.point, canvas: canvas, window: window))
        canvas.mouseDragged(with: try event(.leftMouseDragged, world: safe, canvas: canvas, window: window))
        let accepted = try #require(canvas.connectionPath(for: edge.id))
        #expect(accepted != initial)
        let destination = CGPoint(x: rect.midX, y: direction < 0 ? rect.maxY + 48 : rect.minY - 48)
        #expect(ObstacleRouter.freePreviewPath(path: initial, from: handle.point, to: destination,
            obstacles: Array(canvas.cardBounds.values), clearance: CGFloat(edge.appearance.width / 2)) == nil)
        canvas.mouseDragged(with: try event(.leftMouseDragged, world: destination, canvas: canvas, window: window))
        canvas.mouseUp(with: try event(.leftMouseUp, world: destination, canvas: canvas, window: window))
        #expect(canvas.connectionPath(for: edge.id) == accepted, "Do not flash a straight line while the latest safe route is pending")
        let heldControl = try #require(canvas.freeHandles(for: edge.id).first { $0.index == handle.index })
        #expect(hypot(heldControl.point.x - safe.x, heldControl.point.y - safe.y) < 0.001,
            "An interim released path must expose its actual guides, never a detached pending guide")
        board.connections[0].freeWaypoints = guides
        configure()
        #expect(canvas.connectionPath(for: edge.id) == accepted)
        try await settle(surface)
        let final = try #require(canvas.connectionPath(for: edge.id))
        let expected = try #require(ObstacleRouter.connectionPaths(connections: board.connections,
            nodes: canvas.cardBounds.map { RoutingNode(id: $0.key, rect: $0.value) })[edge.id])
        #expect(final == expected)
        #expect(final.sampledPoints(stepsPerCurve: 100).contains { hypot($0.x - destination.x, $0.y - destination.y) < 0.001 })
    }

    @Test @MainActor func freeReleaseUsesCanonicalRouteAlreadyCompletedDuringAPausedDrag() async throws {
        _ = NSApplication.shared
        let source = ClueCard(header: "Source", position: MapPoint(x: -450, y: -100), width: 220, height: 120)
        let target = ClueCard(header: "Target", position: MapPoint(x: 150, y: -100), width: 220, height: 120)
        let obstacle = ClueCard(header: "Obstacle", position: MapPoint(x: -50, y: -150), width: 160, height: 200)
        let edge = Connection(a: source.id, b: target.id, type: .free)
        var board = ClueBoard(name: "Paused Free drag", cards: [source, target, obstacle], connections: [edge])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = offscreenWindow(surface)
        defer { window.close() }
        var guides: [MapPoint] = []
        func configure() {
            surface.apply(configuration(board, selected: nil, selectedConnection: edge.id,
                freeRoute: { _, points, _ in guides = points }))
        }
        configure()
        try await settleRoute(surface, id: edge.id)
        let canvas = surface.canvas
        let handle = try #require(canvas.freeHandles(for: edge.id).first)
        let rect = try #require(canvas.cardBounds[obstacle.id])
        let destination = CGPoint(x: handle.point.x + 12, y: handle.point.y + (handle.point.y < rect.midY ? -32 : 32))
        canvas.mouseDown(with: try event(.leftMouseDown, world: handle.point, canvas: canvas, window: window))
        canvas.mouseDragged(with: try event(.leftMouseDragged, world: destination, canvas: canvas, window: window))
        let live = try #require(canvas.connectionPath(for: edge.id))
        board.connections[0].freeWaypoints = guides
        configure()
        try await settle(surface)
        let expected = try #require(ObstacleRouter.connectionPaths(connections: board.connections,
            nodes: canvas.cardBounds.map { RoutingNode(id: $0.key, rect: $0.value) })[edge.id])
        #expect(canvas.connectionPath(for: edge.id) == live, "Keep the live preview while the gesture is held")
        #expect(live != expected, "Exercise a preview that differs from the final canonical route")
        canvas.mouseUp(with: try event(.leftMouseUp, world: destination, canvas: canvas, window: window))
        #expect(canvas.connectionPath(for: edge.id) == expected, "Use the already-completed route without waiting for an unchanged model to trigger a new solve")
        #expect(guides == board.connections[0].freeWaypoints)
        configure()
        #expect(canvas.connectionPath(for: edge.id) == expected)
    }

    @Test @MainActor func freeDragRejectsPreviewAfterAnAsynchronousCardLayoutChange() async throws {
        _ = NSApplication.shared
        let source = ClueCard(header: "Source", position: MapPoint(x: -450, y: -100), width: 220, height: 120)
        let target = ClueCard(header: "Target", position: MapPoint(x: 150, y: -100), width: 220, height: 120)
        let obstacle = ClueCard(header: "Obstacle", position: MapPoint(x: -50, y: -150), width: 160, height: 200)
        let edge = Connection(a: source.id, b: target.id, type: .free)
        var board = ClueBoard(name: "Free layout change", cards: [source, target, obstacle], connections: [edge])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = offscreenWindow(surface)
        defer { window.close() }
        surface.apply(configuration(board, selected: nil, selectedConnection: edge.id))
        try await settleRoute(surface, id: edge.id)
        let canvas = surface.canvas
        let handle = try #require(canvas.freeHandles(for: edge.id).first)
        let rect = try #require(canvas.cardBounds[obstacle.id])
        let destination = CGPoint(x: handle.point.x, y: handle.point.y + (handle.point.y < rect.midY ? -24 : 24))
        canvas.mouseDown(with: try event(.leftMouseDown, world: handle.point, canvas: canvas, window: window))
        canvas.mouseDragged(with: try event(.leftMouseDragged, world: destination, canvas: canvas, window: window))
        #expect(canvas.connectionPath(for: edge.id) != nil)
        board.cards.append(ClueCard(header: "Imported while dragging",
            position: MapPoint(x: destination.x - 50, y: destination.y - 40), width: 100, height: 80))
        surface.apply(configuration(board, selected: nil, selectedConnection: edge.id))
        #expect(canvas.connectionPath(for: edge.id) == nil, "Old preview and cached path must both reject changed shell bounds")
        #expect(canvas.freeHandles(for: edge.id).isEmpty)
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53))
        canvas.keyDown(with: escape)
    }

    @Test @MainActor func nativeResizeUpdatesShellAndEscapeRestoresNaturalSizing() async throws {
        _ = NSApplication.shared
        let card = ClueCard(header: "Resizable", content: [ContentBlock(kind: .text, text: "A resizable card")],
                            position: MapPoint(x: -160, y: -100))
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 900, height: 650))
        let window = offscreenWindow(surface)
        defer { window.close() }
        var changes: [(Double, Double?, Bool)] = []
        surface.apply(configuration(ClueBoard(name: "Resize", cards: [card]), selected: card.id,
            resize: { _, width, height, final in changes.append((width, height, final)) }))
        try await settle(surface)
        let original = try #require(surface.canvas.cardBounds[card.id])
        let handle = try #require(surface.canvas.resizeHandles(for: card.id).first { $0.axis == .both })
        #expect(surface.canvas.hitTest(surface.worldToView(handle.point)) === surface.canvas)
        let destination = CGPoint(x: handle.point.x + 70, y: handle.point.y + 90)
        surface.canvas.mouseDown(with: try event(.leftMouseDown, world: handle.point, canvas: surface.canvas, window: window))
        surface.canvas.mouseDragged(with: try event(.leftMouseDragged, world: destination, canvas: surface.canvas, window: window))
        #expect(surface.canvas.cardBounds[card.id]?.width == original.width + 70)
        #expect(surface.canvas.cardBounds[card.id]?.height == original.height + 90)
        #expect(changes.last?.2 == false)
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        surface.canvas.keyDown(with: escape)
        try await settle(surface)
        #expect(surface.canvas.cardBounds[card.id] == original)
        #expect(changes.last?.0 == card.width && changes.last?.1 == nil && changes.last?.2 == true)
    }

    @Test @MainActor func expandedDetailsNeverChangeFreeRouteGeometry() async throws {
        _ = NSApplication.shared
        var source = ClueCard(header: "Source", content: [ContentBlock(kind: .text, text: "Source content")],
            details: [ContentBlock(kind: .text, text: String(repeating: "Expanded notes ", count: 25))],
            position: MapPoint(x: -160, y: -170))
        let target = ClueCard(header: "Target", position: MapPoint(x: -160, y: 280))
        let edge = Connection(a: source.id, b: target.id, type: .free)
        var board = ClueBoard(name: "Details overlay", cards: [source, target], connections: [edge])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 900, height: 800))
        let window = offscreenWindow(surface)
        defer { window.close() }
        surface.apply(configuration(board, selected: nil))
        try await settleRoute(surface, id: edge.id)
        let before = try #require(surface.canvas.connectionPath(for: edge.id))
        let shell = surface.canvas.cardBounds[source.id]
        source.isDetailsExpanded = true; board.cards[0] = source
        surface.apply(configuration(board, selected: nil))
        try await settle(surface)
        #expect(surface.canvas.detailsBounds[source.id] != nil)
        #expect(surface.canvas.cardBounds[source.id] == shell)
        #expect(surface.canvas.connectionPath(for: edge.id) == before)
    }

    @Test @MainActor func everyAnchoredShapeHasADraggableNativeControl() async throws {
        _ = NSApplication.shared
        for style in ConnectionStyle.allCases {
            let source = ClueCard(header: "Source", position: MapPoint(x: -450, y: -100))
            let target = ClueCard(header: "Target", position: MapPoint(x: 150, y: -100))
            let edge = Connection(a: source.id, b: target.id, style: style, aPort: .right, bPort: .left)
            let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
            let window = offscreenWindow(surface)
            defer { window.close() }
            var guides: [MapPoint] = []
            var finished = false
            surface.apply(configuration(ClueBoard(name: "Shapes", cards: [source, target], connections: [edge]),
                selected: nil, selectedConnection: edge.id,
                route: { _, points, final in guides = points; finished = final }))
            try await settleRoute(surface, id: edge.id)
            let handle = try #require(surface.canvas.connectionHandles(for: edge.id).first)
            #expect(surface.canvas.hitTest(surface.worldToView(handle.point)) === surface.canvas)
            let destination = CGPoint(x: handle.point.x, y: handle.point.y + 100)
            surface.canvas.mouseDown(with: try event(.leftMouseDown, world: handle.point, canvas: surface.canvas, window: window))
            surface.canvas.mouseDragged(with: try event(.leftMouseDragged, world: destination, canvas: surface.canvas, window: window))
            surface.canvas.mouseUp(with: try event(.leftMouseUp, world: destination, canvas: surface.canvas, window: window))
            #expect(!guides.isEmpty && finished)
        }
    }

    @Test @MainActor func freeCurveDragCreatesAnExactManualGuide() async throws {
        _ = NSApplication.shared
        let source = ClueCard(header: "Source", position: MapPoint(x: -450, y: -100))
        let target = ClueCard(header: "Target", position: MapPoint(x: 150, y: -100))
        let obstacle = ClueCard(header: "Obstacle", position: MapPoint(x: -50, y: -100), width: 160)
        let edge = Connection(a: source.id, b: target.id, type: .free)
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = offscreenWindow(surface)
        defer { window.close() }
        var guides: [MapPoint] = []
        var finished = false
        var anchoredCallback = false
        surface.apply(configuration(ClueBoard(name: "Free handle", cards: [source, target, obstacle], connections: [edge]),
            selected: nil, selectedConnection: edge.id, route: { _, _, _ in anchoredCallback = true },
            freeRoute: { _, points, final in guides = points; finished = final }))
        try await settleRoute(surface, id: edge.id)
        let handle = try #require(surface.canvas.freeHandles(for: edge.id).first)
        let destination = CGPoint(x: handle.point.x + 35, y: handle.point.y - 60)
        surface.canvas.mouseDown(with: try event(.leftMouseDown, world: handle.point, canvas: surface.canvas, window: window))
        surface.canvas.mouseDragged(with: try event(.leftMouseDragged, world: destination, canvas: surface.canvas, window: window))
        surface.canvas.mouseUp(with: try event(.leftMouseUp, world: destination, canvas: surface.canvas, window: window))
        #expect(guides.contains { abs($0.x - destination.x) < 0.001 && abs($0.y - destination.y) < 0.001 })
        #expect(finished && !anchoredCallback)
    }

    @Test @MainActor func singleClickSelectsDoubleClickEditsAndHeaderDragDoesNot() async throws {
        _ = NSApplication.shared
        let card = ClueCard(header: "Click or drag", content: [ContentBlock(kind: .text, text: "Click this card to edit")],
                            position: MapPoint(x: -160, y: -100))
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 900, height: 650))
        let window = offscreenWindow(surface)
        defer { window.close() }
        var edits = 0
        surface.apply(configuration(ClueBoard(name: "Card clicks", cards: [card]), selected: card.id, edit: { _ in edits += 1 }))
        try await settle(surface)
        let shell = try #require(surface.canvas.cardBounds[card.id])
        let body = CGPoint(x: shell.midX, y: shell.maxY - 15)
        let hit = try #require(surface.canvas.hitTest(surface.worldToView(body)))
        hit.mouseDown(with: try event(.leftMouseDown, world: body, canvas: surface.canvas, window: window))
        hit.mouseUp(with: try event(.leftMouseUp, world: body, canvas: surface.canvas, window: window))
        #expect(edits == 0)
        hit.mouseDown(with: try event(.leftMouseDown, world: body, canvas: surface.canvas, window: window, clicks: 2))
        hit.mouseUp(with: try event(.leftMouseUp, world: body, canvas: surface.canvas, window: window, clicks: 2))
        #expect(edits == 1)
        let header = CGPoint(x: shell.minX + 90, y: shell.minY + 22)
        let drag = try #require(surface.canvas.hitTest(surface.worldToView(header)))
        let end = CGPoint(x: header.x + 20, y: header.y + 20)
        drag.mouseDown(with: try event(.leftMouseDown, world: header, canvas: surface.canvas, window: window))
        drag.mouseDragged(with: try event(.leftMouseDragged, world: end, canvas: surface.canvas, window: window))
        drag.mouseUp(with: try event(.leftMouseUp, world: end, canvas: surface.canvas, window: window))
        #expect(edits == 1)
    }
    @Test @MainActor func imageOnlyCardsOmitEmptySectionsAndCanGainTitleAndDetails() async throws {
        _ = NSApplication.shared
        var card = ClueCard(header: "", content: [ContentBlock(kind: .image, assetID: "missing.png")],
                            position: MapPoint(x: -160, y: -100))
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 900, height: 650))
        let window = offscreenWindow(surface)
        defer { window.close() }
        var board = ClueBoard(name: "Optional sections", cards: [card])
        surface.apply(configuration(board, selected: card.id))
        try await settle(surface)
        let imageShell = try #require(surface.canvas.cardBounds[card.id])
        #expect(imageShell.height <= MapTheme.imageHeight + 13)
        #expect(surface.canvas.detailsBounds[card.id] == nil)

        card.header = "Evidence"
        board.cards = [card]
        surface.apply(configuration(board, selected: card.id))
        try await settle(surface)
        let titledShell = try #require(surface.canvas.cardBounds[card.id])
        #expect(titledShell.height > imageShell.height + 40)

        card.details = [ContentBlock(kind: .text, text: "Supporting source")]
        board.cards = [card]
        surface.apply(configuration(board, selected: card.id))
        try await settle(surface)
        let shellWithDisclosure = try #require(surface.canvas.cardBounds[card.id])
        #expect(shellWithDisclosure.height > titledShell.height + 30)
        let anchor = try #require(surface.canvas.portPoint(for: card.id, port: .right))
        card.isDetailsExpanded = true
        board.cards = [card]
        surface.apply(configuration(board, selected: card.id))
        try await settle(surface)
        #expect(surface.canvas.detailsBounds[card.id] != nil)
        #expect(surface.canvas.cardBounds[card.id] == shellWithDisclosure)
        #expect(surface.canvas.portPoint(for: card.id, port: .right) == anchor)

        card.header = ""
        card.content = []
        card.details = []
        board.cards = [card]
        surface.apply(configuration(board, selected: card.id))
        try await settle(surface)
        #expect(surface.canvas.detailsBounds[card.id] == nil)
        #expect(surface.canvas.cardBounds[card.id]?.height == ClueCardGeometry.minimumShellHeight)
    }

    @Test @MainActor func expandedDetailsLeaveEveryNativeShellAnchorUnchanged() async throws {
        _ = NSApplication.shared
        var card = ClueCard(header: "Stable anchors",
            content: [ContentBlock(kind: .text, text: "Always visible content")],
            details: [ContentBlock(kind: .text, text: "A separate detail panel")],
            position: MapPoint(x: -160, y: -100))
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 900, height: 650))
        let window = offscreenWindow(surface)
        defer { window.close() }
        var board = ClueBoard(name: "Anchors", cards: [card])
        surface.apply(configuration(board, selected: card.id))
        try await settle(surface)
        let shell = try #require(surface.canvas.cardBounds[card.id])
        let points = try ConnectionPort.allCases.map { try #require(surface.canvas.portPoint(for: card.id, port: $0)) }
        #expect(surface.canvas.detailsBounds[card.id] == nil)

        card.isDetailsExpanded = true; board.cards = [card]
        surface.apply(configuration(board, selected: card.id))
        try await settle(surface)
        #expect(surface.canvas.cardBounds[card.id] == shell)
        let details = try #require(surface.canvas.detailsBounds[card.id])
        #expect(details.minY == shell.maxY + ClueCardGeometry.detailsGap)
        #expect(details.width == shell.width)
        #expect(surface.canvas.fullCardBounds[card.id] == shell.union(details))
        #expect(ConnectionPort.allCases.map { surface.canvas.portPoint(for: card.id, port: $0) } == points.map(Optional.some))

        card.details.append(ContentBlock(kind: .text, text: String(repeating: "More detail content. ", count: 40)))
        board.cards = [card]
        surface.apply(configuration(board, selected: card.id))
        try await settle(surface)
        #expect(surface.canvas.detailsBounds[card.id]!.height > details.height)
        #expect(surface.canvas.cardBounds[card.id] == shell)
        #expect(ConnectionPort.allCases.map { surface.canvas.portPoint(for: card.id, port: $0) } == points.map(Optional.some))

        card.isDetailsExpanded = false; board.cards = [card]
        surface.apply(configuration(board, selected: card.id))
        try await settle(surface)
        #expect(surface.canvas.detailsBounds[card.id] == nil)
        #expect(surface.canvas.fullCardBounds[card.id] == shell)
        #expect(surface.canvas.cardBounds[card.id] == shell)
    }

    @Test @MainActor func nativeConnectionGestureRequiresBothChosenDots() async throws {
        _ = NSApplication.shared
        let source = ClueCard(header: "Source", position: MapPoint(x: -350, y: -180))
        let target = ClueCard(header: "Target", position: MapPoint(x: 130, y: -120))
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = offscreenWindow(surface)
        defer { window.close() }
        var chosen: (UUID, ConnectionPort, UUID, ConnectionPort)?
        let board = ClueBoard(name: "Gestures", cards: [source, target])
        surface.apply(configuration(board, selected: source.id, connect: { chosen = ($0, $1, $2, $3) }))
        try await settle(surface)
        let canvas = surface.canvas
        let start = try #require(canvas.portPoint(for: source.id, port: .right))
        let end = try #require(canvas.portPoint(for: target.id, port: .left))
        let targetRect = try #require(canvas.cardBounds[target.id])
        let body = CGPoint(x: targetRect.midX, y: targetRect.midY)
        #expect(canvas.hitTest(canvas.worldToView(start)) === canvas, "The dot must receive clicks even on the filled card edge")
        canvas.mouseDown(with: try event(.leftMouseDown, world: start, canvas: canvas, window: window))
        canvas.mouseDragged(with: try event(.leftMouseDragged, world: body, canvas: canvas, window: window))
        canvas.mouseUp(with: try event(.leftMouseUp, world: body, canvas: canvas, window: window))
        #expect(chosen == nil, "Dropping on a container body cannot invent a target port")
        canvas.mouseDown(with: try event(.leftMouseDown, world: end, canvas: canvas, window: window))
        canvas.mouseUp(with: try event(.leftMouseUp, world: end, canvas: canvas, window: window))
        #expect(chosen == nil, "An invalid release must not leave a connection waiting for a later click")
        let sourceRect = try #require(canvas.cardBounds[source.id])
        canvas.mouseMoved(with: try event(.mouseMoved, world: CGPoint(x: sourceRect.midX, y: sourceRect.midY), canvas: canvas, window: window))
        canvas.mouseDown(with: try event(.leftMouseDown, world: start, canvas: canvas, window: window))
        canvas.mouseDragged(with: try event(.leftMouseDragged, world: end, canvas: canvas, window: window))
        canvas.mouseUp(with: try event(.leftMouseUp, world: end, canvas: canvas, window: window))
        #expect(chosen?.0 == source.id)
        #expect(chosen?.1 == .right)
        #expect(chosen?.2 == target.id)
        #expect(chosen?.3 == .left)

        chosen = nil
        let bottom = try #require(canvas.portPoint(for: target.id, port: .bottom))
        canvas.mouseDown(with: try event(.leftMouseDown, world: start, canvas: canvas, window: window))
        canvas.mouseDragged(with: try event(.leftMouseDragged, world: bottom, canvas: canvas, window: window))
        canvas.mouseUp(with: try event(.leftMouseUp, world: bottom, canvas: canvas, window: window))
        #expect(chosen?.1 == .right)
        #expect(chosen?.3 == .bottom, "Dragging to bottom preserves that explicit target choice")
    }

    @Test @MainActor func freeGestureAcceptsTargetBodyWithoutInventingFixedPorts() async throws {
        _ = NSApplication.shared
        let source = ClueCard(header: "Source", position: MapPoint(x: -350, y: -180))
        let target = ClueCard(header: "Target", position: MapPoint(x: 130, y: -120))
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = offscreenWindow(surface)
        defer { window.close() }
        var freePair: (UUID, UUID)?
        var usedFixedCallback = false
        let board = ClueBoard(name: "Free gesture", cards: [source, target])
        surface.apply(configuration(board, selected: source.id, connect: { _, _, _, _ in usedFixedCallback = true },
                                    free: { freePair = ($0, $1) }, type: .free))
        try await settle(surface)
        let canvas = surface.canvas
        let start = try #require(canvas.portPoint(for: source.id, port: .bottom))
        let rect = try #require(canvas.cardBounds[target.id])
        let body = CGPoint(x: rect.midX, y: rect.midY)
        canvas.mouseDown(with: try event(.leftMouseDown, world: start, canvas: canvas, window: window))
        canvas.mouseDragged(with: try event(.leftMouseDragged, world: body, canvas: canvas, window: window))
        canvas.mouseUp(with: try event(.leftMouseUp, world: body, canvas: canvas, window: window))
        #expect(freePair?.0 == source.id && freePair?.1 == target.id)
        #expect(!usedFixedCallback)
    }

    @Test @MainActor func appearanceOnlyEditKeepsTheReadyCurvedRoute() async throws {
        _ = NSApplication.shared
        let a = ClueCard(header: "A", position: MapPoint(x: -350, y: -100))
        let b = ClueCard(header: "B", position: MapPoint(x: 130, y: -100))
        var edge = Connection(a: a.id, b: b.id, type: .free)
        var board = ClueBoard(name: "Paint", cards: [a, b], connections: [edge])
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let window = offscreenWindow(surface)
        defer { window.close() }
        surface.apply(configuration(board, selected: nil))
        try await settle(surface)
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while surface.canvas.connectionPath(for: edge.id) == nil && ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(15))
            surface.layoutSubtreeIfNeeded()
        }
        let path = try #require(surface.canvas.connectionPath(for: edge.id))
        edge.appearance = ConnectionAppearance(width: 6, color: ConnectionColor(red: 0.2, green: 0.4, blue: 0.8),
                                              opacity: 0.4, pattern: .dotted)
        board.connections = [edge]
        surface.apply(configuration(board, selected: nil))
        #expect(surface.canvas.connectionPath(for: edge.id) == path,
                "Paint-only changes must keep ready geometry without awaiting a new route search")
    }

    @MainActor private func configuration(_ board: ClueBoard, selected: UUID?, selectedConnection: UUID? = nil,
        connect: @escaping (UUID, ConnectionPort, UUID, ConnectionPort) -> Void = { _, _, _, _ in },
        free: @escaping (UUID, UUID) -> Void = { _, _ in }, type: ConnectionType = .anchored,
        resize: @escaping (UUID, Double, Double?, Bool) -> Void = { _, _, _, _ in },
        route: @escaping (UUID, [MapPoint], Bool) -> Void = { _, _, _ in },
        freeRoute: @escaping (UUID, [MapPoint], Bool) -> Void = { _, _, _ in },
        edit: @escaping (UUID) -> Void = { _ in }) -> MapCanvasView {
        let assets = AssetRepository(directoryURL: FileManager.default.temporaryDirectory)
        return MapCanvasView(board: board, selectedCardID: selected, selectedConnectionID: selectedConnection,
            actions: CanvasActions(selectCard: { _ in }, selectConnection: { _ in }, moveCard: { _, _, _ in },
                connect: connect, editCard: edit, toggleDetails: { _ in }, deleteSelection: {},
                paste: { _ in }, dropFiles: { _, _, _ in }, viewportChanged: { _ in }, visibleCenterChanged: { _ in }, newCard: { _ in },
                connectFreely: free, routeChanged: route, freeRouteChanged: freeRoute, resizeCard: resize),
            cardContent: { card, selected in
                AnyView(ClueCardView(card: card, selected: selected, assets: assets, edit: {},
                    toggleDetails: {}, openLink: { _ in }, openImage: { _ in }))
            }, newConnectionType: type, editTrigger: .doubleClick)
    }

    @MainActor private func offscreenWindow(_ surface: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: surface.frame.width, height: surface.frame.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = surface
        return window
    }

    @MainActor private func settle(_ surface: NSView) async throws {
        surface.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        surface.layoutSubtreeIfNeeded()
    }

    @MainActor private func settleRoute(_ surface: ClueCanvasScrollView, id: UUID) async throws {
        try await settle(surface)
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while surface.canvas.connectionPath(for: id) == nil && ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(15))
            surface.layoutSubtreeIfNeeded()
        }
    }

    @MainActor private func settleCanonicalRoute(_ surface: ClueCanvasScrollView, id: UUID, expected: ConnectionPath) async throws {
        surface.layoutSubtreeIfNeeded()
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        // A released Free preview remains visible while the detached solver
        // runs. Wait for both its canonical cache and rendered handoff rather
        // than treating a non-nil preview or an 80 ms sleep as route readiness.
        while (surface.canvas.routedLines[id] != expected.points || surface.canvas.connectionPath(for: id) != expected),
              ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(15))
            surface.layoutSubtreeIfNeeded()
        }
    }

    @MainActor private func event(_ type: NSEvent.EventType, world: CGPoint,
        canvas: ClueCanvasDocumentView, window: NSWindow, clicks: Int = 1) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: canvas.convert(canvas.worldToView(world), to: nil),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
    }
}
