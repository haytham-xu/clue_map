import AppKit
import SwiftUI

struct NativeNameField: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    @Binding var text: String
    @Environment(\.isEnabled) private var enabled
    let identifier: String
    let placeholder: String
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isEditable = true; field.isSelectable = true; field.isBezeled = true
        field.bezelStyle = .roundedBezel; field.font = .systemFont(ofSize: 13)
        field.usesSingleLineMode = true; field.delegate = context.coordinator
        updateNSView(field, context: context)
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = L10n.text(placeholder); field.isEnabled = enabled
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityIdentifier(identifier); field.setAccessibilityLabel(L10n.text("Frame name"))
    }
    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { text.wrappedValue = field.stringValue }
        }
    }
}

struct NativePropertyButton: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    @Environment(\.isEnabled) private var enabled
    let identifier: String
    let label: String
    let selected: Bool
    let action: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.press))
        button.isTransparent = true
        updateNSView(button, context: context)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action; button.isEnabled = enabled
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier); button.setAccessibilityLabel(L10n.text(label))
        button.setAccessibilityValue(L10n.text(selected ? "Selected" : "Not selected"))
        button.toolTip = L10n.text(label)
    }
    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func press() { action() }
    }
}

struct ToolbarActionButton: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    @Environment(\.isEnabled) private var enabled
    let title: String
    let symbol: String
    let identifier: String
    let showsTitle: Bool
    var primary = false
    let action: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.press))
        button.bezelStyle = .rounded; button.font = .systemFont(ofSize: 12, weight: .medium)
        updateNSView(button, context: context)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.title = showsTitle ? L10n.text(title) : ""
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.imagePosition = showsTitle ? .imageLeading : .imageOnly
        let filled = primary && showsTitle
        button.isBordered = filled; button.bezelColor = filled ? MapTheme.accentNS : nil
        button.contentTintColor = filled ? .white : MapTheme.accentNS
        button.isEnabled = enabled
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier); button.setAccessibilityLabel(L10n.text(title))
        button.toolTip = L10n.text(title)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width,
               height: proposal.height ?? nsView.intrinsicContentSize.height)
    }
    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func press() { action() }
    }
}
