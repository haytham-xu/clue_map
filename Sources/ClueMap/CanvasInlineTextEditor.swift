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
    private(set) var colorRanges: [TextColorRange] = []
    private var verticalAlignment: FrameTextVerticalAlignment = .center
    private var layingOutText = false

    init(text: String, colorRanges: [TextColorRange] = [], textStyle: TextStyle? = nil,
         identifier: String, finished: @escaping (Bool) -> Void) {
        self.finished = finished
        self.textStyle = textStyle
        self.colorRanges = colorRanges
        super.init(frame: .zero)
        borderType = .noBorder
        drawsBackground = false
        contentView.drawsBackground = false
        hasVerticalScroller = true; autohidesScrollers = true
        scrollerStyle = .overlay
        hasHorizontalScroller = false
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
        applyColorRanges()
        textView.setAccessibilityIdentifier(identifier)
        textView.setAccessibilityLabel(L10n.text("Edit text on canvas"))
        textView.toolTip = "Click outside or press Command-Return to save. Escape cancels."
        textView.finishEditing = { [weak self] save in self?.finish(save: save) }
        documentView = textView
        configure(scale: 1)
        Self.activeEditors.removeAll { $0.value == nil }
        Self.activeEditors.append(WeakEditor(self))
    }
    required init?(coder: NSCoder) { nil }

    func configure(scale: CGFloat, textStyle: TextStyle? = nil,
                   horizontal: FrameTextHorizontalAlignment = .center,
                   vertical: FrameTextVerticalAlignment = .center) {
        let scale = max(0.01, scale)
        if self.scale != scale || self.textStyle != textStyle || textView.font == nil {
            self.scale = scale
            self.textStyle = textStyle
            textView.font = TextStyleResolver.nativeFont(textStyle, size: 16, scale: scale)
            textView.textColor = textStyle?.color.map {
                NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1)
            } ?? .labelColor
            textView.typingAttributes[.foregroundColor] = textView.textColor
            applyColorRanges()
        }
        let alignment = FrameTextLayout.paragraphAlignment(horizontal)
        if textView.alignment != alignment {
            let selectedRanges = textView.selectedRanges
            let undo = textView.undoManager
            undo?.disableUndoRegistration()
            textView.alignment = alignment
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = alignment
            paragraph.lineBreakMode = .byWordWrapping
            textView.textStorage?.addAttribute(.paragraphStyle, value: paragraph,
                range: NSRange(location: 0, length: textView.string.utf16.count))
            textView.typingAttributes[.paragraphStyle] = paragraph
            textView.selectedRanges = selectedRanges
            undo?.enableUndoRegistration()
        }
        verticalAlignment = vertical
        textView.setAccessibilityLabel(L10n.text("Edit text on canvas"))
        textView.toolTip = L10n.text("Click outside or press Command-Return to save. Escape cancels.")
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
    func textDidChange(_ notification: Notification) {
        let length = textView.string.utf16.count
        let baseColor = textStyle?.color.map {
            NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1)
        } ?? .labelColor
        var updated: [TextColorRange] = []
        textView.textStorage?.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: length)) { value, range, _ in
            guard let native = value as? NSColor, let color = TextStyleResolver.connectionColor(native),
                  !Self.sameColor(native, baseColor) else { return }
            if let last = updated.last, last.location + last.length == range.location, last.color == color {
                updated[updated.count - 1].length += range.length
            } else {
                updated.append(TextColorRange(location: range.location, length: range.length, color: color))
            }
        }
        colorRanges = updated
        layoutText()
    }
    func applyColorRanges(_ ranges: [TextColorRange]) {
        colorRanges = ranges
        applyColorRanges()
    }
    func textDidEndEditing(_ notification: Notification) {
        guard !textView.hasMarkedText() else { return }
        finish(save: true)
    }
    override func layout() { super.layout(); layoutText() }

    private func layoutText() {
        guard !layingOutText, contentSize.width > 1, let container = textView.textContainer, let manager = textView.layoutManager else { return }
        layingOutText = true
        defer { layingOutText = false }
        let inset = 16 * scale
        // Changing the inset twice per refresh leaves NSTextView's cached
        // insertion geometry out of sync, particularly after refocusing.
        let viewport = contentSize
        if textView.textContainerInset.width != inset { textView.textContainerInset.width = inset }
        container.containerSize = NSSize(width: max(1, viewport.width - inset * 2), height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let usedHeight = max(textView.font?.pointSize ?? 16 * scale, max(manager.usedRect(for: container).maxY, manager.extraLineFragmentRect.maxY))
        let verticalInset = FrameTextLayout.verticalInset(verticalAlignment,
            availableHeight: viewport.height, textHeight: usedHeight, minimum: 12 * scale)
        if textView.textContainerInset.height != verticalInset { textView.textContainerInset.height = verticalInset }
        let documentHeight = max(viewport.height, usedHeight + verticalInset + 12 * scale)
        let size = NSSize(width: viewport.width, height: documentHeight)
        if textView.frame.size != size { textView.setFrameSize(size) }
        if documentHeight <= viewport.height + 0.5, contentView.bounds.origin != .zero {
            contentView.scroll(to: .zero); reflectScrolledClipView(contentView)
        }
        textView.needsDisplay = true
        textView.updateInsertionPointStateAndRestartTimer(true)
    }

    private func applyColorRanges() {
        guard let storage = textView.textStorage else { return }
        let length = textView.string.utf16.count
        guard length > 0 else { return }
        let selected = textView.selectedRange()
        let undo = textView.undoManager
        undo?.disableUndoRegistration()
        let baseColor = textStyle?.color.map {
            NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1)
        } ?? .labelColor
        storage.addAttribute(.foregroundColor, value: baseColor, range: NSRange(location: 0, length: length))
        for range in colorRanges where range.fits(utf16Length: length) {
            storage.addAttribute(.foregroundColor,
                value: NSColor(srgbRed: range.color.red, green: range.color.green, blue: range.color.blue, alpha: 1),
                range: NSRange(location: range.location, length: range.length))
        }
        textView.typingAttributes[.foregroundColor] = baseColor
        textView.setSelectedRange(NSRange(location: min(selected.location, length),
            length: min(selected.length, max(0, length - min(selected.location, length)))))
        undo?.enableUndoRegistration()
    }

    private static func sameColor(_ lhs: NSColor, _ rhs: NSColor) -> Bool {
        guard let a = lhs.usingColorSpace(.sRGB), let b = rhs.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.005
            && abs(a.greenComponent - b.greenComponent) < 0.005
            && abs(a.blueComponent - b.blueComponent) < 0.005
    }
}
