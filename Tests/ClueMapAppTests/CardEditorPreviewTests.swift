import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) struct CardEditorPreviewTests {
    @Test @MainActor func previewRedrawsUnsavedHeaderAndDetailsWithoutChangingInputDisclosure() async throws {
        _ = NSApplication.shared
        let original = ClueCard(header: "", content: [ContentBlock(kind: .text, text: "A draft body")])
        let model = PreviewModel(card: original)
        let host = NSHostingView(rootView: PreviewHarness(model: model))
        let window = makeWindow(host)
        defer { window.close() }
        try await settle(host)
        let before = try png(host)
        model.card.header = "Unsaved draft title"
        model.card.details = [ContentBlock(kind: .text, text: "Supporting draft material")]
        try await settle(host)
        let after = try png(host)
        #expect(before != after, "The native preview must repaint current draft contents")
        #expect(original.header.isEmpty && original.details.isEmpty)
        let button = try #require(findButton(host, identifier: "clue-map-disclosure-" + original.id.uuidString))
        #expect(button.accessibilityLabel() == "Expand details")
        button.performClick(nil)
        try await settle(host)
        #expect(button.accessibilityLabel() == "Collapse details")
        #expect(!model.card.isDetailsExpanded, "Preview expansion is local, never a canvas edit")
        #expect(model.card.width == original.width && model.card.height == original.height)
    }

    @Test @MainActor func widePreviewOffersFitAndActualSizeInANarrowPane() async throws {
        _ = NSApplication.shared
        let card = ClueCard(header: "Wide card", content: [ContentBlock(kind: .text, text: "Actual-size preview can scroll.")], width: 900)
        let model = PreviewModel(card: card)
        let host = NSHostingView(rootView: PreviewHarness(model: model, width: 180))
        let window = makeWindow(host, width: 180)
        defer { window.close() }
        try await settle(host)
        let control = try #require(findScale(host))
        #expect(control.segmentCount == 2 && control.label(forSegment: 0) == "Fit" && control.label(forSegment: 1) == "100%")
        #expect(control.selectedSegment == 0)
        control.selectedSegment = 1
        if let action = control.action { NSApp.sendAction(action, to: control.target, from: control) }
        try await settle(host)
        #expect(control.selectedSegment == 1)
        #expect(model.card == card, "Preview sizing must not alter card geometry")
    }

    @MainActor private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        view.layoutSubtreeIfNeeded()
    }
    @MainActor private func png(_ view: NSView) throws -> Data {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    @MainActor private func findButton(_ view: NSView, identifier: String) -> NSButton? {
        if let button = view as? NSButton, button.identifier?.rawValue == identifier { return button }
        for child in view.subviews { if let button = findButton(child, identifier: identifier) { return button } }
        return nil
    }
    @MainActor private func findScale(_ view: NSView) -> NSSegmentedControl? {
        if let control = view as? NSSegmentedControl, control.segmentCount == 2,
           control.label(forSegment: 0) == "Fit" { return control }
        for child in view.subviews { if let control = findScale(child) { return control } }
        return nil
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
        init(card: ClueCard) { self.card = card }
    }
    private struct PreviewHarness: View {
        @ObservedObject var model: PreviewModel
        var width: CGFloat = 420
        var body: some View {
            CardEditorPreview(card: model.card, assets: AssetRepository(directoryURL: FileManager.default.temporaryDirectory))
                .frame(width: width, height: 560)
        }
    }
}
