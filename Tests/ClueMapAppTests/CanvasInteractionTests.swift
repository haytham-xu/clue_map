import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct CanvasInteractionTests {
    @Test(arguments: [nil, 120.0])
    func widthOnlyResizeNeverCapturesNaturalContentHeight(height: Double?) async throws {
        let card = ClueCard(header: "Title", content: [ContentBlock(kind: .text, text: String(repeating: "Complete content ", count: 100))],
            position: MapPoint(x: -200, y: -150), width: 240, height: height, automaticallySizesWidth: false)
        let board = ClueBoard(name: "Width only", cards: [card])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var savedHeights: [Double?] = []
        surface.apply(configuration(board, selected: [card.id], resize: { _, _, height, _ in savedHeights.append(height) }))
        try await settle(surface)
        let canvas = surface.canvas
        let handle = try #require(canvas.resizeHandles(for: card.id).first { $0.axis == .width })
        let end = CGPoint(x: handle.point.x + 80, y: handle.point.y)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: handle.point, surface: surface, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        #expect(!savedHeights.isEmpty && savedHeights.allSatisfy { $0 == height })
        #expect(canvas.board?.cards.first?.height == height)
    }

    @Test func repeatedFocusRequestsCenterTheSameCardAfterPanning() async throws {
        let card = ClueCard(header: "Found", position: MapPoint(x: 500, y: -200), width: 200, height: 46)
        let surface = surface(); let window = window(surface); defer { window.close() }
        var config = configuration(ClueBoard(name: "Search", cards: [card]))
        config.requestedFocusCardID = card.id
        config.requestedFocusRevision = 1
        surface.apply(config); try await settle(surface)
        let center = surface.visibleWorldCenter
        surface.focus(center: MapPoint(x: -500, y: 800))
        config.requestedFocusRevision = 2
        surface.apply(config); try await settle(surface)
        #expect(surface.visibleWorldCenter == center)
    }

    @Test func narrowCardGhostCannotCreateTwiceBeforeTheCanvasReceivesItsNewBoard() async throws {
        let parent = ClueCard(header: "Parent", position: MapPoint(x: 337.76767482649745, y: -36.28515625),
            width: 142.13137367083075, height: 46, automaticallySizesWidth: false)
        let neighbor = ClueCard(header: "Neighbor", position: MapPoint(x: 135.1772961963884, y: -36.28515625),
            width: parent.width, height: 46, automaticallySizesWidth: false)
        var board = ClueBoard(name: "Narrow cards", cards: [neighbor, parent])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var creations = 0
        let create: (UUID, MapPoint, CGSize) -> Void = { id, position, size in
            creations += 1
            let child = ClueCard(header: "", position: position, width: size.width, height: size.height, automaticallySizesWidth: false)
            board.cards.append(child)
            board.connections.append(Connection(a: id, b: child.id, type: .free))
        }
        surface.apply(configuration(board, create: create)); try await settle(surface)
        let canvas = surface.canvas
        canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: parent.position.x + parent.width / 2, y: -15),
            surface: surface, window: window))
        let ghost = try #require(canvas.linkedCardGhostRects(for: parent.id).first { $0.side == .bottom }?.rectangle)
        let point = CGPoint(x: ghost.midX, y: ghost.midY)
        for _ in 0..<2 {
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window))
        }
        #expect(creations == 1 && board.connections.count == 1)
        surface.apply(configuration(board, create: create)); try await settle(surface)
        #expect(canvas.linkedCardGhostRects(for: parent.id).allSatisfy { !$0.rectangle.intersects(ghost) })
        let sibling = try #require(canvas.linkedCardGhostRects(for: parent.id).first { $0.side == .bottom }?.rectangle)
        let nextPoint = CGPoint(x: sibling.midX, y: sibling.midY)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: nextPoint, surface: surface, window: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: nextPoint, surface: surface, window: window))
        #expect(creations == 2 && board.connections.count == 2)
    }

    @Test func multiSelectionDrawsOnlyTheAggregateOutlineWithoutPerElementHighlights() async throws {
        let first = ClueCard(header: "First", position: MapPoint(x: -300, y: -100), width: 140, height: 46, automaticallySizesWidth: false)
        let second = ClueCard(header: "Second", position: MapPoint(x: 0, y: 100), width: 140, height: 46, automaticallySizesWidth: false)
        let frame = ClueFrame(position: MapPoint(x: 200, y: -200), width: 180, height: 120, fillColor: .accent)
        let board = ClueBoard(name: "One selection", cards: [first, second], frames: [frame])
        let surface = surface(); let window = window(surface); defer { window.close() }
        surface.apply(configuration(board)); try await settle(surface)
        let points = [CGPoint(x: -160, y: -77), CGPoint(x: 70, y: 100), CGPoint(x: 200, y: -140)]
        let before = try points.map { try pixels(surface.canvas, at: surface.worldToView($0)) }
        surface.apply(configuration(board, selected: [first.id, second.id, frame.id])); try await settle(surface)
        #expect(surface.canvas.selectionOutlineBounds == CGRect(x: -300, y: -200, width: 680, height: 346))
        for (index, point) in points.enumerated() {
            #expect(try pixels(surface.canvas, at: surface.worldToView(point)) == before[index])
        }
        surface.apply(configuration(board, selected: [first.id])); try await settle(surface)
        #expect(surface.canvas.selectionOutlineBounds == nil)
        #expect(try pixels(surface.canvas, at: surface.worldToView(points[0])) != before[0])
    }

    @Test func doubleClickEmptySpaceCreatesOnlyOnReleaseWithoutDraggingOrShift() async throws {
        let card = ClueCard(header: "Existing", position: MapPoint(x: -80, y: -80), width: 160, height: 100, automaticallySizesWidth: false)
        let board = ClueBoard(name: "Double-click", cards: [card])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var created: [MapPoint] = []
        surface.apply(configuration(board, resource: { created.append($0) }))
        try await settle(surface)
        let point = CGPoint(x: -400, y: 250)
        for clicks in [1, 2] {
            surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window, clicks: clicks))
            #expect(created.isEmpty)
            surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window, clicks: clicks))
        }
        #expect(created == [MapPoint(x: point.x, y: point.y)])
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window, clicks: 2))
        let end = CGPoint(x: point.x + 30, y: point.y + 20)
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window, clicks: 2))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window, clicks: 2))
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window, clicks: 2, flags: .shift))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window, clicks: 2, flags: .shift))
        #expect(created.count == 1)
    }

    @Test func draggingSnapsCardShellAndGroupPeersWithAVisibleTemporaryGuide() async throws {
        let target = ClueCard(header: "Align to this", position: MapPoint(x: -280, y: -240), width: 160, height: 100, automaticallySizesWidth: false)
        let card = ClueCard(header: "Moving", position: MapPoint(x: -80, y: 120), width: 160, height: 100, automaticallySizesWidth: false)
        let frame = ClueFrame(position: MapPoint(x: 120, y: 200), width: 160, height: 100)
        let board = ClueBoard(name: "Alignment", cards: [target, card], frames: [frame], groups: [ClueGroup(memberIDs: [card.id, frame.id])])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var moves: [([UUID: MapPoint], Bool)] = []
        surface.apply(configuration(board, move: { moves.append(($0, $1)) }))
        try await settle(surface)
        let start = CGPoint(x: -50, y: 135), end = CGPoint(x: -246, y: 165)
        let sample = surface.worldToView(CGPoint(x: -280, y: 0))
        let before = try pixels(surface.canvas, at: sample)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        #expect(surface.canvas.cardBounds[card.id]?.origin == CGPoint(x: -280, y: 150))
        #expect(surface.canvas.frameBounds[frame.id]?.origin == CGPoint(x: -80, y: 230))
        #expect(surface.canvas.cardBounds[target.id]?.origin == CGPoint(x: -280, y: -240))
        #expect(surface.canvas.alignmentGuides.count == 1)
        #expect(try pixels(surface.canvas, at: sample) != before)
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        #expect(surface.canvas.alignmentGuides.isEmpty && moves.filter { $0.1 }.count == 1)
        #expect(try pixels(surface.canvas, at: sample) == before)
    }

    @Test func resizingSnapsDraggedEdgeShowsGuideAndOptionBypassesIt() async throws {
        let target = ClueCard(header: "Target", position: MapPoint(x: 100, y: -220), width: 160, height: 100, automaticallySizesWidth: false)
        let card = ClueCard(header: "Resize", position: MapPoint(x: -220, y: 120), width: 160, height: 100, automaticallySizesWidth: false)
        let board = ClueBoard(name: "Resize alignment", cards: [target, card])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var resizes: [(Double, Bool)] = []
        surface.apply(configuration(board, selected: [card.id], resize: { _, width, _, final in resizes.append((width, final)) }))
        try await settle(surface)
        let canvas = surface.canvas
        let start = try #require(canvas.resizeHandles(for: card.id).first { $0.axis == .width }?.point)
        let end = CGPoint(x: start.x + 156, y: start.y)
        let sample = surface.worldToView(CGPoint(x: 100, y: 0))
        let before = try pixels(canvas, at: sample)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        #expect(canvas.cardBounds[card.id]?.width == 320 && canvas.cardBounds[card.id]?.origin == CGPoint(x: -220, y: 120))
        let during = try pixels(canvas, at: sample)
        #expect(canvas.alignmentGuides.count == 1 && during != before)
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        #expect(canvas.alignmentGuides.isEmpty && resizes.filter { $0.1 }.count == 1)
        #expect(try pixels(canvas, at: sample) == before)
        surface.apply(configuration(board, selected: [card.id])); try await settle(surface)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window, flags: .option))
        #expect(canvas.cardBounds[card.id]?.width == 316 && canvas.alignmentGuides.isEmpty)
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window, flags: .option))
    }

    @Test func canvasCopyShortcutLeavesNativeInlineTextCopyAvailable() async throws {
        let card = ClueCard(header: "Copy", position: MapPoint(x: -160, y: -60), width: 160, height: 100, automaticallySizesWidth: false)
        let surface = surface(); let window = window(surface); defer { window.close() }
        var copies = 0
        surface.apply(configuration(ClueBoard(name: "Clipboard", cards: [card]), selected: [card.id], copy: { copies += 1 }))
        try await settle(surface)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
        window.makeFirstResponder(surface.canvas)
        #expect(surface.canvas.performKeyEquivalent(with: event) && copies == 1)
        let textView = NSTextView(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        surface.canvas.addSubview(textView); window.makeFirstResponder(textView)
        _ = surface.canvas.performKeyEquivalent(with: event)
        #expect(copies == 1)
    }
    @Test func marqueeMovesSelectedCardsAsOneAbsoluteGesture() async throws {
        let first = ClueCard(header: "First", position: MapPoint(x: -350, y: -150), width: 160, height: 100, automaticallySizesWidth: false)
        let second = ClueCard(header: "Second", position: MapPoint(x: -150, y: -120), width: 160, height: 100, automaticallySizesWidth: false)
        let third = ClueCard(header: "Outside", position: MapPoint(x: 220, y: -120), width: 160, height: 100, automaticallySizesWidth: false)
        let board = ClueBoard(name: "Selection", cards: [first, second, third])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var selected: Set<UUID> = []
        var moves: [([UUID: MapPoint], Bool)] = []
        surface.apply(configuration(board, selection: { selected = $0 }, move: { moves.append(($0, $1)) }))
        try await settle(surface)
        let canvas = surface.canvas
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: -400, y: -200), surface: surface, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 30, y: 10), surface: surface, window: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 30, y: 10), surface: surface, window: window))
        #expect(selected == [first.id, second.id])
        let origin = CGPoint(x: -320, y: -135), destination = CGPoint(x: -270, y: -95)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: origin, surface: surface, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: destination, surface: surface, window: window))
        #expect(canvas.cardBounds[first.id]?.origin == CGPoint(x: -300, y: -110))
        #expect(canvas.cardBounds[second.id]?.origin == CGPoint(x: -100, y: -80))
        #expect(canvas.cardBounds[third.id]?.origin == CGPoint(x: 220, y: -120))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: destination, surface: surface, window: window))
        #expect(moves.filter { $0.1 }.count == 1)
        #expect(Set(try #require(moves.last).0.keys) == selected)
    }

    @Test func groupedCardMovesItsFrameAndEscapeRestoresBoth() async throws {
        let card = ClueCard(header: "Grouped", position: MapPoint(x: -160, y: -60), width: 180, height: 100, automaticallySizesWidth: false)
        let frame = ClueFrame(title: "Group boundary", position: MapPoint(x: -250, y: -150), width: 360, height: 280)
        let group = ClueGroup(memberIDs: [card.id, frame.id])
        let board = ClueBoard(name: "Group", cards: [card], frames: [frame], groups: [group])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var changes: [([UUID: MapPoint], Bool)] = []
        surface.apply(configuration(board, move: { changes.append(($0, $1)) }))
        try await settle(surface)
        let start = CGPoint(x: -130, y: -45), end = CGPoint(x: -80, y: -10)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
        #expect(surface.canvas.selectedElementIDs == [card.id, frame.id])
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        #expect(surface.canvas.frameBounds[frame.id]?.origin == CGPoint(x: -200, y: -115))
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53))
        surface.canvas.keyDown(with: escape)
        #expect(surface.canvas.cardBounds[card.id]?.origin == CGPoint(x: -160, y: -60))
        #expect(surface.canvas.frameBounds[frame.id]?.origin == CGPoint(x: -250, y: -150))
        #expect(changes.last?.1 == true && Set(changes.last?.0.keys.map { $0 } ?? []) == [card.id, frame.id])
        let menu = surface.canvas.contextMenu(cardID: card.id)
        #expect(menu.items.contains { $0.title == "Group" } && menu.items.contains { $0.title == "Ungroup" })
        #expect(menu.items.contains { $0.title == "Bring to Front" } && menu.items.contains { $0.title == "Send Backward" })
    }

    @Test(arguments: ConnectionPort.allCases)
    func hoverRevealsPortsAndGhostClickCarriesParentShellSize(side: ConnectionPort) async throws {
        let card = ClueCard(header: "Parent", position: MapPoint(x: -260, y: -60), width: 220, height: 120, automaticallySizesWidth: false)
        let surface = surface(); let window = window(surface); defer { window.close() }
        var creation: (UUID, MapPoint, CGSize)?
        var connection: (UUID, ConnectionPort, UUID, ConnectionPort)?
        let target = ClueCard(header: "Target", position: MapPoint(x: 300, y: -60), width: 180, height: 120, automaticallySizesWidth: false)
        surface.apply(configuration(ClueBoard(name: "Hover", cards: [card, target]),
            connect: { connection = ($0, $1, $2, $3) }, create: { creation = ($0, $1, $2) }))
        try await settle(surface)
        let canvas = surface.canvas
        canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: -150, y: -30), surface: surface, window: window))
        #expect(canvas.hoveredNodeID == card.id && canvas.selectedElementIDs.isEmpty)
        let ghosts = canvas.linkedCardGhostRects(for: card.id)
        #expect(Set(ghosts.map(\.side)) == Set(ConnectionPort.allCases))
        let ghost = try #require(ghosts.first { $0.side == side }?.rectangle)
        #expect(ghost.size == canvas.cardBounds[card.id]?.size)
        // Traversing the bridge retains the original ghost without selection.
        let shell = try #require(canvas.cardBounds[card.id])
        canvas.mouseMoved(with: try mouse(.mouseMoved,
            at: CGPoint(x: (shell.midX + ghost.midX) / 2, y: (shell.midY + ghost.midY) / 2),
            surface: surface, window: window))
        #expect(canvas.hoveredNodeID == card.id)
        let ghostPoint = CGPoint(x: ghost.midX, y: ghost.midY)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: ghostPoint, surface: surface, window: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: ghostPoint, surface: surface, window: window))
        #expect(creation?.0 == card.id && creation?.1 == MapPoint(x: ghost.minX, y: ghost.minY) && creation?.2 == ghost.size)
        canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: -150, y: -30), surface: surface, window: window))
        let start = try #require(canvas.portPoint(for: card.id, port: .right))
        let end = try #require(canvas.portPoint(for: target.id, port: .left))
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        #expect(connection?.0 == card.id && connection?.1 == .right && connection?.2 == target.id && connection?.3 == .left)
    }

    @Test(arguments: [ConnectionType.free, .anchored])
    func unfinishedConnectionDisappearsOnRelease(type: ConnectionType) async throws {
        let source = ClueCard(header: "Source", position: MapPoint(x: -260, y: -60), width: 220, height: 120, automaticallySizesWidth: false)
        let target = ClueCard(header: "Target", position: MapPoint(x: 300, y: -60), width: 180, height: 120, automaticallySizesWidth: false)
        let surface = surface(); let window = window(surface); defer { window.close() }
        var connections = 0
        surface.apply(configuration(ClueBoard(name: "Connection release", cards: [source, target]),
            connect: { _, _, _, _ in connections += 1 }, connectFreely: { _, _ in connections += 1 }, type: type))
        try await settle(surface)
        let canvas = surface.canvas
        let sourceBody = CGPoint(x: -150, y: -30)
        canvas.mouseMoved(with: try mouse(.mouseMoved, at: sourceBody, surface: surface, window: window))
        let start = try #require(canvas.portPoint(for: source.id, port: .right))
        let empty = CGPoint(x: 220, y: 200)
        let sample = surface.worldToView(CGPoint(x: (start.x + empty.x) / 2, y: (start.y + empty.y) / 2))
        let before = try pixels(canvas, at: sample)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: empty, surface: surface, window: window))
        #expect(try pixels(canvas, at: sample) != before)
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: empty, surface: surface, window: window))
        #expect(try pixels(canvas, at: sample) == before, "The preview must disappear without another click")
        #expect(connections == 0)

        var invalidDrops = [start, sourceBody]
        if type == .anchored { invalidDrops.append(CGPoint(x: 390, y: -30)) }
        for end in invalidDrops {
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        }
        #expect(connections == 0)

        let end = try #require(canvas.portPoint(for: target.id, port: .left))
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, surface: surface, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        #expect(connections == 1, "A new valid gesture must still connect exactly once")
    }

    @Test func editingTriggerWaitsForReleaseAndNeverEditsDuringDrag() async throws {
        let card = ClueCard(header: "Click policy", position: MapPoint(x: -160, y: -60), width: 220, height: 100, automaticallySizesWidth: false)
        let board = ClueBoard(name: "Triggers", cards: [card])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var edits = 0
        let point = CGPoint(x: -130, y: -45)
        surface.apply(configuration(board, trigger: .singleClick, edit: { _ in edits += 1 }))
        try await settle(surface)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window))
        #expect(edits == 0)
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window))
        #expect(edits == 1)
        surface.apply(configuration(board, trigger: .doubleClick, edit: { _ in edits += 1 }))
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window))
        #expect(edits == 1)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window, clicks: 2))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window, clicks: 2))
        #expect(edits == 2)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window, clicks: 2))
        let moved = CGPoint(x: point.x + 30, y: point.y + 25)
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: moved, surface: surface, window: window, clicks: 2))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: moved, surface: surface, window: window, clicks: 2))
        #expect(edits == 2)
        surface.apply(configuration(board, trigger: .rightClick, edit: { _ in edits += 1 }))
        let menu = surface.canvas.menu(for: try mouse(.rightMouseDown, at: point, surface: surface, window: window))
        #expect(menu == nil && edits == 3)
        let actionsMenu = surface.canvas.menu(for: try mouse(.rightMouseDown, at: point, surface: surface, window: window, flags: .option))
        #expect(actionsMenu != nil && edits == 3)
    }

    @Test func filledShapeLayersCoverCardsWithoutSelectionPromotingThem() async throws {
        let card = ClueCard(header: "Under the shape", position: MapPoint(x: -160, y: -80), width: 320, height: 160, automaticallySizesWidth: false)
        let frame = ClueFrame(title: "", position: MapPoint(x: -200, y: -120), width: 400, height: 240,
                              shape: .ellipse, text: "Center", fillColor: .accent, fillOpacity: 1)
        var board = ClueBoard(name: "Layers", cards: [card], frames: [frame], layerOrder: [card.id, frame.id])
        let surface = surface(); let window = window(surface); defer { window.close() }
        surface.apply(configuration(board)); try await settle(surface)
        let point = CGPoint(x: 0, y: 0)
        #expect(surface.canvas.hitTest(surface.worldToView(point)) === surface.canvas)
        let before = try pixels(surface.canvas, at: surface.worldToView(point))
        _ = surface.canvas.contextMenu(cardID: card.id)
        surface.apply(configuration(board, selected: [card.id])); try await settle(surface)
        #expect(try pixels(surface.canvas, at: surface.worldToView(point)) == before)
        board.layerOrder = [frame.id, card.id]
        surface.apply(configuration(board)); try await settle(surface)
        #expect(surface.canvas.hitTest(surface.worldToView(point)) !== surface.canvas)
        #expect(try pixels(surface.canvas, at: surface.worldToView(point)) != before)
    }

    @Test func fractionalHeaderOnlyHeightRemainsStableAcrossNativeLayoutPasses() async throws {
        let card = ClueCard(header: "Stable fractional header", position: MapPoint(x: -160, y: -70),
                            width: 160, height: 46.66, automaticallySizesWidth: false)
        let surface = surface(); let window = window(surface); defer { window.close() }
        surface.apply(configuration(ClueBoard(name: "Fractional layout", cards: [card])))
        surface.setZoom(0.76); try await settle(surface)
        let expected = try #require(surface.canvas.cardBounds[card.id])
        for _ in 0..<20 {
            surface.layoutSubtreeIfNeeded()
            surface.canvas.hostSizeChanged(cardID: card.id, section: .shell)
            try await Task.sleep(for: .milliseconds(2))
            #expect(surface.canvas.cardBounds[card.id] == expected)
        }
    }

    @Test func firstSecondaryClickOnGroupedCardKeepsItsGroupMenu() async throws {
        let first = ClueCard(header: "Group member", position: MapPoint(x: -250, y: -70), width: 180, height: 100, automaticallySizesWidth: false)
        let second = ClueCard(header: "Peer", position: MapPoint(x: 80, y: -70), width: 180, height: 100, automaticallySizesWidth: false)
        let board = ClueBoard(name: "Group secondary click", cards: [first, second], groups: [ClueGroup(memberIDs: [first.id, second.id])])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var edits = 0
        surface.apply(configuration(board, trigger: .rightClick, edit: { _ in edits += 1 })); try await settle(surface)
        let menu = try #require(surface.canvas.menu(for: try mouse(.rightMouseDown, at: CGPoint(x: -200, y: -50), surface: surface, window: window)))
        #expect(surface.canvas.selectedElementIDs == [first.id, second.id] && edits == 0)
        #expect(menu.items.contains { $0.title == "Ungroup" } && menu.items.contains { $0.title == "Bring to Front" })
    }

    @Test func coveredCardCornerSelectsTheTopFilledShapeWithoutResizingCard() async throws {
        let card = ClueCard(header: "Covered", position: MapPoint(x: -150, y: -70), width: 200, height: 100, automaticallySizesWidth: false)
        let frame = ClueFrame(title: "", position: MapPoint(x: -200, y: -120), width: 360, height: 240, fillColor: .accent, fillOpacity: 1)
        let board = ClueBoard(name: "Covered controls", cards: [card], frames: [frame], layerOrder: [card.id, frame.id])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var resizes = 0
        surface.apply(configuration(board, selected: [card.id], resize: { _, _, _, _ in resizes += 1 })); try await settle(surface)
        let before = try #require(surface.canvas.cardBounds[card.id])
        let point = CGPoint(x: before.maxX, y: before.maxY), moved = CGPoint(x: point.x + 20, y: point.y + 15)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: moved, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: moved, surface: surface, window: window))
        #expect(surface.canvas.selectedElementIDs == [frame.id] && resizes == 0)
        #expect(surface.canvas.cardBounds[card.id] == before)
    }

    @Test func resizeEscapeUsesCancelCallbackAndRestoresAutomaticWidthPolicy() async throws {
        let card = ClueCard(header: "Auto width", content: [ContentBlock(kind: .text, text: String(repeating: "Long content ", count: 70))],
                            position: MapPoint(x: -300, y: -130), width: 320, height: 120)
        let surface = surface(); let window = window(surface); defer { window.close() }
        var cancelled: [UUID] = [], finals = 0
        surface.apply(configuration(ClueBoard(name: "Resize cancel", cards: [card]), selected: [card.id],
            resize: { _, _, _, final in if final { finals += 1 } }, cancelResize: { cancelled.append($0) })); try await settle(surface)
        let before = try #require(surface.canvas.cardBounds[card.id])
        let handle = try #require(surface.canvas.resizeHandles(for: card.id).first { $0.axis == .width })
        let moved = CGPoint(x: handle.point.x + 80, y: handle.point.y)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: handle.point, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: moved, surface: surface, window: window))
        #expect(surface.canvas.board?.cards.first?.automaticallySizesWidth == false)
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53))
        surface.canvas.keyDown(with: escape); try await settle(surface)
        #expect(cancelled == [card.id] && finals == 0)
        #expect(surface.canvas.board?.cards.first?.automaticallySizesWidth == true && surface.canvas.board?.cards.first?.width == 320)
        #expect(surface.canvas.cardBounds[card.id]?.width == before.width)
        let bottom = try #require(surface.canvas.resizeHandles(for: card.id).first { $0.axis == .height })
        let taller = CGPoint(x: bottom.point.x, y: bottom.point.y + 40)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: bottom.point, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: taller, surface: surface, window: window))
        #expect(surface.canvas.board?.cards.first?.automaticallySizesWidth == true && surface.canvas.board?.cards.first?.width == 320)
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: taller, surface: surface, window: window))
    }

    @Test func freeFrameShapeChangesRerouteToItsVisibleEllipseAndDiamondBoundary() async throws {
        var frame = ClueFrame(title: "", position: MapPoint(x: -350, y: -170), width: 200, height: 200)
        let card = ClueCard(header: "Diagonal target", position: MapPoint(x: 200, y: 160), width: 200, height: 100, automaticallySizesWidth: false)
        let edge = Connection(a: frame.id, b: card.id, type: .free)
        var board = ClueBoard(name: "Shape endpoints", cards: [card], connections: [edge], frames: [frame])
        let surface = surface(); let window = window(surface); defer { window.close() }
        surface.apply(configuration(board)); try await settle(surface)
        func ready(_ shape: FrameShape) async throws -> ConnectionPath {
            let rect = try #require(surface.canvas.frameBounds[frame.id]), cardRect = try #require(surface.canvas.cardBounds[card.id])
            let expected = try #require(ObstacleRouter.connectionPaths(connections: [edge], nodes: [
                RoutingNode(id: frame.id, rect: rect, isObstacle: false, boundaryShape: shape), RoutingNode(id: card.id, rect: cardRect)])[edge.id])
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            while surface.canvas.connectionPath(for: edge.id) != expected, ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(for: .milliseconds(15)); surface.layoutSubtreeIfNeeded()
            }
            let actual = try #require(surface.canvas.connectionPath(for: edge.id)); #expect(actual == expected); return actual
        }
        let rectangular = try await ready(.rectangle)
        frame.shape = .ellipse; board.frames = [frame]; surface.apply(configuration(board))
        let elliptic = try await ready(.ellipse), point = try #require(elliptic.points.first)
        let dx = abs((point.x + 250) / 100), dy = abs((point.y + 70) / 100)
        #expect(abs(dx * dx + dy * dy - 1) < 0.001 && elliptic != rectangular)
        frame.shape = .diamond; board.frames = [frame]; surface.apply(configuration(board))
        let diamond = try await ready(.diamond), diamondPoint = try #require(diamond.points.first)
        #expect(abs(abs((diamondPoint.x + 250) / 100) + abs((diamondPoint.y + 70) / 100) - 1) < 0.001 && diamond != elliptic)
    }

    @Test func undersizedHeaderAndCollapsedDetailsNeverContractDuringReconfiguration() async throws {
        let card = ClueCard(header: "Header with supporting details", details: [ContentBlock(kind: .text, text: "Context")],
                            width: 160, height: 46.66, automaticallySizesWidth: false)
        let board = ClueBoard(name: "Minimum shell", cards: [card])
        let surface = surface(); let window = window(surface); defer { window.close() }
        surface.apply(configuration(board)); surface.setZoom(0.76); try await settle(surface)
        let expected = try #require(surface.canvas.cardBounds[card.id])
        #expect(expected.height == 80)
        for _ in 0..<20 {
            surface.apply(configuration(board))
            #expect(surface.canvas.cardBounds[card.id] == expected, "A model refresh must not restore an undersized saved shell")
            surface.canvas.hostSizeChanged(cardID: card.id, section: .shell)
            #expect(surface.canvas.cardBounds[card.id] == expected)
        }
    }

    @Test func longNaturalContentNeverContractsToItsManualMinimumOnUnchangedApply() async throws {
        let card = ClueCard(header: "Complete content", content: [ContentBlock(kind: .text, text: String(repeating: "A readable paragraph of evidence. ", count: 80))],
                            width: 320, height: 100, automaticallySizesWidth: false)
        let board = ClueBoard(name: "Natural content", cards: [card])
        let surface = surface(); let window = window(surface); defer { window.close() }
        surface.apply(configuration(board)); try await settle(surface)
        let expected = try #require(surface.canvas.cardBounds[card.id])
        #expect(expected.height > 100)
        for _ in 0..<20 {
            surface.apply(configuration(board))
            #expect(surface.canvas.cardBounds[card.id] == expected, "The visible Content must stay complete even before a queued layout callback")
            surface.canvas.hostSizeChanged(cardID: card.id, section: .shell)
            #expect(surface.canvas.cardBounds[card.id] == expected)
        }
    }

    private func configuration(_ board: ClueBoard, selected: Set<UUID> = [], trigger: CardEditTrigger = .doubleClick,
        selection: @escaping (Set<UUID>) -> Void = { _ in }, move: @escaping ([UUID: MapPoint], Bool) -> Void = { _, _ in },
        connect: @escaping (UUID, ConnectionPort, UUID, ConnectionPort) -> Void = { _, _, _, _ in },
        connectFreely: @escaping (UUID, UUID) -> Void = { _, _ in }, type: ConnectionType = .anchored,
        create: @escaping (UUID, MapPoint, CGSize) -> Void = { _, _, _ in }, edit: @escaping (UUID) -> Void = { _ in },
        resize: @escaping (UUID, Double, Double?, Bool) -> Void = { _, _, _, _ in }, cancelResize: ((UUID) -> Void)? = nil,
        resource: @escaping (MapPoint) -> Void = { _ in }, copy: @escaping () -> Void = {}) -> MapCanvasView {
        let assets = AssetRepository(directoryURL: FileManager.default.temporaryDirectory)
        return MapCanvasView(board: board, selectedCardID: nil, selectedConnectionID: nil,
            actions: CanvasActions(selectCard: { _ in }, selectConnection: { _ in }, moveCard: { _, _, _ in }, connect: connect,
                editCard: edit, toggleDetails: { _ in }, deleteSelection: {}, paste: { _ in }, dropFiles: { _, _, _ in },
                viewportChanged: { _ in }, visibleCenterChanged: { _ in }, newCard: { _ in }, connectFreely: connectFreely,
                resizeCard: resize, cancelCardResize: cancelResize, selectElements: selection,
                moveElements: move, createLinkedCardSized: create, groupSelection: {}, ungroupSelection: {}, changeLayer: { _ in },
                copySelection: copy, createResource: resource),
            cardContent: { card, selected in AnyView(ClueCardView(card: card, selected: selected, assets: assets,
                edit: {}, toggleDetails: {}, openLink: { _ in }, openImage: { _ in })) }, newConnectionType: type,
            selectedElementIDs: selected, editTrigger: trigger)
    }
    private func surface() -> ClueCanvasScrollView { _ = NSApplication.shared; return ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800)) }
    private func window(_ surface: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: surface.frame.width, height: surface.frame.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = surface; return window
    }
    private func settle(_ surface: NSView) async throws { surface.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(100)); surface.layoutSubtreeIfNeeded() }
    private func mouse(_ type: NSEvent.EventType, at point: CGPoint, surface: ClueCanvasScrollView, window: NSWindow, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: surface.canvas.convert(surface.worldToView(point), to: nil), modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
    }
    private func pixels(_ view: NSView, at point: CGPoint) throws -> Data {
        let region = CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: region)); view.cacheDisplay(in: region, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}
