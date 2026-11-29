import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) struct NotesContentPreviewTests {
    @Test @MainActor func documentPreviewRepaintsLiveTextAndAlwaysShowsDetailsWithoutCardControls() async throws {
        _ = NSApplication.shared
        let original = ClueCard(header: "", content: [ContentBlock(kind: .text, text: "A note body")],
                                isDetailsExpanded: false, width: 900, height: 44)
        let model = PreviewModel(card: original)
        let host = NSHostingView(rootView: PreviewHarness(model: model))
        let window = makeWindow(host)
        defer { window.close() }
        try await settle(host)
        let originalPixels = try png(host)
        model.card.header = "An unsaved document heading"
        try await settle(host)
        let titledPixels = try png(host)
        #expect(titledPixels != originalPixels)
        model.card.details = [ContentBlock(kind: .text, text: "Supporting details render even while the canvas section is collapsed.")]
        try await settle(host)
        let fullPixels = try png(host)
        #expect(fullPixels != titledPixels, "Details belong to the complete reading document")
        #expect(!model.card.isDetailsExpanded)
        #expect(nativeViews(NSSegmentedControl.self, in: host).isEmpty, "Notes has no Card Fit/100% scale controls")
        #expect(!nativeViews(NSButton.self, in: host).contains { $0.identifier?.rawValue == "clue-map-disclosure-" + original.id.uuidString })
        model.card.width = 170
        model.card.height = 500
        model.card.position = MapPoint(x: 200, y: -400)
        model.card.isDetailsExpanded = true
        try await settle(host)
        #expect(try png(host) == fullPixels, "Canvas dimensions, position and disclosure never alter a Notes document")
        #expect(original.header.isEmpty && original.details.isEmpty && original.height == 44)
    }

    @Test @MainActor func documentKeepsFullLongContentAndReflowsWithItsReadingPane() async throws {
        _ = NSApplication.shared
        let body = Array(repeating: "Long note content remains readable, wraps naturally and stays available on the complete page.", count: 12).joined(separator: "\n\n")
        let card = ClueCard(header: "A heading that wraps in a narrow document pane",
            content: [ContentBlock(kind: .text, text: body)],
            details: [ContentBlock(kind: .text, text: "The last supporting paragraph is part of this document.")],
            width: 1_200, height: 44)
        let model = PreviewModel(card: card, width: 180)
        let host = NSHostingView(rootView: PreviewHarness(model: model))
        let window = makeWindow(host, width: 180)
        defer { window.close() }
        try await settle(host)
        let narrowScroll = try #require(nativeViews(NSScrollView.self, in: host).first)
        let narrowHeight = try #require(narrowScroll.documentView).bounds.height
        #expect(narrowHeight > host.bounds.height, "Long content scrolls as one full document instead of fitting Card height")
        #expect(nativeViews(NSScrollView.self, in: host).count == 1, "The document has one page scroller")
        model.width = 420
        window.setContentSize(NSSize(width: 420, height: 560))
        try await settle(host)
        let wideScroll = try #require(nativeViews(NSScrollView.self, in: host).first)
        let wideHeight = try #require(wideScroll.documentView).bounds.height
        #expect(narrowHeight > wideHeight, "Text reflows to the reading pane width")
        #expect(model.card == card, "Reading changes neither content nor canvas geometry")
    }

    @MainActor private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        view.layoutSubtreeIfNeeded()
    }
    @MainActor private func png(_ view: NSView) throws -> Data {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    @MainActor private func nativeViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        var result = (view as? T).map { [$0] } ?? []
        for child in view.subviews { result.append(contentsOf: nativeViews(type, in: child)) }
        return result
    }
    @MainActor private func makeWindow(_ host: NSView, width: CGFloat = 420) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: width, height: 560),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        return window
    }
    @MainActor private final class PreviewModel: ObservableObject {
        @Published var card: ClueCard
        @Published var width: CGFloat
        init(card: ClueCard, width: CGFloat = 420) { self.card = card; self.width = width }
    }
    private struct PreviewHarness: View {
        @ObservedObject var model: PreviewModel
        private var assetDirectory: URL {
            ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? FileManager.default.temporaryDirectory
        }
        var body: some View {
            NotesContentPreview(card: model.card, assets: AssetRepository(directoryURL: assetDirectory))
                .frame(width: model.width, height: 560)
        }
    }
}
