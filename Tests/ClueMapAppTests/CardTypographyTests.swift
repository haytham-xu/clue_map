import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct CardTypographyTests {
    @Test func legacyAndBlankStylesKeepTheirOriginalSectionVisibility() {
        let plain = ClueCard(header: "Original", width: 160, height: 46.66, automaticallySizesWidth: false)
        #expect(ClueCardGeometry.headerHeight(plain) == MapTheme.cardHeaderHeight)
        #expect(ClueCardGeometry.fixedShellHeight(plain) == 46.66)
        let empty = ClueCard(header: " ", content: [ContentBlock(kind: .text, textStyle: TextStyle(size: 64, weight: .bold))],
            headerTextStyle: TextStyle(size: 64), referencesTextStyle: TextStyle(size: 32))
        #expect(!ClueCardGeometry.hasHeader(empty) && ClueCardGeometry.visibleBlocks(empty.content).isEmpty)
        #expect(ClueCardGeometry.minimumHeight(empty) == ClueCardGeometry.minimumShellHeight)
        #expect(ClueCardGeometry.headerHeight(empty) == 0)
    }

    @Test func oversizedHeaderCreatesOneStableUnscrolledShellAtEveryRenderScale() async throws {
        _ = NSApplication.shared
        let card = ClueCard(header: "Large heading", width: 380, height: 46.66, automaticallySizesWidth: false,
            headerTextStyle: TextStyle(size: 64, weight: .heavy))
        let height = ClueCardGeometry.headerHeight(card)
        #expect(height > 80)
        for scale in [CGFloat(0.5), 1, 1.75] {
            let host = NSHostingView(rootView: rendered(card, scale: scale))
            let window = makeWindow(host, width: 380 * scale)
            defer { window.close() }
            try await settle(host)
            let actual = host.fittingSize.height
            #expect(abs(actual - height * scale) < 1)
            for _ in 0..<4 {
                host.needsLayout = true; host.layoutSubtreeIfNeeded()
                #expect(abs(host.fittingSize.height - actual) < 0.01)
            }
            #expect(nativeViews(NSScrollView.self, in: host).isEmpty)
        }
        #expect(card.height == 46.66 && card.width == 380)
    }

    @Test func largerBodyAndMarkdownFontsGrowCompleteContentWithoutChangingSavedSizeOrDetailsAnchors() async throws {
        _ = NSApplication.shared
        for kind in [ContentKind.text, .markdown] {
            let source = kind == .markdown ? "## Finding\n\n" + String(repeating: "Every clue stays visible. ", count: 12)
                : String(repeating: "Every clue stays visible. ", count: 12)
            let original = ClueCard(header: "Clue", content: [ContentBlock(kind: kind, text: source)],
                details: [ContentBlock(kind: .text, text: "Support")], width: 220, height: 100, automaticallySizesWidth: false)
            var styled = original
            styled.content[0].textStyle = TextStyle(size: 30, weight: .medium)
            styled.details[0].textStyle = TextStyle(size: 60, weight: .bold)
            let normalHost = NSHostingView(rootView: rendered(original))
            let styledHost = NSHostingView(rootView: rendered(styled))
            let normalWindow = makeWindow(normalHost, width: 220)
            let styledWindow = makeWindow(styledHost, width: 220)
            defer { normalWindow.close(); styledWindow.close() }
            try await settle(normalHost); try await settle(styledHost)
            #expect(styledHost.fittingSize.height > normalHost.fittingSize.height * 1.3)
            #expect(nativeViews(NSScrollView.self, in: styledHost).isEmpty)
            var onlyDetails = original
            onlyDetails.details[0].textStyle = styled.details[0].textStyle
            #expect(ClueCardGeometry.minimumHeight(onlyDetails) == ClueCardGeometry.minimumHeight(original))
            #expect(styled.position == original.position && styled.width == original.width && styled.height == original.height)
        }
        var automatic = ClueCard(header: "", content: [ContentBlock(kind: .text, text: String(repeating: "Source ", count: 30))])
        let before = ClueCardGeometry.displayWidth(for: automatic)
        automatic.content[0].textStyle = TextStyle(size: 30)
        #expect(ClueCardGeometry.displayWidth(for: automatic) > before)
        #expect(automatic.width == ClueCard.defaultWidth)
    }

    @Test func liveNativeFontUpdatesRetainTextFieldIdentitySelectionAndLocalUndo() async throws {
        _ = NSApplication.shared
        let model = TypographyModel(text: "A native note")
        let host = NSHostingView(rootView: TypographyHarness(model: model))
        let window = makeWindow(host, width: 280)
        defer { window.close() }
        try await settle(host)
        let field = try #require(nativeViews(GrowingNoteTextEditor.GrowingTextView.self, in: host).first)
        window.makeFirstResponder(field)
        field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
        field.insertText(" edited", replacementRange: field.selectedRange())
        let text = field.string, selection = field.selectedRange(), manager = try #require(field.undoManager)
        let height = field.contentHeight(for: 250)
        model.style = TextStyle(size: 32, weight: .bold)
        try await settle(host)
        let sameField = try #require(nativeViews(GrowingNoteTextEditor.GrowingTextView.self, in: host).first)
        #expect(sameField === field && sameField.undoManager === manager)
        #expect(field.string == text && model.text == text && field.selectedRange() == selection)
        #expect(field.font?.pointSize == 32 && manager.canUndo)
        #expect(field.contentHeight(for: 250) > height)
        model.style = nil; try await settle(host)
        #expect(field.font?.pointSize == 15 && field.string == text && field.undoManager === manager)
    }

    private var assets: AssetRepository {
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        return AssetRepository(directoryURL: base)
    }
    private func rendered(_ card: ClueCard, scale: CGFloat = 1) -> some View {
        ClueCardView(card: card, selected: false, assets: assets, edit: {}, toggleDetails: {}, openLink: { _ in }, openImage: { _ in })
            .environment(\.clueMapCardSection, .shell).environment(\.clueMapRenderScale, scale)
            .frame(width: CGFloat(card.width) * scale).fixedSize(horizontal: false, vertical: true)
    }
    private func makeWindow(_ view: NSView, width: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: width, height: 900),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view
        return window
    }
    private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(70)); view.layoutSubtreeIfNeeded()
    }
    private func nativeViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { nativeViews(type, in: $0) }
    }
}

@MainActor private final class TypographyModel: ObservableObject {
    @Published var text: String
    @Published var style: TextStyle?
    init(text: String) { self.text = text }
}

private struct TypographyHarness: View {
    @ObservedObject var model: TypographyModel
    var body: some View {
        GrowingNoteTextEditor(text: $model.text, identifier: "typography-native-text", textStyle: model.style)
            .frame(width: 280).fixedSize(horizontal: false, vertical: true)
    }
}
