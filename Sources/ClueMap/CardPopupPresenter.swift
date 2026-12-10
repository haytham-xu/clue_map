import AppKit
import SwiftUI

struct CardPopupPresenter: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store: AppStore

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }
    func makeNSView(context: Context) -> NSView {
        let view = WindowObserverView()
        view.didAttach = { [weak coordinator = context.coordinator] window in coordinator?.update(owner: window) }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.update(owner: view.window)
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.close() }

    private final class WindowObserverView: NSView {
        var didAttach: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { didAttach?(window) }
        }
    }

    @MainActor final class Coordinator: NSObject, NSWindowDelegate {
        let store: AppStore
        var panel: NSPanel?
        var reference: EditorRequest?
        var monitor: Any?
        var appliedSettings: CardEditorWindowSettings?
        var appliedOwnerSize: CGSize?

        init(store: AppStore) { self.store = store }

        func update(owner: NSWindow? = nil) {
            guard let request = store.editor, store.mode == .whiteboard, !store.isSettingsVisible, !store.isClosing else {
                close()
                return
            }
            guard let owner else { return }
            if reference?.reference != request.reference {
                close()
                let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 730),
                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                panel.title = L10n.text("Card editor")
                panel.setAccessibilityLabel(L10n.text("Card editor"))
                panel.identifier = NSUserInterfaceItemIdentifier("clue-map-card-editor-window")
                panel.isReleasedWhenClosed = false
                panel.hidesOnDeactivate = false
                panel.minSize = NSSize(width: 720, height: 500)
                panel.delegate = self
                self.panel = panel
                reference = request
                let size = store.cardEditorWindowSettings.size(relativeTo: owner.contentLayoutRect.size)
                panel.setContentSize(size)
                panel.setFrameOrigin(NSPoint(x: owner.frame.midX - panel.frame.width / 2,
                    y: owner.frame.midY - panel.frame.height / 2))
                appliedSettings = store.cardEditorWindowSettings
                appliedOwnerSize = owner.contentLayoutRect.size
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak owner] event in
                    guard let self, let panel = self.panel, panel.attachedSheet == nil,
                          let window = event.window, window !== panel,
                          window.sheetParent !== panel, window === owner else { return event }
                    self.store.closeCardPopup()
                    self.close()
                    return event
                }
            }
            guard let panel else { return }
            if appliedSettings != store.cardEditorWindowSettings || appliedOwnerSize != owner.contentLayoutRect.size {
                panel.setContentSize(store.cardEditorWindowSettings.size(relativeTo: owner.contentLayoutRect.size))
                appliedSettings = store.cardEditorWindowSettings
                appliedOwnerSize = owner.contentLayoutRect.size
            }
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
            appliedSettings = nil
            appliedOwnerSize = nil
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
