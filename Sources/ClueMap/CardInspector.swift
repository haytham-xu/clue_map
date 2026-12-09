import ClueMapCore
import SwiftUI

struct CardInspector: View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store: AppStore
    let request: EditorRequest
    var presentation: CardEditorPresentation = .layout

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.text("Card")).font(.system(size: 15, weight: .semibold))
                Spacer()
                if !store.isInspectorPinned {
                    PanelIconButton(symbol: "xmark", label: L10n.text("Close card inspector"),
                        identifier: "clue-map-card-inspector-close", action: store.closeProperties)
                        .frame(width: 24, height: 24)
                }
            }.padding(18)
            Divider()
            if let card = store.card(for: request.reference) {
                CardEditor(card: card, assets: store.assets,
                    save: { store.saveCard($0, in: request.boardID) },
                    reportError: { store.errorMessage = $0 }, linkPreviews: store.linkPreviews,
                    presentation: presentation, namespace: store.noteNamespace(for: request.reference),
                    synchronizationRevision: store.undoRevision,
                    folders: store.workspace.boards, location: request.reference,
                    editorSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3, geometryEdits: $4) },
                    headerPlaceholder: request.headerPlaceholder, maximumBlockHeight: store.maximumEditorBlockHeight)
                    .id(request.reference)
            }
        }.background(Color(nsColor: .windowBackgroundColor))
            .accessibilityIdentifier("clue-map-card-inspector")
    }
}
