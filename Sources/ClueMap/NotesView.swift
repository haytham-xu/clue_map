import AppKit
import ClueMapCore
import SwiftUI

struct NotesView: View {
    @ObservedObject var store: AppStore
    @State private var query = ""
    @State private var sortOrder = NotesSortOrder.boardOrder

    private var entries: [NoteListEntry] {
        NotesProjection.entries(workspace: store.workspace,
            boardID: store.notesShowsAll ? nil : store.currentBoard?.id, query: query, sort: sortOrder)
    }

    var body: some View {
        HSplitView {
            listPane.frame(minWidth: 220, idealWidth: 280, maxWidth: 360, maxHeight: .infinity)
            readerPane.frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityIdentifier("clue-map-notes-page")
        .onChange(of: query) { _, _ in
            if let selected = store.selectedNote, !entries.contains(where: { $0.reference == selected }) {
                store.selectNote(entries.first?.reference)
            }
        }
        .onChange(of: store.selectedNote) { _, selected in
            // Field editors share the window's undo stack. Do not let a newly
            // selected note replay a removed note's title/link/search edits.
            NSApp.mainWindow?.undoManager?.removeAllActions()
            if let selected, !query.isEmpty, !entries.contains(where: { $0.reference == selected }) { query = "" }
        }
        .onChange(of: store.workspace.selectedBoardID) { _, _ in
            if !store.notesShowsAll { query = "" }
        }
        .onDisappear { NSApp.mainWindow?.undoManager?.removeAllActions() }
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("Search notes", text: $query).textFieldStyle(.plain)
                    .accessibilityIdentifier("clue-map-notes-search")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain).accessibilityLabel("Clear note search")
                }
            }.padding(9).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6))
                .padding(.horizontal, 14).padding(.top, 16)
            HStack {
                Text("\(entries.count) \(entries.count == 1 ? "note" : "notes")")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Picker("Sort notes", selection: $sortOrder) {
                    Text("Board order").tag(NotesSortOrder.boardOrder)
                    Text("Title").tag(NotesSortOrder.title)
                }.pickerStyle(.menu).labelsHidden().controlSize(.small).fixedSize()
                    .accessibilityIdentifier("clue-map-notes-sort")
            }.padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 9)
            if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: query.isEmpty ? "doc.text" : "magnifyingglass").font(.system(size: 24, weight: .light))
                    Text(query.isEmpty ? "No notes yet" : "No matching notes").font(.system(size: 12, weight: .medium))
                    if !query.isEmpty { Text("Try a different search.").font(.system(size: 11)) }
                }.foregroundStyle(.secondary).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: Binding<NoteID?>(get: { store.selectedNote }, set: { selection in
                    // Retain a readable selected note when an autosaved edit no
                    // longer matches a live search. Explicit search changes
                    // select a matching result through the handler above.
                    if let selection { store.selectNote(selection) }
                })) {
                    ForEach(entries) { entry in
                        NoteListRow(entry: entry, showsBoard: store.notesShowsAll).tag(entry.reference)
                            .listRowSeparator(.hidden)
                            .contextMenu {
                                Button("Show in Whiteboard") { store.showNoteInWhiteboard(entry.reference) }
                                Divider()
                                Button("Delete note") { store.deleteNote(entry.reference) }
                            }
                    }
                }.listStyle(.sidebar).scrollContentBackground(.hidden)
                    .accessibilityIdentifier("clue-map-notes-list")
                    .onDeleteCommand { if let selected = store.selectedNote { store.deleteNote(selected) } }
            }
        }.background(Color(nsColor: .controlBackgroundColor).opacity(0.48))
    }

    @ViewBuilder private var readerPane: some View {
        if let reference = store.selectedNote,
           store.workspace.boards.first(where: { $0.id == reference.boardID })?.cards.contains(where: { $0.id == reference.cardID }) == true {
            NotesEditorPane(store: store, reference: reference).id(reference)
        } else {
            VStack(spacing: 14) {
                Image(systemName: "doc.text").font(.system(size: 35, weight: .light)).foregroundStyle(MapTheme.accent.opacity(0.65))
                Text("Select a note").font(.system(size: 19, weight: .medium))
                Text("Choose a note from the list, or create a new one.").font(.system(size: 12)).foregroundStyle(.secondary)
                Button { store.createNote() } label: { Label("New Note", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).tint(MapTheme.accent)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
        }
    }
}

private struct NoteListRow: View {
    let entry: NoteListEntry
    let showsBoard: Bool

    private var mediaSymbol: String? {
        if entry.card.content.contains(where: { $0.kind == .image }) { return "photo" }
        if entry.card.content.contains(where: { $0.kind == .video }) { return "film" }
        return nil
    }
    var body: some View {
        HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                if !entry.excerpt.isEmpty {
                    Text(entry.excerpt).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if showsBoard {
                    Text(entry.boardName).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let mediaSymbol { Image(systemName: mediaSymbol).font(.system(size: 15)).foregroundStyle(.tertiary) }
        }.padding(.vertical, 9)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("clue-map-note-\(entry.reference.boardID.uuidString)-\(entry.reference.cardID.uuidString)")
    }
}

private struct NotesEditorPane: View {
    @ObservedObject var store: AppStore
    let reference: NoteID
    private var board: ClueBoard? { store.workspace.boards.first { $0.id == reference.boardID } }
    private var card: ClueCard? { board?.cards.first { $0.id == reference.cardID } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(board?.name ?? "Board", systemImage: "rectangle.3.group")
                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 5))
                Spacer(minLength: 6)
                Button { store.showNoteInWhiteboard(reference) } label: {
                    Label("Show in Whiteboard", systemImage: "rectangle.3.group").font(.system(size: 10))
                }.buttonStyle(.borderless).help("Locate this note on its whiteboard")
                    .accessibilityIdentifier("clue-map-note-show-whiteboard")
                PanelIconButton(symbol: "trash", label: "Delete note", identifier: "clue-map-note-delete") {
                    store.deleteNote(reference)
                }.frame(width: 24, height: 24)
            }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8)
            if let card {
                CardEditor(card: card, assets: store.assets,
                    save: { store.saveNote(reference, draft: $0, final: true) },
                    reportError: { store.errorMessage = $0 }, linkPreviews: store.linkPreviews,
                    presentation: .notes, checkpoint: { store.saveNote(reference, draft: $0, final: false) },
                    namespace: store.noteNamespace(for: reference), synchronizationRevision: store.undoRevision,
                    endEditing: { store.finishNoteEditing(reference) })
                    .frame(maxWidth: 900, maxHeight: .infinity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { Spacer() }
        }.background(Color(nsColor: .textBackgroundColor))
            .accessibilityIdentifier("clue-map-note-editor")
    }
}

struct WorkspaceModePicker: NSViewRepresentable {
    let mode: WorkspaceMode
    let action: (WorkspaceMode) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: ["Whiteboard", "Notes"], trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.segmentStyle = .rounded
        control.controlSize = .regular
        control.identifier = NSUserInterfaceItemIdentifier("clue-map-workspace-mode")
        control.setAccessibilityIdentifier("clue-map-workspace-mode")
        control.setAccessibilityLabel("Workspace mode")
        updateNSView(control, context: context)
        return control
    }
    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.action = action
        control.selectedSegment = mode == .whiteboard ? 0 : 1
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 186, height: proposal.height ?? 27)
    }
    @MainActor final class Coordinator: NSObject {
        var action: (WorkspaceMode) -> Void
        init(action: @escaping (WorkspaceMode) -> Void) { self.action = action }
        @objc func changed(_ sender: NSSegmentedControl) { action(sender.selectedSegment == 0 ? .whiteboard : .notes) }
    }
}
