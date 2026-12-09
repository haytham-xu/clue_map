import AppKit
import ClueMapCore
import SwiftUI

/// A stable native input client grows until the configured limit. Layout and
/// autosave echoes never replace its marked text, selection or local Undo.
struct GrowingCardTextEditor: NSViewRepresentable {
    @Binding var text: String
    let identifier: String
    var maximumHeight: CGFloat = 400
    var requestsFocus = false
    var didFocus: (() -> Void)?
    var textStyle: TextStyle?
    var monospaced = false
    var defaultFontSize: CGFloat = 13

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> EditorScrollView {
        let scroll = EditorScrollView()
        let view = scroll.input
        view.delegate = context.coordinator
        view.isRichText = false; view.importsGraphics = false
        view.allowsUndo = true; view.drawsBackground = false
        view.isHorizontallyResizable = false; view.isVerticallyResizable = true
        view.textContainerInset = NSSize(width: 3, height: 5)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.heightTracksTextView = false
        view.string = text
        view.didFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.didFocus?() }
        view.attached = { [weak coordinator = context.coordinator, weak view] in
            if let view { coordinator?.requestFocus(view) }
        }
        updateNSView(scroll, context: context)
        return scroll
    }
    func updateNSView(_ scroll: EditorScrollView, context: Context) {
        context.coordinator.parent = self
        let view = scroll.input
        view.identifier = NSUserInterfaceItemIdentifier(identifier)
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityLabel(L10n.text("Text"))
        let font = TextStyleResolver.nativeFont(textStyle, size: defaultFontSize, monospaced: monospaced)
        if !view.hasMarkedText() {
            let selection = view.selectedRange()
            if view.font != font {
                view.font = font; view.typingAttributes[.font] = font
                view.setSelectedRange(selection)
            }
            if view.string != text {
                view.string = text
                let length = view.string.utf16.count
                let location = min(selection.location, length)
                view.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
            }
        }
        scroll.maximumHeight = maximumHeight
        scroll.needsLayout = true; scroll.invalidateIntrinsicContentSize()
        if !requestsFocus { context.coordinator.didRequestFocus = false }
        else { context.coordinator.requestFocus(view) }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: EditorScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? max(200, nsView.bounds.width)
        return CGSize(width: width, height: min(maximumHeight, nsView.input.contentHeight(for: width)))
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: GrowingCardTextEditor
        var didRequestFocus = false
        init(_ parent: GrowingCardTextEditor) { self.parent = parent }
        func requestFocus(_ view: NSTextView) {
            guard parent.requestsFocus, !didRequestFocus, let window = view.window else { return }
            didRequestFocus = true
            // Synchronous focus cannot arrive after the first IME keystroke.
            if window.firstResponder !== view { window.makeFirstResponder(view) }
        }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            // Preserve the complete input-client buffer, including composition,
            // for outside saves. updateNSView never writes back into marked text.
            if parent.text != view.string { parent.text = view.string }
            view.enclosingScrollView?.invalidateIntrinsicContentSize()
            view.enclosingScrollView?.needsLayout = true
        }
    }
    @MainActor final class EditorScrollView: NSScrollView {
        let input = GrowingNoteTextEditor.GrowingTextView()
        var maximumHeight: CGFloat = 400
        private var layingOut = false
        override init(frame: NSRect) {
            super.init(frame: frame)
            borderType = .noBorder; drawsBackground = false
            contentView.drawsBackground = false
            hasVerticalScroller = true; autohidesScrollers = true
            scrollerStyle = .overlay; hasHorizontalScroller = false
            documentView = input
        }
        required init?(coder: NSCoder) { nil }
        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: min(maximumHeight, input.contentHeight(for: max(1, bounds.width))))
        }
        override func layout() {
            super.layout()
            guard !layingOut, contentSize.width > 1 else { return }
            layingOut = true
            defer { layingOut = false }
            let size = NSSize(width: contentSize.width, height: max(contentSize.height, input.contentHeight(for: contentSize.width)))
            if input.frame.size != size { input.setFrameSize(size) }
            if size.height <= contentSize.height + 0.5, contentView.bounds.origin != .zero {
                contentView.scroll(to: .zero); reflectScrolledClipView(contentView)
            }
        }
    }
}
