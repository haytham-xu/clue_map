import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct InlineTextCanvasTests {
    @Test func textUsesEachEditingPolicyAndKeepsGroupedGesturesAsSelection() async throws {
        let text = annotation()
        let board = ClueBoard(name: "Text policies", frames: [text])
        let surface = surface(); let window = window(surface)
        defer { surface.canvas.finishEditingTextFrame(save: false); window.close() }
        let point = CGPoint(x: -80, y: -45)
        for trigger in [CardEditTrigger.singleClick, .doubleClick] {
            surface.apply(configuration(board, trigger: trigger)); try await settle(surface)
            surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window))
            #expect(surface.canvas.editingTextFrameID == nil)
            surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window))
            #expect((surface.canvas.editingTextFrameID == text.id) == (trigger == .singleClick))
            surface.canvas.finishEditingTextFrame(save: false)
            if trigger == .doubleClick {
                surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window, clicks: 2))
                surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window, clicks: 2))
                #expect(surface.canvas.editingTextFrameID == text.id)
                surface.canvas.finishEditingTextFrame(save: false)
            }
        }
        surface.apply(configuration(board, trigger: .rightClick))
        #expect(surface.canvas.menu(for: try mouse(.rightMouseDown, at: point, surface: surface, window: window)) == nil)
        #expect(surface.canvas.editingTextFrameID == text.id)
        surface.canvas.finishEditingTextFrame(save: false)
        #expect(surface.canvas.menu(for: try mouse(.rightMouseDown, at: point, surface: surface, window: window, flags: .option)) != nil)
        #expect(surface.canvas.editingTextFrameID == nil)
        surface.apply(configuration(board, trigger: .singleClick))
        let moved = CGPoint(x: point.x + 30, y: point.y + 20)
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window))
        surface.canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: moved, surface: surface, window: window))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: moved, surface: surface, window: window))
        #expect(surface.canvas.editingTextFrameID == nil && surface.canvas.frameBounds[text.id]?.origin == CGPoint(x: -130, y: -50))
        let peer = ClueCard(header: "Group peer", position: MapPoint(x: 230, y: -70))
        let group = ClueBoard(name: "Grouped text", cards: [peer], frames: [text], groups: [ClueGroup(memberIDs: [text.id, peer.id])])
        surface.apply(configuration(group, trigger: .doubleClick))
        surface.canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, surface: surface, window: window, clicks: 2))
        surface.canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, surface: surface, window: window, clicks: 2))
        #expect(surface.canvas.selectedElementIDs == [text.id, peer.id] && surface.canvas.editingTextFrameID == nil)
        surface.apply(configuration(group, trigger: .rightClick))
        #expect(surface.canvas.menu(for: try mouse(.rightMouseDown, at: point, surface: surface, window: window)) != nil)
        #expect(surface.canvas.editingTextFrameID == nil)
    }

    @Test func typingCommitsOnceOnNativeFocusLeaveAndEscapeDiscards() async throws {
        let text = annotation()
        let targetBoard = ClueBoard(name: "Text commit", frames: [text])
        let surface = surface(); let window = window(surface)
        defer { surface.canvas.finishEditingTextFrame(save: false); window.close() }
        var saved: [(UUID, String)] = []
        surface.apply(configuration(targetBoard, commit: { saved.append(($0, $1)) })); try await settle(surface)
        surface.canvas.beginEditingTextFrame(text.id)
        let field = try #require(surface.canvas.textFrameEditor?.textView)
        field.insertText("A directly edited annotation", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(saved.isEmpty && surface.canvas.board?.frames.first?.text == text.text)
        window.makeFirstResponder(surface.canvas)
        #expect(saved.count == 1 && saved.first?.0 == text.id && saved.first?.1 == "A directly edited annotation")
        #expect(surface.canvas.editingTextFrameID == nil)
        surface.canvas.finishEditingTextFrame(save: true)
        #expect(saved.count == 1)
        var changed = text; changed.text = saved[0].1
        surface.apply(configuration(ClueBoard(id: targetBoard.id, name: targetBoard.name, frames: [changed]), commit: { saved.append(($0, $1)) }))
        surface.canvas.beginEditingTextFrame(text.id)
        let cancelField = try #require(surface.canvas.textFrameEditor?.textView)
        cancelField.insertText("Discard this edit", replacementRange: NSRange(location: NSNotFound, length: 0))
        cancelField.cancelOperation(nil)
        #expect(saved.count == 1 && surface.canvas.board?.frames.first?.text == changed.text)
        #expect(surface.canvas.editingTextFrameID == nil)
    }

    @Test func switchingBoardsUsesCapturedDestinationAndDeletionNeverRecreatesText() async throws {
        let original = annotation()
        let board = ClueBoard(name: "Original Board", frames: [original])
        let surface = surface(); let window = window(surface)
        defer { surface.canvas.finishEditingTextFrame(save: false); window.close() }
        var oldWrites: [(UUID, String)] = [], replacementWrites: [(UUID, String)] = []
        surface.apply(configuration(board, commit: { oldWrites.append(($0, $1)) })); try await settle(surface)
        surface.canvas.beginEditingTextFrame(original.id)
        let field = try #require(surface.canvas.textFrameEditor?.textView)
        field.insertText("Stays on its original Board", replacementRange: NSRange(location: NSNotFound, length: 0))
        // Same-Board updates may replace callbacks while the field is open.
        surface.apply(configuration(board, commit: { replacementWrites.append(($0, $1)) }))
        surface.apply(configuration(ClueBoard(name: "Different Board"), commit: { replacementWrites.append(($0, $1)) }))
        #expect(oldWrites.count == 1 && oldWrites.first?.0 == original.id && replacementWrites.isEmpty)
        #expect(surface.canvas.editingTextFrameID == nil)
        surface.apply(configuration(board, commit: { replacementWrites.append(($0, $1)) }))
        surface.canvas.beginEditingTextFrame(original.id)
        let removedField = try #require(surface.canvas.textFrameEditor?.textView)
        removedField.insertText("Must not resurrect", replacementRange: NSRange(location: NSNotFound, length: 0))
        surface.apply(configuration(ClueBoard(id: board.id, name: board.name), commit: { replacementWrites.append(($0, $1)) }))
        CanvasInlineTextEditor.commitAll()
        #expect(replacementWrites.isEmpty && surface.canvas.board?.frames.isEmpty == true)
    }

    @Test func externalTextChangeWinsAndZoomPreservesTheActiveNativeField() async throws {
        let text = annotation()
        let source = ClueBoard(name: "Text refresh", frames: [text])
        let surface = surface(); let window = window(surface)
        defer { surface.canvas.finishEditingTextFrame(save: false); window.close() }
        var saved: [String] = []
        surface.apply(configuration(source, commit: { _, value in saved.append(value) })); try await settle(surface)
        surface.canvas.beginEditingTextFrame(text.id)
        let editor = try #require(surface.canvas.textFrameEditor)
        editor.textView.insertText("Text at a different zoom", replacementRange: NSRange(location: NSNotFound, length: 0))
        surface.setZoom(2); surface.panBy(viewDelta: CGPoint(x: 20, y: 30)); try await settle(surface)
        #expect(surface.canvas.textFrameEditor === editor && editor.textView.string == "Text at a different zoom")
        #expect(editor.textView.font?.pointSize == 32 && editor.frame.width == text.width * 2)
        let point = CGPoint(x: editor.frame.midX, y: editor.frame.midY)
        #expect(surface.canvas.hitTest(point) === editor.textView)
        var external = text; external.text = "External value"
        surface.apply(configuration(ClueBoard(id: source.id, name: source.name, frames: [external]), commit: { _, value in saved.append(value) }))
        #expect(surface.canvas.editingTextFrameID == nil && saved.isEmpty && surface.canvas.board?.frames.first?.text == external.text)
    }

    @Test func localTextUndoDoesNotLeakAndTerminationDrainsFocusedText() async throws {
        let text = annotation()
        let source = ClueBoard(name: "Text undo", frames: [text])
        let surface = surface(); let window = window(surface)
        defer { surface.canvas.finishEditingTextFrame(save: false); window.close() }
        var saved: [String] = []
        surface.apply(configuration(source, commit: { _, value in saved.append(value) })); try await settle(surface)
        surface.canvas.beginEditingTextFrame(text.id)
        let field = try #require(surface.canvas.textFrameEditor?.textView)
        field.insertText("Undo me", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle(surface)
        field.undoManager?.undo()
        #expect(field.string == text.text && saved.isEmpty)
        surface.canvas.finishEditingTextFrame(save: true)
        #expect(saved.isEmpty)
        surface.canvas.beginEditingTextFrame(text.id)
        let fresh = try #require(surface.canvas.textFrameEditor?.textView)
        #expect(fresh.undoManager?.canUndo == false)
        fresh.insertText("Saved before application exit", replacementRange: NSRange(location: NSNotFound, length: 0))
        CanvasInlineTextEditor.commitAll()
        CanvasInlineTextEditor.commitAll()
        #expect(saved == ["Saved before application exit"] && surface.canvas.editingTextFrameID == nil)
    }

    private func annotation() -> ClueFrame {
        ClueFrame(title: "", position: MapPoint(x: -160, y: -70), width: 320, height: 100, shape: .text, text: "Original annotation")
    }
    private func configuration(_ board: ClueBoard, trigger: CardEditTrigger = .singleClick,
                               commit: @escaping (UUID, String) -> Void = { _, _ in }) -> MapCanvasView {
        MapCanvasView(board: board, selectedCardID: nil, selectedConnectionID: nil,
            actions: CanvasActions(selectCard: { _ in }, selectConnection: { _ in }, moveCard: { _, _, _ in }, connect: { _, _, _, _ in },
                editCard: { _ in }, toggleDetails: { _ in }, deleteSelection: {}, paste: { _ in }, dropFiles: { _, _, _ in },
                viewportChanged: { _ in }, visibleCenterChanged: { _ in }, newCard: { _ in },
                updateTextFrame: { id, text, _ in commit(id, text) }),
            cardContent: { _, _ in AnyView(EmptyView()) }, editTrigger: trigger)
    }
    private func surface() -> ClueCanvasScrollView { _ = NSApplication.shared; return ClueCanvasScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800)) }
    private func window(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 1200, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view; return window
    }
    private func settle(_ view: NSView) async throws { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(100)); view.layoutSubtreeIfNeeded() }
    private func mouse(_ type: NSEvent.EventType, at point: CGPoint, surface: ClueCanvasScrollView, window: NSWindow, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: surface.canvas.convert(surface.worldToView(point), to: nil), modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
    }
}
