import ClueMapCore
import SwiftUI

struct ReferencesInspector: View {
    @ObservedObject var store: AppStore
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("References").font(.system(size: 15, weight: .semibold))
                Spacer()
                PanelIconButton(symbol: "xmark", label: "Close references", identifier: "clue-map-references-close", action: store.closeReferencesInspector)
                    .frame(width: 24, height: 24)
            }.padding(18)
            Divider()
            if let board = store.currentBoard {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        sectionTitle("Board", subtitle: board.name)
                        GrowingNoteTextEditor(text: Binding(get: { store.workspace.boards.first { $0.id == board.id }?.references ?? "" },
                            set: { store.setBoardReferences(board.id, text: $0) }), identifier: "clue-map-board-references-" + board.id.uuidString)
                            .fixedSize(horizontal: false, vertical: true).padding(8)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                        Divider()
                        Text("Cards").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(board.cards) { card in
                            let reference = NoteID(boardID: board.id, cardID: card.id)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(card.header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled note" : card.header)
                                        .font(.system(size: 12, weight: .medium)).lineLimit(2)
                                    Spacer()
                                    Button { store.editCard(card.id) } label: { Image(systemName: "square.and.pencil") }
                                        .buttonStyle(.borderless).help("Edit card")
                                }
                                GrowingNoteTextEditor(text: Binding(get: { store.workspace.boards.first { $0.id == reference.boardID }?.cards.first { $0.id == reference.cardID }?.references ?? "" },
                                    set: { store.setCardReferences(reference, text: $0) }),
                                    identifier: "clue-map-card-references-" + card.id.uuidString)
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
