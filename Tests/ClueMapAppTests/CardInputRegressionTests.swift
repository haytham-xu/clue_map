import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct CardInputRegressionTests {
    @Test func cardFieldsKeepMarkedTextAcrossAutosaveDelayAndCommitCandidates() async throws {
        _ = NSApplication.shared
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let directory = root.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory, preferences: nil)
        await store.load()
        let id = try #require(store.createCard(blocks: [ContentBlock(kind: .text, text: "Content prefix ")], header: "IME fixture"))
        let boardID = try #require(store.currentBoard?.id)
        var card = try #require(store.currentBoard?.cards.first { $0.id == id })
        card.details = [ContentBlock(kind: .markdown, text: "Details prefix ")]
        store.saveCard(card, in: boardID)
        store.editCard(id)
        let host = NSHostingView(rootView: CardPopupPresenter(store: store))
        let owner = makeWindow(host)
        defer { store.closeCardPopup(); owner.close() }
        try await settle(host)
        let panel = try #require(NSApp.windows.first { $0.identifier?.rawValue == "clue-map-card-editor-window" && $0.isVisible })
        let form = try #require(panel.contentView)
        try await settle(form)
        let identifiers = ["clue-map-editor-text-" + card.content[0].id.uuidString,
                           "clue-map-editor-markdown-" + card.details[0].id.uuidString,
                           "clue-map-editor-references"]
        for identifier in identifiers {
            let input = try #require(views(NSTextView.self, in: form).first { $0.identifier?.rawValue == identifier })
            panel.makeFirstResponder(input)
            input.setSelectedRange(NSRange(location: input.string.utf16.count, length: 0))
            let prefix = input.string
            input.setMarkedText("xialai", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            input.delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: input))
            try await Task.sleep(for: .milliseconds(650))
            form.layoutSubtreeIfNeeded()
            #expect(store.editor?.id == id && panel.isVisible && panel.firstResponder === input)
            #expect(views(NSTextView.self, in: form).contains { $0 === input })
            #expect(input.hasMarkedText() && input.string == prefix + "xialai")
            input.insertText("下来", replacementRange: input.markedRange())
            input.delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: input))
            try await settle(form)
            #expect(!input.hasMarkedText() && input.string == prefix + "下来")
        }
        store.closeCardPopup()
        await store.flush()
        let saved = try await store.repository.load()
        let result = try #require(saved?.boards.first { $0.id == boardID }?.cards.first { $0.id == id })
        #expect(result.content[0].text == "Content prefix 下来")
        #expect(result.details[0].text == "Details prefix 下来" && result.references == "下来")
    }

    @Test func cappedEditorGrowsThenScrollsAndRetainsSelectionAndUndo() async throws {
        _ = NSApplication.shared
        let model = TextModel()
        let host = NSHostingView(rootView: Harness(model: model))
        let window = makeWindow(host); defer { window.close() }
        try await settle(host)
        let input = try #require(views(NSTextView.self, in: host).first { $0.identifier?.rawValue == "capped-input" })
        let scroll = try #require(input.enclosingScrollView)
        let initial = scroll.bounds.height
        model.text = Array(repeating: "Line wraps naturally at the editor width.", count: 5).joined(separator: "\n")
        try await settle(host)
        #expect(scroll.bounds.height > initial && scroll.bounds.height <= 240.5)
        model.text = Array(repeating: "Long line wraps naturally at the editor width.", count: 40).joined(separator: "\n")
        try await settle(host)
        #expect(abs(scroll.bounds.height - 240) < 1 && input.bounds.height > 240)
        window.makeFirstResponder(input)
        input.setSelectedRange(NSRange(location: input.string.utf16.count, length: 0))
        input.insertText(" typed", replacementRange: input.selectedRange())
        let selected = input.selectedRange()
        model.objectWillChange.send()
        try await settle(host)
        #expect(input.selectedRange() == selected && input.undoManager?.canUndo == true)
        #expect(input.enclosingScrollView === scroll)
    }

    @Test func typeSwitchingPreservesAllPayloadAndCodePersists() throws {
        let block = ContentBlock(kind: .link, text: "let answer = 42\n", url: "https://example.com", assetID: "asset.png")
        var saved: ClueCard?
        let session = CardDraftSession(card: ClueCard(header: "", content: [block]), save: { saved = $0 })
        for kind in ContentKind.allCases {
            session.draft.content[0].kind = kind
            #expect(session.draft.content[0].id == block.id && session.draft.content[0].text == block.text)
            #expect(session.draft.content[0].url == block.url && session.draft.content[0].assetID == block.assetID)
        }
        session.draft.content[0].kind = .code
        session.requestSave()
        let card = try #require(saved)
        let reopened = try JSONDecoder().decode(ClueCard.self, from: JSONEncoder().encode(card))
        #expect(reopened.content[0].kind == .code && reopened.content[0].text == block.text)
        let hidden = ContentBlock(kind: .image, text: "Preserve text when switching to Image")
        let hiddenSession = CardDraftSession(card: ClueCard(header: "", content: [hidden]), save: { saved = $0 })
        hiddenSession.requestSave()
        #expect(saved?.content.first == hidden)
    }

    @Test func inputMethodAuxiliaryWindowsDoNotCountAsOutsideDocuments() {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; defer { panel.close() }
        #expect(!CardPopupPresenter.Coordinator.isOutsideDocumentWindow(panel))
        let auxiliary = makeWindow(NSView())
        defer { auxiliary.close() }
        #expect(!CardPopupPresenter.Coordinator.isOutsideDocumentWindow(auxiliary))
    }

    @Test func inlineCaretRectRemainsStableAcrossRefocusAndLayoutAndTrailingNewline() throws {
        _ = NSApplication.shared
        let editor = CanvasInlineTextEditor(text: "One\nTwo\n", identifier: "caret-test") { _ in }
        let window = makeWindow(editor); defer { editor.invalidate(); window.close() }
        editor.configure(scale: 1, horizontal: .left, vertical: .center)
        editor.layoutSubtreeIfNeeded()
        window.makeFirstResponder(editor.textView)
        editor.textView.setSelectedRange(NSRange(location: editor.textView.string.utf16.count, length: 0))
        let first = editor.textView.firstRect(forCharacterRange: editor.textView.selectedRange(), actualRange: nil)
        for _ in 0..<8 {
            window.makeFirstResponder(nil); window.makeFirstResponder(editor.textView)
            editor.configure(scale: 1, horizontal: .left, vertical: .center)
            editor.layoutSubtreeIfNeeded()
        }
        let second = editor.textView.firstRect(forCharacterRange: editor.textView.selectedRange(), actualRange: nil)
        #expect(first == second && second.height > 0)
        #expect(editor.contentView.bounds.origin == .zero)
        let manager = try #require(editor.textView.layoutManager)
        #expect(editor.textView.bounds.height >= manager.extraLineFragmentRect.maxY + editor.textView.textContainerInset.height)
    }

    private func makeWindow(_ host: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10000, y: -10000, width: 300, height: 650), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        return window
    }
    private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(80)); view.layoutSubtreeIfNeeded()
    }
    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
    }
    private final class TextModel: ObservableObject { @Published var text = "Short" }
    private struct Harness: View {
        @ObservedObject var model: TextModel
        var body: some View {
            GrowingCardTextEditor(text: $model.text, identifier: "capped-input", maximumHeight: 240)
                .frame(width: 270).fixedSize(horizontal: false, vertical: true)
        }
    }
}
