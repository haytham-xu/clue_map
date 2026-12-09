import AppKit
import ClueMapCore
import SwiftUI

/// The note page owns scrolling; this plain text view grows with its content.
/// Stable native identity keeps text selection, IME composition and undo intact.
struct GrowingNoteTextEditor: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    @Binding var text: String
    let identifier: String
    var requestsFocus = false
    var didFocus: (() -> Void)? = nil
    var textStyle: TextStyle? = nil
    var defaultFontSize: CGFloat = 15
    var accessibilityLabel = "Note text"

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> GrowingTextView {
        let view = GrowingTextView()
        view.delegate = context.coordinator
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isEditable = true
        view.isSelectable = true
        view.drawsBackground = false
        view.textColor = .labelColor
        let font = TextStyleResolver.nativeFont(textStyle, size: defaultFontSize)
        view.font = font
        view.textContainerInset = NSSize(width: 3, height: 5)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.heightTracksTextView = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        view.defaultParagraphStyle = paragraph
        view.typingAttributes = [.font: font, .foregroundColor: NSColor.labelColor,
                                 .paragraphStyle: paragraph]
        view.string = text
        view.didFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.didFocus?() }
        view.attached = { [weak coordinator = context.coordinator, weak view] in
            if let view { coordinator?.requestFocus(view) }
        }
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: GrowingTextView, context: Context) {
        context.coordinator.parent = self
        view.identifier = NSUserInterfaceItemIdentifier(identifier)
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityLabel(accessibilityLabel)
        let font = TextStyleResolver.nativeFont(textStyle, size: defaultFontSize)
        if view.font != font, !view.hasMarkedText() {
            let selected = view.selectedRange()
            view.font = font
            view.typingAttributes[.font] = font
            view.setSelectedRange(selected)
            view.invalidateIntrinsicContentSize()
            view.needsLayout = true
        }
        if view.string != text, !view.hasMarkedText() {
            let selected = view.selectedRange()
            view.string = text
            let length = (text as NSString).length
            let location = min(selected.location, length)
            view.setSelectedRange(NSRange(location: location, length: min(selected.length, length - location)))
            view.invalidateIntrinsicContentSize()
        }
        if !requestsFocus { context.coordinator.didRequestFocus = false }
        else { context.coordinator.requestFocus(view) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: GrowingTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? (nsView.bounds.width > 1 ? nsView.bounds.width : 200)
        return CGSize(width: width, height: nsView.contentHeight(for: width))
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: GrowingNoteTextEditor
        var didRequestFocus = false
        init(parent: GrowingNoteTextEditor) { self.parent = parent }
        func requestFocus(_ view: GrowingTextView) {
            guard parent.requestsFocus, !didRequestFocus, view.window != nil else { return }
            didRequestFocus = true
            Task { @MainActor [weak self, weak view] in
                guard let self, self.parent.requestsFocus, let view, let window = view.window else { return }
                window.makeFirstResponder(view)
            }
        }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? GrowingTextView else { return }
            parent.text = view.string
            view.invalidateIntrinsicContentSize()
            view.needsLayout = true
        }
    }

    @MainActor final class GrowingTextView: NSTextView {
        private let localUndoManager = UndoManager()
        override var undoManager: UndoManager? { localUndoManager }
        var didFocus: (() -> Void)?
        var attached: (() -> Void)?
        private var layoutWidth: CGFloat = 0
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { attached?() }
            else { localUndoManager.removeAllActions() }
        }
        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: contentHeight(for: bounds.width > 1 ? bounds.width : 200))
        }
        func contentHeight(for width: CGFloat) -> CGFloat {
            guard width.isFinite, width > 1, let textContainer, let layoutManager else { return 75 }
            let containerWidth = max(1, width - textContainerInset.width * 2)
            if abs(textContainer.containerSize.width - containerWidth) > 0.5 {
                textContainer.containerSize = NSSize(width: containerWidth, height: CGFloat.greatestFiniteMagnitude)
            }
            layoutManager.ensureLayout(for: textContainer)
            let height = max(75, ceil(max(layoutManager.usedRect(for: textContainer).maxY, layoutManager.extraLineFragmentRect.maxY) + textContainerInset.height * 2 + 3))
            // SwiftUI probes several widths while resolving a split. A probe
            // must not leave the visible text laid out for a rejected width.
            if bounds.width > 1, abs(bounds.width - width) > 0.5 {
                textContainer.containerSize = NSSize(width: max(1, bounds.width - textContainerInset.width * 2),
                                                     height: CGFloat.greatestFiniteMagnitude)
                layoutManager.ensureLayout(for: textContainer)
            }
            return height
        }
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            guard newSize.width > 1, abs(layoutWidth - newSize.width) > 0.5 else { return }
            layoutWidth = newSize.width
            _ = contentHeight(for: newSize.width)
            invalidateIntrinsicContentSize()
        }
        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted { didFocus?() }
            return accepted
        }
    }
}
