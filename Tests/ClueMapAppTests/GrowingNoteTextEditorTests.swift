import AppKit
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) struct GrowingNoteTextEditorTests {
    @Test @MainActor func differentNoteTextViewsDoNotShareNativeUndoHistory() async throws {
        _ = NSApplication.shared
        let firstModel = EditorModel(text: "First note")
        let secondModel = EditorModel(text: "Second note")
        let firstHost = NSHostingView(rootView: TextHarness(model: firstModel))
        let secondHost = NSHostingView(rootView: TextHarness(model: secondModel))
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 600, height: 650))
        firstHost.frame = CGRect(x: 0, y: 0, width: 300, height: 650)
        secondHost.frame = CGRect(x: 300, y: 0, width: 300, height: 650)
        container.addSubview(firstHost); container.addSubview(secondHost)
        let owner = makeWindow(container)
        defer { owner.close() }
        container.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        let first = try #require(findText(in: firstHost))
        let second = try #require(findText(in: secondHost))
        first.setSelectedRange(NSRange(location: (first.string as NSString).length, length: 0))
        first.insertText(" changed", replacementRange: first.selectedRange())
        #expect(first.undoManager?.canUndo == true)
        #expect(second.undoManager?.canUndo == false)
        #expect(first.undoManager !== second.undoManager)
        first.undoManager?.undo()
        #expect(firstModel.text == "First note" && secondModel.text == "Second note")
    }

    @Test @MainActor func nativeNoteTextGrowsWithContentAndKeepsEditingSelectionOnEcho() async throws {
        _ = NSApplication.shared
        let model = EditorModel(text: "A short note")
        let host = NSHostingView(rootView: TextHarness(model: model))
        let window = makeWindow(host)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        let text = try #require(findText(in: host))
        window.makeFirstResponder(text)
        let initialHeight = text.contentHeight(for: 270)
        text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
        text.insertText(" with native input", replacementRange: text.selectedRange())
        #expect(model.text == "A short note with native input")
        let selection = text.selectedRange()
        model.objectWillChange.send()
        try await Task.sleep(for: .milliseconds(30))
        #expect(text.selectedRange() == selection)
        #expect(text.undoManager?.canUndo == true)
        text.undoManager?.undo()
        #expect(model.text == "A short note")
        model.text = Array(repeating: "Long note content wraps naturally across lines.", count: 35).joined(separator: " ")
        try await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
        #expect(text.contentHeight(for: 270) > max(120, initialHeight * 4))
        #expect(text.string == model.text)
        #expect(text.accessibilityIdentifier() == "note-native-text")
    }

    @Test @MainActor func nativeNoteFocusRequestDoesNotStealFocusAgainDuringTypingUpdates() async throws {
        _ = NSApplication.shared
        let model = EditorModel(text: "", focus: true)
        let host = NSHostingView(rootView: TextHarness(model: model))
        let window = makeWindow(host)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        let text = try #require(findText(in: host))
        #expect(window.firstResponder === text)
        window.makeFirstResponder(nil)
        model.text = "A checkpoint echo"
        try await Task.sleep(for: .milliseconds(40))
        #expect(window.firstResponder !== text)
        #expect(text.string == "A checkpoint echo")
    }

    @MainActor private func findText(in view: NSView) -> GrowingNoteTextEditor.GrowingTextView? {
        if let text = view as? GrowingNoteTextEditor.GrowingTextView { return text }
        for child in view.subviews { if let text = findText(in: child) { return text } }
        return nil
    }

    @Test @MainActor func narrowNoteTextWrapsWithinItsActualEditorWidth() async throws {
        _ = NSApplication.shared
        let model = EditorModel(text: Array(repeating: "Evidence gathered from the project wiki wraps inside a narrow editing pane.", count: 4).joined(separator: " "))
        let host = NSHostingView(rootView: TextHarness(model: model, width: 160))
        let window = makeWindow(host)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        let text = try #require(findText(in: host))
        _ = text.intrinsicContentSize
        let container = try #require(text.textContainer)
        #expect(text.bounds.width < 200)
        #expect(abs(container.containerSize.width - (text.bounds.width - text.textContainerInset.width * 2)) < 1)
        let narrowHeight = text.contentHeight(for: text.bounds.width)
        let wideHeight = text.contentHeight(for: 270)
        #expect(narrowHeight > wideHeight)
        #expect(abs(container.containerSize.width - (text.bounds.width - text.textContainerInset.width * 2)) < 1,
                "Measuring a wider proposal must leave visible text wrapped at its actual width")
        #expect(text.string == model.text)
    }
    @MainActor private func makeWindow(_ host: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 300, height: 650),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        return window
    }
    @MainActor private final class EditorModel: ObservableObject {
        @Published var text: String
        @Published var focus: Bool
        init(text: String, focus: Bool = false) { self.text = text; self.focus = focus }
    }
    private struct TextHarness: View {
        @ObservedObject var model: EditorModel
        var width: CGFloat = 270
        var body: some View {
            GrowingNoteTextEditor(text: $model.text, identifier: "note-native-text", requestsFocus: model.focus)
                .frame(width: width).fixedSize(horizontal: false, vertical: true)
        }
    }
}
