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
    var colorRanges: Binding<[TextColorRange]> = .constant([])
    var selectedRange: Binding<NSRange>? = nil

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
            if let color = textStyle?.color {
                let native = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
                view.typingAttributes[.foregroundColor] = native
            } else {
                view.typingAttributes[.foregroundColor] = NSColor.labelColor
            }
            if view.string != text {
                view.string = text
                let length = view.string.utf16.count
                let location = min(selection.location, length)
                view.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
            }
            context.coordinator.apply(colorRanges: colorRanges.wrappedValue, to: view, base: textStyle?.color)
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
        private var isApplyingColors = false
        private var appliedTextColorRanges: [TextColorRange] = []
        private var appliedBaseColor: ConnectionColor?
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
            if !isApplyingColors {
                let base = parent.textStyle?.color
                let defaultColor = base.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) } ?? NSColor.labelColor
                var runs: [TextColorRange] = []
                view.textStorage?.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: view.string.utf16.count)) { value, range, _ in
                    guard let native = value as? NSColor, let color = TextStyleResolver.connectionColor(native),
                          !Self.sameColor(native, defaultColor) else { return }
                    runs.append(TextColorRange(location: range.location, length: range.length, color: color))
                }
                if parent.colorRanges.wrappedValue != runs {
                    parent.colorRanges.wrappedValue = runs
                    appliedTextColorRanges = runs
                }
            }
            view.enclosingScrollView?.invalidateIntrinsicContentSize()
            view.enclosingScrollView?.needsLayout = true
        }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.selectedRange?.wrappedValue = view.selectedRange()
        }
        func apply(colorRanges: [TextColorRange], to view: NSTextView, base: ConnectionColor?) {
            guard colorRanges != appliedTextColorRanges || base != appliedBaseColor else { return }
            let selected = view.selectedRange()
            let undo = view.undoManager
            undo?.disableUndoRegistration()
            isApplyingColors = true
            let length = view.string.utf16.count
            let baseColor = base.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) } ?? NSColor.labelColor
            if length > 0 {
                let full = NSRange(location: 0, length: length)
                view.textStorage?.addAttribute(.foregroundColor, value: baseColor, range: full)
                for range in colorRanges where range.fits(utf16Length: length) {
                    view.textStorage?.addAttribute(.foregroundColor,
                        value: NSColor(srgbRed: range.color.red, green: range.color.green, blue: range.color.blue, alpha: 1),
                        range: NSRange(location: range.location, length: range.length))
                }
            }
            view.typingAttributes[.foregroundColor] = baseColor
            view.setSelectedRange(NSRange(location: min(selected.location, length), length: min(selected.length, max(0, length - min(selected.location, length)))))
            isApplyingColors = false
            undo?.enableUndoRegistration()
            appliedTextColorRanges = colorRanges
            appliedBaseColor = base
        }
        private static func sameColor(_ lhs: NSColor, _ rhs: NSColor) -> Bool {
            guard let a = lhs.usingColorSpace(.sRGB), let b = rhs.usingColorSpace(.sRGB) else { return false }
            return abs(a.redComponent - b.redComponent) < 0.005 && abs(a.greenComponent - b.greenComponent) < 0.005
                && abs(a.blueComponent - b.blueComponent) < 0.005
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
