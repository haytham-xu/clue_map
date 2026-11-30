import AppKit
import ClueMapCore

/// A temporary native field edits an annotation without changing its stored
/// value until it finishes. Each field owns its own text undo history.
@MainActor
final class CanvasInlineTextEditor: NSScrollView, NSTextViewDelegate {
    private final class WeakEditor {
        weak var value: CanvasInlineTextEditor?
        init(_ value: CanvasInlineTextEditor) { self.value = value }
    }
    private static var activeEditors: [WeakEditor] = []
    static func commitAll() {
        activeEditors = activeEditors.filter { $0.value != nil }
        for editor in activeEditors.compactMap(\.value) { editor.finish(save: true) }
    }

    final class TextView: NSTextView {
        private let localUndoManager = UndoManager()
        var finishEditing: ((Bool) -> Void)?
        override var undoManager: UndoManager? { localUndoManager }
        override func cancelOperation(_ sender: Any?) { finishEditing?(false) }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36, event.modifierFlags.contains(.command) { finishEditing?(true); return }
            if event.keyCode == 53 { finishEditing?(false); return }
            super.keyDown(with: event)
        }
    }

    let textView = TextView(frame: .zero)
    private let finished: (Bool) -> Void
    private var closed = false
    private var scale: CGFloat = 0
    private var textStyle: TextStyle?
    private var layingOutText = false

    init(text: String, identifier: String, finished: @escaping (Bool) -> Void) {
        self.finished = finished
        super.init(frame: .zero)
        borderType = .noBorder
        drawsBackground = true; backgroundColor = .controlBackgroundColor
        hasVerticalScroller = true; autohidesScrollers = true
        hasHorizontalScroller = false
        wantsLayer = true
        layer?.cornerRadius = 5; layer?.borderWidth = 1
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        textView.isRichText = false; textView.isEditable = true; textView.isSelectable = true
        textView.allowsUndo = true; textView.drawsBackground = false
        textView.isVerticallyResizable = true; textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.heightTracksTextView = false
        textView.delegate = self
        textView.alignment = .center
        textView.string = text
        textView.setAccessibilityIdentifier(identifier)
        textView.setAccessibilityLabel("Edit text on canvas")
        textView.toolTip = "Click outside or press Command-Return to save. Escape cancels."
        textView.finishEditing = { [weak self] save in self?.finish(save: save) }
        documentView = textView
        configure(scale: 1)
        Self.activeEditors.removeAll { $0.value == nil }
        Self.activeEditors.append(WeakEditor(self))
    }
    required init?(coder: NSCoder) { nil }

    func configure(scale: CGFloat, textStyle: TextStyle? = nil) {
        let scale = max(0.01, scale)
        if self.scale != scale || self.textStyle != textStyle || textView.font == nil {
            self.scale = scale
            self.textStyle = textStyle
            textView.font = TextStyleResolver.nativeFont(textStyle, size: 16, scale: scale)
            textView.textColor = .labelColor
        }
        layoutText()
    }
    func focusAndSelectAll() {
        window?.makeFirstResponder(textView)
        textView.selectAll(nil)
    }
    func invalidate() { closed = true; textView.undoManager?.removeAllActions() }
    func finish(save: Bool) {
        guard !closed else { return }
        closed = true; finished(save)
    }
    func textDidChange(_ notification: Notification) { layoutText() }
    func textDidEndEditing(_ notification: Notification) { finish(save: true) }
    override func layout() { super.layout(); layoutText() }

    private func layoutText() {
        guard !layingOutText, contentSize.width > 1, let container = textView.textContainer, let manager = textView.layoutManager else { return }
        layingOutText = true
        defer { layingOutText = false }
        let inset = 16 * scale
        textView.textContainerInset = NSSize(width: inset, height: 12 * scale)
        container.containerSize = NSSize(width: max(1, contentSize.width - inset * 2), height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let usedHeight = max(textView.font?.pointSize ?? 16 * scale, manager.usedRect(for: container).height)
        let verticalInset = max(12 * scale, (contentSize.height - usedHeight) / 2)
        textView.textContainerInset.height = verticalInset
        let documentHeight = max(contentSize.height, usedHeight + verticalInset * 2)
        let size = NSSize(width: contentSize.width, height: documentHeight)
        if textView.frame.size != size { textView.setFrameSize(size) }
    }
}
