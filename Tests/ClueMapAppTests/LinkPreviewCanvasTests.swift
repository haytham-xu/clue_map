import AppKit
import ClueMapCore
import Foundation
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) struct LinkPreviewCanvasTests {
    @Test @MainActor func previewLoadsResizesAndOpensOriginalHeadingThroughNativeHitTarget() async throws {
        _ = NSApplication.shared
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let assets = AssetRepository(directoryURL: directory.appendingPathComponent("Assets"))
        let previews = LinkPreviewStore(repository: LinkPreviewRepository(
            directoryURL: directory.appendingPathComponent("LinkPreviews"), assets: assets, fetcher: PreviewSmokeFetcher()))
        let rawURL = PreviewSmokeFetcher.articleURL.absoluteString + "#important-context"
        var card = ClueCard(header: "Page context", content: [ContentBlock(kind: .link, text: "Original page", url: rawURL)],
                            position: MapPoint(x: -150, y: -80))
        var board = ClueBoard(name: "Preview click", cards: [card])
        var openedURL: String?
        var edited = false
        let surface = ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let window = NSWindow(contentRect: surface.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = surface
        defer { window.close() }
        func configure() {
            surface.apply(MapCanvasView(board: board, selectedCardID: nil, selectedConnectionID: nil,
                actions: CanvasActions(selectCard: { _ in }, selectConnection: { _ in }, moveCard: { _, _, _ in },
                    connect: { _, _, _, _ in }, editCard: { _ in edited = true }, toggleDetails: { _ in },
                    deleteSelection: {}, paste: { _ in }, dropFiles: { _, _, _ in }, viewportChanged: { _ in },
                    visibleCenterChanged: { _ in }, newCard: { _ in }),
                cardContent: { card, selected in
                    AnyView(ClueCardView(card: card, selected: selected, assets: assets, edit: {}, toggleDetails: {},
                        openLink: { openedURL = $0 }, openImage: { _ in }, linkPreviews: previews))
                }))
        }
        configure()
        try await Task.sleep(for: .milliseconds(120))
        let basicHeight = try #require(surface.canvas.cardBounds[card.id]?.height)
        #expect(previews.state(for: rawURL).snapshot == nil)
        card.content[0].linkDisplayMode = .preview
        board.cards[0] = card
        configure()
        let identifier = "clue-map-link-preview-" + card.content[0].id.uuidString
        var button: NSButton?
        for _ in 0..<80 {
            surface.layoutSubtreeIfNeeded()
            button = findButton(surface, identifier: identifier)
            if button != nil && (surface.canvas.cardBounds[card.id]?.height ?? 0) > basicHeight + 35 { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        let target = try #require(button)
        #expect((surface.canvas.cardBounds[card.id]?.height ?? 0) > basicHeight + 35)
        #expect(surface.canvas.cardBounds[card.id]?.origin == CGPoint(x: -150, y: -80))
        let point = target.convert(CGPoint(x: target.bounds.midX, y: target.bounds.midY), to: surface.canvas)
        #expect(surface.canvas.hitTest(point) === target)
        target.performClick(nil)
        #expect(openedURL == rawURL)
        #expect(!edited)
        let loaded = previews.state(for: rawURL).snapshot
        surface.setZoom(2)
        try await Task.sleep(for: .milliseconds(80))
        #expect(previews.state(for: rawURL).snapshot == loaded)
    }

    @Test @MainActor func modeIsAnOrdinaryCardEditWithUndoCancelAndPersistence() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory, previewFetcher: PreviewSmokeFetcher())
        await store.load()
        let block = ContentBlock(kind: .link, text: "Page", url: PreviewSmokeFetcher.articleURL.absoluteString)
        let id = try #require(store.createCard(blocks: [block]))
        var draft = try #require(store.currentBoard?.cards.first(where: { $0.id == id }))
        draft.content[0].linkDisplayMode = .preview
        let cancelled = CardDraftSession(card: draft, save: store.saveCard)
        cancelled.cancel()
        cancelled.requestSave()
        #expect(store.currentBoard?.cards.first?.content.first?.linkDisplayMode == .link)
        store.saveCard(draft)
        #expect(store.currentBoard?.cards.first?.content.first?.linkDisplayMode == .preview)
        store.undo()
        #expect(store.currentBoard?.cards.first?.content.first?.linkDisplayMode == .link)
        store.redo()
        #expect(store.currentBoard?.cards.first?.content.first?.linkDisplayMode == .preview)
        await store.flush()
        let reopened = AppStore(directoryURL: directory, previewFetcher: PreviewSmokeFetcher())
        await reopened.load()
        #expect(reopened.currentBoard?.cards.first?.content.first?.linkDisplayMode == .preview)
        #expect(reopened.currentBoard?.cards.first?.content.first?.url == block.url)
    }

    private func findButton(_ view: NSView, identifier: String) -> NSButton? {
        if let button = view as? NSButton, button.identifier?.rawValue == identifier { return button }
        for child in view.subviews { if let result = findButton(child, identifier: identifier) { return result } }
        return nil
    }

    private func testDirectory() throws -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapPreviewCanvasTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
