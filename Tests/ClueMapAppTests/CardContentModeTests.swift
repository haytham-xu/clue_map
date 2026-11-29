import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) struct CardContentModeTests {
    @Test func markdownPreservesBlockStructureCodeAndInlineLinks() {
        let source = "# Research\n\nA **strong** clue.\n\n- first\n  - nested\n3. ordered\n- [x] checked\n\n> cited\n> continuation\n\n```swift\nlet value = \"**raw**\"\n```\n\n---\n"
        let document = MarkdownDocument(source: source)
        #expect(document.blocks.map(\.kind) == [.heading(1), .paragraph, .list("•", 0), .list("•", 1),
            .list("3.", 0), .list("☑", 0), .quote, .code("swift"), .rule])
        #expect(document.blocks.first?.text == "Research")
        #expect(document.blocks.first(where: { $0.kind == .quote })?.text == "cited\ncontinuation")
        #expect(document.blocks.first(where: { $0.kind == .code("swift") })?.text == "let value = \"**raw**\"")
        let inline = MarkdownDocument.inline("**bold** and [source](https://example.invalid/source)")
        #expect(String(inline.characters) == "bold and source")
        #expect(inline.runs.contains { $0.link?.absoluteString == "https://example.invalid/source" })
        #expect(MarkdownDocument(source: "```\nunfinished").blocks.last?.text == "unfinished")
    }

    @Test @MainActor func completeTextContentOutgrowsAManualHeightWithoutAnInnerScroller() async throws {
        _ = NSApplication.shared
        let body = Array(repeating: "All supporting text remains visible on the canvas.", count: 18).joined(separator: "\n")
        let card = ClueCard(header: "Full content", content: [ContentBlock(kind: .text, text: body)],
                            width: 170, height: 100, automaticallySizesWidth: false)
        let host = NSHostingView(rootView: rendered(card))
        let window = makeWindow(host, width: 170)
        defer { window.close() }
        try await settle(host)
        #expect(host.fittingSize.height > 400, "Content must grow beyond a deliberately short stored height")
        #expect(nativeViews(NSScrollView.self, in: host).isEmpty, "The Card shell has no Content/Header scroller")
        #expect(ClueCardGeometry.fixedShellHeight(card) == nil)
        #expect(card.height == 100 && card.width == 170)
    }

    @Test @MainActor func fractionalHeaderOnlyCardsHaveAStableMinimumAndNoScroller() async throws {
        _ = NSApplication.shared
        for scale in [CGFloat(0.5), 0.7638, 1, 1.75] {
            let card = ClueCard(header: "A compact clue", width: 160, height: 46.66, automaticallySizesWidth: false)
            let host = NSHostingView(rootView: rendered(card, scale: scale))
            let window = makeWindow(host, width: 160 * scale)
            defer { window.close() }
            try await settle(host)
            let first = host.fittingSize.height
            for _ in 0..<8 {
                host.needsLayout = true
                host.layoutSubtreeIfNeeded()
                #expect(abs(host.fittingSize.height - first) < 0.01, "Repeated layout must not alternate the Header shell height")
            }
            #expect(first >= MapTheme.cardHeaderHeight * scale - 0.01)
            #expect(nativeViews(NSScrollView.self, in: host).isEmpty)
            #expect(ClueCardGeometry.fixedShellHeight(card) == 46.66)
            var withDetails = card
            withDetails.details = [ContentBlock(kind: .text, text: "Supporting clue")]
            #expect(ClueCardGeometry.fixedShellHeight(withDetails) == MapTheme.cardHeaderHeight + 34,
                    "Collapsed Details still needs a disclosure row, even if the saved height is smaller")
        }
    }

    @Test @MainActor func automaticWidthGrowsButExplicitWidthInputKeepsTheNarrowChoice() {
        var card = ClueCard(header: "", content: [ContentBlock(kind: .text, text: "Brief clue")])
        let initial = ClueCardGeometry.displayWidth(for: card)
        card.content[0].text = String(repeating: "evidence ", count: 160)
        let grown = ClueCardGeometry.displayWidth(for: card)
        #expect(grown > initial && grown <= ClueCardGeometry.maximumAutomaticWidth)
        #expect(card.width == ClueCard.defaultWidth, "Automatic presentation never rewrites the stored geometry")
        let session = CardDraftSession(card: card, save: { _ in })
        #expect(session.updateGeometry(.width, value: 24))
        #expect(!session.draft.automaticallySizesWidth && ClueCardGeometry.displayWidth(for: session.draft) == 24)
        #expect(session.geometryEdits == [.width])
        session.cancel()
    }

    @Test @MainActor func noteStatusAndMarkdownSurviveAClosingImportButCancelDiscardsThem() {
        let original = ClueCard(header: "Evidence")
        var saved: ClueCard?
        let session = CardDraftSession(card: original, save: { saved = $0 })
        session.draft.isNote = true
        session.draft.content = [ContentBlock(kind: .markdown, text: "## Finding\n\n**Source**")]
        #expect(session.beginImport())
        session.requestSave()
        #expect(saved == nil)
        session.completeImport([ContentBlock(kind: .text, text: "Late evidence")], isDetails: false,
                               anchor: .after(session.draft.content[0].id, in: session.draft.content))
        #expect(saved?.isNote == true && saved?.content.first?.kind == .markdown && saved?.content.count == 2)
        let cancelled = CardDraftSession(card: original, save: { _ in Issue.record("Cancelled status must never save") })
        cancelled.draft.isNote = true
        #expect(cancelled.beginImport())
        cancelled.cancel()
        cancelled.completeImport([ContentBlock(kind: .markdown, text: "# Cancelled")], isDetails: false, anchor: .start(in: []))
        #expect(!original.isNote && original.content.isEmpty)
    }

    @MainActor private func rendered(_ card: ClueCard, scale: CGFloat = 1) -> some View {
        ClueCardView(card: card, selected: false, assets: AssetRepository(directoryURL: assetDirectory),
                     edit: {}, toggleDetails: {}, openLink: { _ in }, openImage: { _ in })
            .environment(\.clueMapCardSection, .shell).environment(\.clueMapRenderScale, scale)
            .frame(width: CGFloat(card.width) * scale).fixedSize(horizontal: false, vertical: true)
    }

    private var assetDirectory: URL {
        ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
    }
    @MainActor private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        view.layoutSubtreeIfNeeded()
    }
    @MainActor private func nativeViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { nativeViews(type, in: $0) }
    }
    @MainActor private func makeWindow(_ host: NSView, width: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: width, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        return window
    }
}
