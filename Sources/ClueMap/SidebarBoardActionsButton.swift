import AppKit
import SwiftUI

struct SidebarBoardActionsButton: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    let boardName: String
    let identifier: String
    let rename: () -> Void
    let showReferences: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(rename: rename, showReferences: showReferences) }
    func makeNSView(context: Context) -> NSButton {
        let image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Board actions") ?? NSImage()
        let button = NSButton(image: image, target: context.coordinator, action: #selector(Coordinator.openMenu(_:)))
        button.isBordered = false
        let menu = NSMenu()
        for (title, action) in [("Rename", #selector(Coordinator.renameBoard)), ("References", #selector(Coordinator.openReferences))] {
            let item = NSMenuItem(title: L10n.text(title), action: action, keyEquivalent: "")
            item.target = context.coordinator; menu.addItem(item)
        }
        button.menu = menu
        updateNSView(button, context: context)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.rename = rename; context.coordinator.showReferences = showReferences
        button.menu?.items.first?.title = L10n.text("Rename")
        button.menu?.items.last?.title = L10n.text("References")
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(L10n.format("Board actions for %@", boardName))
        button.toolTip = L10n.text("Board actions")
    }
    @MainActor final class Coordinator: NSObject {
        var rename: () -> Void
        var showReferences: () -> Void
        init(rename: @escaping () -> Void, showReferences: @escaping () -> Void) { self.rename = rename; self.showReferences = showReferences }
        @objc func openMenu(_ button: NSButton) { button.menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button) }
        @objc func renameBoard() { rename() }
        @objc func openReferences() { showReferences() }
    }
}
