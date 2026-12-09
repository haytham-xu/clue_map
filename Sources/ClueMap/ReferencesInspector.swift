import ClueMapCore
import SwiftUI

struct ReferencesInspector: View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store: AppStore
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.text("References")).font(.system(size: 15, weight: .semibold))
                Spacer()
                if !store.isInspectorPinned {
                    PanelIconButton(symbol: "xmark", label: L10n.text("Close references"), identifier: "clue-map-references-close", action: store.closeReferencesInspector)
                        .frame(width: 24, height: 24)
                }
            }.padding(18)
            Divider()
            if let board = store.currentBoard {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        sectionTitle("Board", subtitle: board.name)
                        TextStyleControls(title: L10n.text("References font"), style: Binding(
                            get: { store.workspace.boards.first { $0.id == board.id }?.referencesTextStyle },
                            set: { store.setBoardReferencesTextStyle(board.id, style: $0) }), defaultSize: 15,
                            identifierPrefix: "clue-map-board-references-font-" + board.id.uuidString)
                        GrowingNoteTextEditor(text: Binding(get: { store.workspace.boards.first { $0.id == board.id }?.references ?? "" },
                            set: { store.setBoardReferences(board.id, text: $0) }), identifier: "clue-map-board-references-" + board.id.uuidString,
                            textStyle: board.referencesTextStyle)
                            .fixedSize(horizontal: false, vertical: true).padding(8)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                        Divider()
                        Text(L10n.text("Cards")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(board.cards) { card in
                            let reference = NoteID(boardID: board.id, cardID: card.id)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(card.header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.text("Untitled note") : card.header)
                                        .font(.system(size: 12, weight: .medium)).lineLimit(2)
                                    Spacer()
                                    Button { store.editCard(card.id) } label: { Image(systemName: "square.and.pencil") }
                                        .buttonStyle(.borderless).help(L10n.text("Edit card"))
                                }
                                TextStyleControls(title: L10n.text("References font"), style: Binding(
                                    get: { store.workspace.boards.first { $0.id == reference.boardID }?.cards.first { $0.id == reference.cardID }?.referencesTextStyle },
                                    set: { store.setCardReferencesTextStyle(reference, style: $0) }), defaultSize: 15,
                                    identifierPrefix: "clue-map-card-references-font-" + card.id.uuidString)
                                GrowingNoteTextEditor(text: Binding(get: { store.workspace.boards.first { $0.id == reference.boardID }?.cards.first { $0.id == reference.cardID }?.references ?? "" },
                                    set: { store.setCardReferences(reference, text: $0) }),
                                    identifier: "clue-map-card-references-" + card.id.uuidString, textStyle: card.referencesTextStyle)
                                    .fixedSize(horizontal: false, vertical: true).padding(8)
                                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }.padding(18)
                }.id(board.id)
            }
        }.background(Color(nsColor: .windowBackgroundColor))
            .accessibilityIdentifier("clue-map-references-inspector")
            .onDisappear { store.finishReferencesEditing() }
    }
    private func sectionTitle(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .semibold))
            Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
