import AppKit
import SwiftUI

struct InlineBoardNameField: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    @Binding var text: String
    let identifier: String
    let commit: () -> Void
    let cancel: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeNSView(context: Context) -> NameField {
        let field = NameField()
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 12)
        field.bezelStyle = .roundedBezel
        field.isEditable = true; field.isSelectable = true
        field.attached = { [weak field, weak coordinator = context.coordinator] in
            if let field { coordinator?.focus(field) }
        }
        updateNSView(field, context: context)
        return field
    }
    func updateNSView(_ field: NameField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text, field.currentEditor() == nil { field.stringValue = text }
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityIdentifier(identifier); field.setAccessibilityLabel(L10n.text("Board name"))
        context.coordinator.focus(field)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NameField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 140, height: 25)
    }
    final class NameField: NSTextField {
        var attached: (() -> Void)?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { attached?() } }
    }
    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineBoardNameField
        private var requestedFocus = false
        init(parent: InlineBoardNameField) { self.parent = parent }
        func focus(_ field: NSTextField) {
            guard !requestedFocus, field.window != nil else { return }
            requestedFocus = true
            Task { @MainActor [weak field] in
                guard let field else { return }
                field.selectText(nil)
            }
        }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }
        func controlTextDidEndEditing(_ notification: Notification) { parent.commit() }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) { parent.cancel(); return true }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) || commandSelector == #selector(NSResponder.insertTab(_:)) {
                parent.commit(); return true
            }
            return false
        }
    }
}
