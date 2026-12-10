import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct SelectionResizeCanvasTests {
    @Test func groupedMixedElementsResizeLiveFromCapturedBoundsAndFinishOnce() async throws {
        let card = ClueCard(header: "First", position: MapPoint(x: -250, y: -140), width: 160, height: 100, automaticallySizesWidth: false)
        let shape = ClueFrame(position: MapPoint(x: 30, y: 30), width: 140, height: 90)
        let board = ClueBoard(name: "Mixed group", cards: [card], frames: [shape], groups: [ClueGroup(memberIDs: [card.id, shape.id])])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var updates: [([UUID: CanvasElementGeometry], Bool)] = [], editors = 0, connections = 0
        surface.apply(configuration(board, resize: { updates.append(($0, $1)) }, edit: { _ in editors += 1 }, connect: { connections += 1 }))
        try await settle(surface)
        let selectPoint = CGPoint(x: -200, y: -110)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: selectPoint, surface: surface, window: window, flags: .shift))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: selectPoint, surface: surface, window: window, flags: .shift))
        #expect(surface.canvas.selectedElementIDs == [card.id, shape.id])
        let initial = try #require(surface.canvas.selectionResizeBounds)
        let handle = try #require(surface.canvas.selectionResizeHandle)
        let end = CGPoint(x: handle.x + initial.width * 0.2, y: handle.y + initial.height * 0.3)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: handle, surface: surface, window: window))
        #expect(updates.isEmpty)
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        #expect(updates.count == 1 && !updates[0].1)
        let liveCard = try #require(surface.canvas.cardBounds[card.id]), liveShape = try #require(surface.canvas.frameBounds[shape.id])
        #expect(abs(liveCard.width - 192) < 0.001 && abs(liveCard.height - 130) < 0.001)
        #expect(abs(liveShape.minX - (initial.minX + (30 - initial.minX) * 1.2)) < 0.001)
        #expect(abs(liveShape.minY - (initial.minY + (30 - initial.minY) * 1.3)) < 0.001)
        #expect(abs(liveShape.width - 168) < 0.001 && abs(liveShape.height - 117) < 0.001)
        #expect(surface.canvas.board?.layerOrder == board.layerOrder && surface.canvas.board?.groups == board.groups)
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        #expect(updates.filter(\.1).count == 1 && updates.last?.0.count == 2)
        #expect(editors == 0 && connections == 0)
    }

    @Test func resizeEscapeRestoresOptionalGeometryAndRetainsExternalContent() async throws {
        let card = ClueCard(header: "Auto sized", content: [ContentBlock(kind: .text, text: String(repeating: "Readable text ", count: 50))],
                            position: MapPoint(x: -300, y: -150), width: 320)
        let shape = ClueFrame(position: MapPoint(x: 280, y: 110), width: 160, height: 90)
        let board = ClueBoard(name: "Cancel geometry", cards: [card], frames: [shape])
        let ids: Set<UUID> = [card.id, shape.id]
        let surface = surface(); let window = window(surface); defer { window.close() }
        var cancels = 0, finals = 0
        let resize: ([UUID: CanvasElementGeometry], Bool) -> Void = { _, final in if final { finals += 1 } }
        surface.apply(configuration(board, selected: ids, resize: resize, cancel: { cancels += 1 })); try await settle(surface)
        let width = try #require(surface.canvas.cardBounds[card.id]?.width)
        let handle = try #require(surface.canvas.selectionResizeHandle), end = CGPoint(x: handle.x + 90, y: handle.y + 60)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: handle, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        #expect(surface.canvas.board?.cards.first?.automaticallySizesWidth == false)
        var incoming = try #require(surface.canvas.board)
        incoming.cards[0].header = "Changed while resizing"
        surface.apply(configuration(incoming, selected: ids, resize: resize, cancel: { cancels += 1 }))
        surface.canvas.keyDown(with: try escape(window)); try await settle(surface)
        let restored = try #require(surface.canvas.board?.cards.first)
        #expect(cancels == 1 && finals == 0)
        #expect(restored.width == card.width && restored.height == nil && restored.automaticallySizesWidth)
        #expect(restored.position == card.position && restored.header == "Changed while resizing")
        #expect(surface.canvas.frameBounds[shape.id] == CGRect(x: 280, y: 110, width: 160, height: 90))
        #expect(surface.canvas.cardBounds[card.id]?.width == width)
    }

    @Test func selectionBoundsExcludeExpandedDetailsAndShrinkingKeepsContentComplete() async throws {
        let card = ClueCard(header: "Full content", content: [ContentBlock(kind: .text, text: String(repeating: "Evidence stays readable.\n", count: 15))],
            details: [ContentBlock(kind: .text, text: String(repeating: "Supporting details.\n", count: 40))],
            position: MapPoint(x: -250, y: -180), isDetailsExpanded: true, width: 260, automaticallySizesWidth: false)
        let shape = ClueFrame(position: MapPoint(x: 90, y: -150), width: 140, height: 120)
        let board = ClueBoard(name: "Full sections", cards: [card], frames: [shape])
        let surface = surface(); let window = window(surface); defer { window.close() }
        surface.apply(configuration(board, selected: [card.id, shape.id])); try await settle(surface)
        let shell = try #require(surface.canvas.cardBounds[card.id]), frame = try #require(surface.canvas.frameBounds[shape.id])
        #expect(surface.canvas.selectionResizeBounds == shell.union(frame))
        #expect(try #require(surface.canvas.fullCardBounds[card.id]).height > shell.height)
        let bounds = try #require(surface.canvas.selectionResizeBounds), handle = try #require(surface.canvas.selectionResizeHandle)
        let end = CGPoint(x: handle.x - bounds.width * 0.25, y: handle.y - bounds.height * 0.4)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: handle, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window)); try await settle(surface)
        let visible = try #require(surface.canvas.cardBounds[card.id]), model = try #require(surface.canvas.board?.cards.first)
        #expect(visible.width < shell.width && visible.height >= shell.height)
        #expect(visible.height >= (model.height ?? 0) && model.content == card.content && model.details == card.details)
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
    }

    @Test func navigationDeletionAndExternalGeometryStopStaleResizeCallbacks() async throws {
        let card = ClueCard(header: "Clue", position: MapPoint(x: -250, y: -130), width: 180, height: 100, automaticallySizesWidth: false)
        let shape = ClueFrame(position: MapPoint(x: 90, y: 20), width: 140, height: 100)
        let board = ClueBoard(name: "Original", cards: [card], frames: [shape]), ids: Set<UUID> = [card.id, shape.id]
        let surface = surface(); let window = window(surface); defer { window.close() }
        var cancels = 0, finals = 0
        let resize: ([UUID: CanvasElementGeometry], Bool) -> Void = { _, final in if final { finals += 1 } }
        func begin() throws -> CGPoint {
            surface.apply(configuration(board, selected: ids, resize: resize, cancel: { cancels += 1 }))
            let handle = try #require(surface.canvas.selectionResizeHandle), end = CGPoint(x: handle.x + 30, y: handle.y + 25)
            surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: handle, surface: surface, window: window))
            surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
            return end
        }
        let end = try begin()
        let replacement = ClueBoard(name: "Replacement")
        surface.apply(configuration(replacement, resize: resize, cancel: { cancels += 1 }))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        #expect(cancels == 1 && finals == 0 && surface.canvas.board?.id == replacement.id && surface.canvas.nodeBounds.isEmpty)
        let deletedEnd = try begin(); var deleted = try #require(surface.canvas.board); deleted.frames = []
        surface.apply(configuration(deleted, selected: [card.id], resize: resize, cancel: { cancels += 1 }))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: deletedEnd, surface: surface, window: window))
        #expect(cancels == 2 && finals == 0 && surface.canvas.frameBounds.isEmpty)
        let undoEnd = try begin(); var external = try #require(surface.canvas.board)
        external.cards[0].position = MapPoint(x: -410, y: -90)
        surface.apply(configuration(external, selected: ids, resize: resize, cancel: { cancels += 1 }))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: undoEnd, surface: surface, window: window))
        #expect(finals == 0 && surface.canvas.board?.cards.first?.position == external.cards[0].position)
    }

    @Test func frameClickOpensPropertiesOnReleaseIndependentOfCardSettingAndNeverDuringDrag() async throws {
        let shape = ClueFrame(title: "Inspect me", position: MapPoint(x: -150, y: -100), width: 300, height: 200, shape: .ellipse)
        let board = ClueBoard(name: "Frame properties", frames: [shape])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var inspections = 0
        for trigger in CardEditTrigger.allCases {
            surface.apply(configuration(board, trigger: trigger, editFrame: { _ in inspections += 1 }))
            let title = try #require(surface.canvas.frameTitleBounds(for: shape.id)), point = CGPoint(x: title.midX, y: title.midY)
            let before = inspections
            surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window))
            #expect(inspections == before)
            surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window))
            #expect(inspections == before + 1)
            let end = CGPoint(x: point.x + 35, y: point.y + 25)
            surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window))
            surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
            surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
            #expect(inspections == before + 1)
        }
        let text = ClueFrame(position: MapPoint(x: -120, y: -30), width: 240, height: 60, shape: .text, text: "Annotation")
        surface.apply(configuration(ClueBoard(name: "Text policy", frames: [text]), trigger: .doubleClick, editFrame: { _ in inspections += 1 }))
        let count = inspections, point = CGPoint(x: 0, y: 0)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window))
        #expect(inspections == count && surface.canvas.editingTextFrameID == nil)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window, clicks: 2))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window, clicks: 2))
        #expect(inspections == count && surface.canvas.editingTextFrameID == text.id)
        surface.canvas.finishEditingTextFrame(save: false)
    }

    @Test func everyFrameNamePlacementRendersWithoutChangingItsShellOrAnchors() throws {
        let surface = surface(); let window = window(surface); defer { window.close() }
        for shape in [FrameShape.rectangle, .roundedRectangle, .ellipse, .diamond] {
            for position in FrameTitlePosition.allCases {
                for placement in FrameTitlePlacement.allCases {
                    var frame = ClueFrame(title: "Named frame", position: MapPoint(x: -160, y: -90), width: 320, height: 180,
                        shape: shape, titlePosition: position, titlePlacement: placement)
                    let board = ClueBoard(name: "Frame names", frames: [frame])
                    surface.apply(configuration(board)); surface.setZoom(0.75); surface.layoutSubtreeIfNeeded()
                    let shell = try #require(surface.canvas.frameBounds[frame.id]), label = try #require(surface.canvas.frameTitleBounds(for: frame.id))
                    if placement == .inside {
                        #expect(shell.contains(label))
                        for corner in [CGPoint(x: label.minX, y: label.minY), CGPoint(x: label.maxX, y: label.minY),
                                       CGPoint(x: label.minX, y: label.maxY), CGPoint(x: label.maxX, y: label.maxY)] {
                            let x = abs((corner.x - shell.midX) / (shell.width / 2)), y = abs((corner.y - shell.midY) / (shell.height / 2))
                            if shape == .ellipse { #expect(x * x + y * y <= 1.001) }
                            if shape == .diamond { #expect(x + y <= 1.001) }
                        }
                    } else {
                        #expect(label.maxY == shell.minY || label.minY == shell.maxY)
                    }
                    let before = try pixels(surface.canvas, worldRect: label, surface: surface)
                    let anchors = ConnectionPort.allCases.compactMap { surface.canvas.portPoint(for: frame.id, port: $0) }
                    frame.title = "  "
                    surface.apply(configuration(ClueBoard(id: board.id, name: board.name, frames: [frame])))
                    #expect(surface.canvas.frameTitleBounds(for: frame.id) == nil && surface.canvas.frameBounds[frame.id] == shell)
                    #expect(ConnectionPort.allCases.compactMap { surface.canvas.portPoint(for: frame.id, port: $0) } == anchors)
                    #expect(try pixels(surface.canvas, worldRect: label, surface: surface) != before)
                }
            }
        }
    }

    @Test func foregroundShapeOverTheCollectiveHandleKeepsItsOwnHitTarget() async throws {
        let first = ClueCard(header: "A", position: MapPoint(x: -260, y: -120), width: 160, height: 100, automaticallySizesWidth: false)
        let second = ClueCard(header: "B", position: MapPoint(x: 70, y: 20), width: 160, height: 100, automaticallySizesWidth: false)
        let cover = ClueFrame(position: MapPoint(x: 210, y: 100), width: 100, height: 80, fillColor: .accent, fillOpacity: 1)
        let board = ClueBoard(name: "Handle coverage", cards: [first, second], frames: [cover], layerOrder: [first.id, second.id, cover.id])
        let surface = surface(); let window = window(surface); defer { window.close() }
        var resizes = 0
        surface.apply(configuration(board, selected: [first.id, second.id], resize: { _, _ in resizes += 1 })); try await settle(surface)
        let handle = try #require(surface.canvas.selectionResizeHandle), end = CGPoint(x: handle.x + 25, y: handle.y + 20)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: handle, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, surface: surface, window: window))
        #expect(resizes == 0 && surface.canvas.selectedElementIDs == [cover.id])
        #expect(surface.canvas.cardBounds[first.id]?.width == 160 && surface.canvas.cardBounds[second.id]?.width == 160)
    }

    private func configuration(_ board: ClueBoard, selected: Set<UUID> = [], trigger: CardEditTrigger = .singleClick,
        resize: @escaping ([UUID: CanvasElementGeometry], Bool) -> Void = { _, _ in }, cancel: @escaping () -> Void = {},
        edit: @escaping (UUID) -> Void = { _ in }, editFrame: @escaping (UUID) -> Void = { _ in }, connect: @escaping () -> Void = {}) -> MapCanvasView {
        let directory = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let assets = AssetRepository(directoryURL: directory)
        return MapCanvasView(board: board, selectedCardID: nil, selectedConnectionID: nil,
            actions: CanvasActions(selectCard: { _ in }, selectConnection: { _ in }, moveCard: { _, _, _ in }, connect: { _, _, _, _ in connect() },
                editCard: edit, toggleDetails: { _ in }, deleteSelection: {}, paste: { _ in }, dropFiles: { _, _, _ in },
                viewportChanged: { _ in }, visibleCenterChanged: { _ in }, newCard: { _ in }, editFrame: editFrame,
                selectElements: { _ in }, moveElements: { _, _ in }, updateTextFrame: { _, _, _ in }, resizeElements: resize, cancelElementResize: cancel),
            cardContent: { card, selected in AnyView(ClueCardView(card: card, selected: selected, assets: assets,
                edit: {}, toggleDetails: {}, openLink: { _ in }, openImage: { _ in })) }, selectedElementIDs: selected, editTrigger: trigger)
    }
    private func surface() -> ClueCanvasScrollView { _ = NSApplication.shared; return ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800)) }
    private func window(_ surface: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: surface.frame.width, height: surface.frame.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = surface; return window
    }
    private func settle(_ view: NSView) async throws { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(100)); view.layoutSubtreeIfNeeded() }
    private func mouse(_ type: NSEvent.EventType, at point: CGPoint, surface: ClueCanvasScrollView, window: NSWindow,
        clicks: Int = 1, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: surface.canvas.convert(surface.worldToView(point), to: nil), modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
    }
    private func escape(_ window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53))
    }
    private func pixels(_ view: NSView, worldRect: CGRect, surface: ClueCanvasScrollView) throws -> Data {
        let topLeft = surface.worldToView(worldRect.origin), bottomRight = surface.worldToView(CGPoint(x: worldRect.maxX, y: worldRect.maxY))
        let region = CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
        view.displayIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: region)); view.cacheDisplay(in: region, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}
