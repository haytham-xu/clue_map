import AppKit
import ClueMapCore
import SwiftUI

/// A nonmodal native editor stays open while its own media picker is presented.
struct CardEditorPresenter: NSViewRepresentable {
    @ObservedObject var store: AppStore

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }
    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.attached = { [weak view, weak coordinator = context.coordinator] in
            if let view { coordinator?.update(anchor: view) }
        }
        return view
    }
    func updateNSView(_ view: AnchorView, context: Context) {
        context.coordinator.store = store
        context.coordinator.update(anchor: view)
    }
    static func dismantleNSView(_ view: AnchorView, coordinator: Coordinator) { coordinator.cleanup() }

    final class AnchorView: NSView {
        var attached: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { attached?() } }
    }
    private final class EditorPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    @MainActor final class Coordinator: NSObject, NSWindowDelegate {
        var store: AppStore
        private var panel: EditorPanel?
        private var cardReference: NoteID?
        private var monitor: Any?
        private var deactivation: NSObjectProtocol?

        init(store: AppStore) { self.store = store }

        func update(anchor: NSView) {
            guard let parent = anchor.window else { return }
            guard !store.isClosing, let request = store.editor else { closeEditor(); return }
            if panel?.isVisible == true, cardReference == request.reference { return }
            closeEditor()
            let reference = request.reference
            cardReference = reference
            let screen = parent.screen?.visibleFrame ?? parent.frame
            let size = CGSize(width: min(1080, max(640, screen.width - 32)),
                              height: min(730, max(320, screen.height - 24)))
            let center = CGPoint(x: parent.frame.midX, y: parent.frame.midY)
            let origin = CGPoint(x: min(max(screen.minX, center.x - size.width / 2), screen.maxX - size.width),
                                 y: min(max(screen.minY, center.y - size.height / 2), screen.maxY - size.height))
            let editor = EditorPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless],
                                     backing: .buffered, defer: false)
            editor.isReleasedWhenClosed = false
            editor.isFloatingPanel = true
            editor.hidesOnDeactivate = false
            editor.hasShadow = true
            editor.backgroundColor = .windowBackgroundColor
            editor.delegate = self
            editor.setAccessibilityLabel("Card editor")
            let hosting = NSHostingView(rootView: PresentedCardEditor(store: store, request: request, size: size,
                close: { [weak self] in self?.dismissEditor() }))
            hosting.wantsLayer = true
            hosting.layer?.cornerRadius = 14
            hosting.layer?.masksToBounds = true
            editor.contentView = hosting
            panel = editor
            editor.makeKeyAndOrderFront(nil)
            installMonitoring()
        }

        private func installMonitoring() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
                guard let self, let panel = self.panel, panel.isVisible else { return event }
                if event.type == .keyDown {
                    if event.keyCode == 53, NSApp.modalWindow == nil, panel.attachedSheet == nil {
                        self.dismissEditor(); return nil
                    }
                    return event
                }
                guard let target = event.window else { return event }
                var ancestor: NSWindow? = target
                while let window = ancestor {
                    if window === panel { return event }
                    ancestor = window.sheetParent ?? window.parent
                }
                if NSApp.modalWindow != nil || panel.attachedSheet != nil { return event }
                self.dismissEditor()
                return event
            }
            deactivation = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.panel?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
                    self.dismissEditor()
                }
            }
        }

        private func dismissEditor() {
            let previous = cardReference
            if let previous { CardDraftSession.requestSave(cardID: previous.cardID, namespace: store.noteNamespace(for: previous)) }
            if store.editor?.reference == previous { store.editor = nil }
            closeEditor()
        }

        private func closeEditor() {
            guard let panel else { return }
            self.panel = nil
            let previous = cardReference
            cardReference = nil
            panel.delegate = nil
            panel.close()
            if let previous { CardDraftSession.requestSave(cardID: previous.cardID, namespace: store.noteNamespace(for: previous)) }
        }

        func windowWillClose(_ notification: Notification) { dismissEditor() }
        func cleanup() {
            closeEditor()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if let deactivation { NotificationCenter.default.removeObserver(deactivation) }
            deactivation = nil
        }
    }
}

private struct PresentedCardEditor: View {
    @ObservedObject var store: AppStore
    let request: EditorRequest
    let size: CGSize
    let close: () -> Void

    var body: some View {
        CardEditor(card: request.card, assets: store.assets,
            save: { store.saveCard($0, in: request.boardID) }, reportError: { store.errorMessage = $0 },
            close: close, height: size.height, linkPreviews: store.linkPreviews,
            namespace: store.noteNamespace(for: request.reference), folders: store.workspace.boards,
            location: request.reference,
            folderSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3) },
            editorSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3, geometryEdits: $4) },
            headerPlaceholder: request.headerPlaceholder)
            .frame(width: size.width, height: size.height)
    }
}
