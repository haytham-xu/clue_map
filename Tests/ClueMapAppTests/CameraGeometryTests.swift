import CoreGraphics
import AppKit
import SwiftUI
import ClueMapCore
import Testing
@testable import ClueMap

@Suite struct CameraGeometryTests {
    @Test @MainActor func disclosureRowIsAnActualClickableNativeButton() async throws {
        _ = NSApplication.shared
        let card = ClueCard(header: "Click test", content: [ContentBlock(kind: .text, text: "Visible content")],
                            details: [ContentBlock(kind: .text, text: "Hidden details")])
        var pressed = false
        let assets = AssetRepository(directoryURL: FileManager.default.temporaryDirectory)
        let content = ClueCardView(card: card, selected: false, assets: assets, edit: {},
            toggleDetails: { pressed = true }, openLink: { _ in }, openImage: { _ in })
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 640, height: 400))
        let board = ClueBoard(name: "Click test", cards: [card])
        surface.apply(MapCanvasView(board: board, selectedCardID: nil, selectedConnectionID: nil,
            actions: CanvasActions(selectCard: { _ in }, selectConnection: { _ in }, moveCard: { _, _, _ in },
                connect: { _, _, _, _ in }, editCard: { _ in }, toggleDetails: { _ in pressed = true }, deleteSelection: {},
                paste: { _ in }, dropFiles: { _, _, _ in }, viewportChanged: { _ in }, visibleCenterChanged: { _ in }, newCard: { _ in }),
            cardContent: { _, _ in AnyView(content) }))
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 640, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = surface
        surface.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(40))
        surface.layoutSubtreeIfNeeded()
        let button = try #require(findDisclosure(in: surface, id: card.id))
        #expect(button.frame.width > 250, "Disclosure target should cover the entire row")
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: surface.canvas)
        let reachedNativeButton = surface.canvas.hitTest(point) === button
        #expect(reachedNativeButton, "The physical click must reach the native disclosure button")
        button.performClick(nil)
        #expect(pressed)
        window.close()
    }

    @MainActor private func findDisclosure(in view: NSView, id: UUID) -> NSButton? {
        if let button = view as? NSButton, button.identifier?.rawValue == "clue-map-disclosure-\(id.uuidString)" { return button }
        for child in view.subviews { if let button = findDisclosure(in: child, id: id) { return button } }
        return nil
    }
    @Test func logicalOriginStartsAtVisibleCenter() {
        let camera = CanvasCamera()
        #expect(camera.worldToView(.zero, size: CGSize(width: 960, height: 640)) == CGPoint(x: 480, y: 320))
    }

    @Test func panningCanExtendFarBeyondEveryDirection() {
        var camera = CanvasCamera()
        camera.pan(viewDelta: CGPoint(x: 100_000, y: -200_000))
        #expect(camera.center == CGPoint(x: -100_000, y: 200_000))
        camera.pan(viewDelta: CGPoint(x: -300_000, y: 400_000))
        #expect(camera.center == CGPoint(x: 200_000, y: -200_000))
    }

    @Test func zoomPreservesWorldPointUnderPointer() {
        var camera = CanvasCamera(center: CGPoint(x: -250, y: 430), zoom: 0.75)
        let size = CGSize(width: 1_024, height: 768)
        let anchor = CGPoint(x: 182, y: 209)
        let before = camera.viewToWorld(anchor, size: size)
        camera.setZoom(2.5, anchor: anchor, size: size)
        let after = camera.viewToWorld(anchor, size: size)
        #expect(abs(before.x - after.x) < 0.00001)
        #expect(abs(before.y - after.y) < 0.00001)
        #expect(camera.zoom == 2.5)
    }

    @Test func transformsRoundTripAndResizingKeepsCameraFocus() {
        let camera = CanvasCamera(center: CGPoint(x: 800, y: -500), zoom: 1.8)
        let point = CGPoint(x: -12_340, y: 27_110)
        let size = CGSize(width: 1_200, height: 800)
        let view = camera.worldToView(point, size: size)
        let roundTrip = camera.viewToWorld(view, size: size)
        #expect(abs(roundTrip.x - point.x) < 0.00001)
        #expect(abs(roundTrip.y - point.y) < 0.00001)
        #expect(camera.worldToView(camera.center, size: CGSize(width: 800, height: 500)) == CGPoint(x: 400, y: 250))
    }
}
