import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct LinkedCardEditorTests {
    @Test func inheritedTitleIsOnlyAPromptAndClearsOnFirstFocus() async throws {
        _ = NSApplication.shared
        let original = ClueCard(header: "", content: [ContentBlock(kind: .text, text: "Own content")], details: [ContentBlock(kind: .markdown, text: "Own details")])
        var saved: ClueCard?
        let host = NSHostingView(rootView: CardEditor(card: original, assets: assets, save: { saved = $0 },
                                                      headerPlaceholder: "Parent title hint"))
        let window = makeWindow(host, width: 1080, height: 730)
        defer { window.close() }
        try await settle(host)
        let title = try #require(nativeViews(NSTextField.self, in: host).first { placeholder($0) == "Parent title hint" })
        #expect(title.stringValue.isEmpty && saved == nil)
        #expect(window.makeFirstResponder(title))
        try await settle(host)
        #expect(placeholder(title) == "", "Focusing consumes the inherited hint without entering it into the draft")
        #expect(title.stringValue.isEmpty)
        let fieldEditor = try #require(title.currentEditor() as? NSTextView)
        fieldEditor.insertText("My own title", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle(host)
        #expect(saved == nil, "Panel typing remains staged until Done")
        try #require(button("clue-map-editor-done", in: host)).performClick(nil)
        #expect(saved?.header == "My own title")
        #expect(saved?.content == original.content && saved?.details == original.details)
        #expect(original.header.isEmpty)
    }

    @Test func untouchedInheritedHintIsNeverSavedAsTheChildHeader() async throws {
        _ = NSApplication.shared
        let original = ClueCard(header: "", content: [ContentBlock(kind: .link, text: "Own link", url: "https://example.com")])
        var saved: ClueCard?
        let host = NSHostingView(rootView: CardEditor(card: original, assets: assets, save: { saved = $0 },
                                                      headerPlaceholder: "Parent suggestion"))
        let window = makeWindow(host, width: 1080, height: 730)
        defer { window.close() }
        try await settle(host)
        #expect(nativeViews(NSTextField.self, in: host).contains { placeholder($0) == "Parent suggestion" && $0.stringValue.isEmpty })
        try #require(button("clue-map-editor-done", in: host)).performClick(nil)
        #expect(saved?.header.isEmpty == true && saved?.content == original.content)
    }

    @Test func manualHeightKeepsTheDetailsDisclosureAtTheShellBottom() async throws {
        _ = NSApplication.shared
        for scale in [CGFloat(0.75), 1] {
          for content in [[], [ContentBlock(kind: .text, text: "Short content.")]] {
            let card = ClueCard(header: "A manually taller clue", content: content,
                                details: [ContentBlock(kind: .text, text: "Supporting details")],
                                width: 320, height: 260, automaticallySizesWidth: false)
            let host = NSHostingView(rootView: rendered(card, scale: scale))
            let window = makeWindow(host, width: 320 * scale, height: 260 * scale)
            defer { window.close() }
            try await settle(host)
            let disclosure = try #require(button("clue-map-disclosure-" + card.id.uuidString, in: host))
            let rectangle = disclosure.convert(disclosure.bounds, to: host)
            let bottom = host.isFlipped ? rectangle.maxY : rectangle.minY
            let shellBottom = host.isFlipped ? host.bounds.maxY : host.bounds.minY
            #expect(abs(bottom - shellBottom) < 1, "Unused manual height must appear before Details, not after it")
            #expect(abs(host.fittingSize.height - 260 * scale) < 1)
            #expect(nativeViews(NSScrollView.self, in: host).isEmpty)
          }
        }
    }

    @Test func footerPlacementDoesNotRestrictLongContentToTheManualHeight() async throws {
        _ = NSApplication.shared
        let card = ClueCard(header: "Complete content", content: [ContentBlock(kind: .text, text: String(repeating: "Every paragraph stays visible. ", count: 80))],
                            details: [ContentBlock(kind: .text, text: "Supporting detail")],
                            width: 230, height: 120, automaticallySizesWidth: false)
        let host = NSHostingView(rootView: rendered(card))
        let window = makeWindow(host, width: 230, height: 900)
        defer { window.close() }
        try await settle(host)
        let naturalHeight = host.fittingSize.height
        #expect(naturalHeight > 400)
        window.setContentSize(NSSize(width: 230, height: naturalHeight))
        try await settle(host)
        let disclosure = try #require(button("clue-map-disclosure-" + card.id.uuidString, in: host))
        let rectangle = disclosure.convert(disclosure.bounds, to: host)
        #expect(abs((host.isFlipped ? rectangle.maxY : rectangle.minY) - (host.isFlipped ? host.bounds.maxY : host.bounds.minY)) < 1)
        #expect(nativeViews(NSScrollView.self, in: host).isEmpty)
        #expect(card.height == 120)
    }

    private var assets: AssetRepository {
        let directory = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
        return AssetRepository(directoryURL: directory)
    }
    private func rendered(_ card: ClueCard, scale: CGFloat = 1) -> some View {
        ClueCardView(card: card, selected: false, assets: assets, edit: {}, toggleDetails: {}, openLink: { _ in }, openImage: { _ in })
            .environment(\.clueMapCardSection, .shell).environment(\.clueMapRenderScale, scale)
            .frame(width: CGFloat(card.width) * scale).fixedSize(horizontal: false, vertical: true)
    }
    private func makeWindow(_ host: NSView, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        return window
    }
    private func settle(_ host: NSView) async throws {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        host.layoutSubtreeIfNeeded()
    }
    private func nativeViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { nativeViews(type, in: $0) }
    }
    private func button(_ identifier: String, in view: NSView) -> NSButton? {
        nativeViews(NSButton.self, in: view).first { $0.identifier?.rawValue == identifier }
    }
    private func placeholder(_ field: NSTextField) -> String {
        field.placeholderString ?? field.placeholderAttributedString?.string ?? ""
    }
}
