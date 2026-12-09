import AppKit
import SwiftUI

struct CardPopupPresenter: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store: AppStore

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.update()
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.close() }

    @MainActor final class Coordinator: NSObject, NSWindowDelegate {
        let store: AppStore
        var panel: NSPanel?
        var reference: EditorRequest?
        var monitor: Any?

        init(store: AppStore) { self.store = store }

        func update() {
            guard let request = store.editor, store.mode == .whiteboard, !store.isClosing else {
                close()
                return
            }
            if reference?.reference != request.reference {
                close()
                let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 730),
                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                panel.title = L10n.text("Card editor")
                panel.setAccessibilityLabel(L10n.text("Card editor"))
                panel.identifier = NSUserInterfaceItemIdentifier("clue-map-card-editor-window")
                panel.isReleasedWhenClosed = false
                panel.minSize = NSSize(width: 720, height: 500)
                panel.delegate = self
                self.panel = panel
                reference = request
                panel.center()
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                    guard let self, let panel = self.panel, panel.attachedSheet == nil,
                          let window = event.window, window !== panel,
                          window.sheetParent !== panel, Self.isOutsideDocumentWindow(window) else { return event }
                    self.store.closeCardPopup()
                    self.close()
                    return event
                }
            }
            guard let panel else { return }
            panel.title = L10n.text("Card editor")
            panel.setAccessibilityLabel(L10n.text("Card editor"))
            if !(panel.contentView is NSHostingView<PopupContent>) {
                panel.contentView = NSHostingView(rootView: PopupContent(store: store, request: request))
            }
            if !panel.isVisible { panel.makeKeyAndOrderFront(nil) }
        }

        static func isOutsideDocumentWindow(_ window: NSWindow) -> Bool {
            window.level == .normal && !(window is NSPanel)
                && window.styleMask.contains(.titled) && window.contentView != nil
                && window.frame.width > 200 && window.frame.height > 200
                && NSApp.windows.contains(where: { $0 === window })
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            store.closeCardPopup()
            close()
            return false
        }

        func close() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            panel?.delegate = nil
            panel?.orderOut(nil)
            panel?.close()
            panel = nil
            reference = nil
        }
    }

    private struct PopupContent: View {
    @ObservedObject private var localization = AppLocalization.shared
        @ObservedObject var store: AppStore
        let request: EditorRequest

        var body: some View {
            if let card = store.card(for: request.reference) {
                CardEditor(card: card, assets: store.assets,
                    save: { store.saveCard($0, in: request.boardID) },
                    reportError: { store.errorMessage = $0 }, linkPreviews: store.linkPreviews,
                    presentation: .popup, namespace: store.noteNamespace(for: request.reference),
                    synchronizationRevision: store.undoRevision, folders: store.workspace.boards,
                    location: request.reference,
                    editorSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3, geometryEdits: $4) },
                    headerPlaceholder: request.headerPlaceholder, maximumBlockHeight: store.maximumEditorBlockHeight)
                    .id(request.reference)
            }
        }
    }
}
