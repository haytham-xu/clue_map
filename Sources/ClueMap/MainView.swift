import AppKit
import ClueMapCore
import SwiftUI
import UniformTypeIdentifiers

struct BoardRenameRequest: Identifiable { let id: UUID; let name: String }

struct MainView: View {
    @ObservedObject var store: AppStore
    @State private var renameRequest: BoardRenameRequest?

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: store.isSidebarCollapsed ? 60 : 214)
            Divider()
            VStack(spacing: 0) {
                if let board = store.currentBoard {
                    toolbar(board)
                    Divider()
                    canvas(board)
                    Divider()
                    statusBar(board)
                } else {
                    Spacer()
                    if store.saveStatus == .loading { ProgressView("Opening Clue Map…") }
                    else { Text("Create a board to start collecting clues.").foregroundStyle(.secondary) }
                    Spacer()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if store.isConnectionInspectorVisible, store.currentConnection != nil {
                Divider()
                ConnectionInspector(store: store).frame(width: 310)
            }
        }.frame(minWidth: 960, minHeight: 660)
        .disabled(store.isClosing)
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.easeInOut(duration: 0.16), value: store.isSidebarCollapsed)
        .animation(.easeInOut(duration: 0.16), value: store.isConnectionInspectorVisible)
        .background(CardEditorPresenter(store: store))
        .onChange(of: store.editor?.id) { previous, current in
            if previous != current, let previous {
                CardDraftSession.requestSave(cardID: previous, namespace: store.assets.directoryURL.absoluteString)
            }
        }
        .sheet(item: $renameRequest) { request in
            BoardNameSheet(name: request.name) { store.renameBoard(request.id, name: $0) }
        }
        .alert("Unable to complete the action", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            if store.isSidebarCollapsed {
                VStack(spacing: 16) {
                    brandIcon
                    sidebarToggle
                }.padding(.top, 20).padding(.bottom, 24)
            } else {
                HStack(spacing: 9) {
                    brandIcon
                    Text("Clue Map").font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 0)
                    sidebarToggle
                }.padding(.horizontal, 14).padding(.top, 20).padding(.bottom, 28)
            }
            HStack {
                if !store.isSidebarCollapsed {
                    Text("BOARDS").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                }
                Button { store.createBoard() } label: { Image(systemName: "plus").frame(width: 24, height: 24) }
                    .buttonStyle(.plain).help("New Board · ⇧⌘N").accessibilityLabel("New Board").disabled(!store.isReady)
            }.padding(.horizontal, store.isSidebarCollapsed ? 10 : 20).padding(.bottom, 9)
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(store.workspace.boards) { board in
                        Button { store.selectBoard(board.id) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "rectangle.3.group").font(.system(size: 14)).frame(width: 20)
                                if !store.isSidebarCollapsed {
                                    Text(board.name).font(.system(size: 12, weight: store.workspace.selectedBoardID == board.id ? .medium : .regular)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text("\(board.cards.count)").font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                            }.padding(.horizontal, store.isSidebarCollapsed ? 8 : 11).frame(height: 38)
                                .frame(maxWidth: .infinity).contentShape(Rectangle())
                                .background(store.workspace.selectedBoardID == board.id ? MapTheme.accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(store.workspace.selectedBoardID == board.id ? MapTheme.accent : Color.primary.opacity(0.8))
                        }.buttonStyle(.plain).help(board.name).accessibilityLabel(board.name)
                            .accessibilityIdentifier("clue-map-board-\(board.id.uuidString)")
                            .contextMenu { Button("Rename…") { renameRequest = BoardRenameRequest(id: board.id, name: board.name) } }
                    }
                }.padding(.horizontal, 10)
            }
            Spacer(minLength: 16)
            HStack(spacing: 6) {
                if store.isSidebarCollapsed {
                    Image(systemName: "internaldrive").font(.system(size: 15)).foregroundStyle(.secondary)
                        .overlay(alignment: .bottomTrailing) { Circle().fill(saveColor).frame(width: 5, height: 5) }
                } else {
                    Circle().fill(saveColor).frame(width: 5, height: 5)
                    Text(saveText).font(.system(size: 10)).foregroundStyle(.secondary)
                    Spacer()
                }
            }.help(saveText).padding(store.isSidebarCollapsed ? 18 : 20)
        }.background(SidebarMaterial())
    }


    private var brandIcon: some View {
        Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 22, weight: .medium))
            .foregroundStyle(MapTheme.accent).frame(width: 28, height: 30)
    }
    private var sidebarToggle: some View {
        PanelIconButton(symbol: "sidebar.left",
                        label: store.isSidebarCollapsed ? "Expand sidebar" : "Collapse sidebar",
                        identifier: "clue-map-sidebar-toggle") { store.isSidebarCollapsed.toggle() }
            .frame(width: 24, height: 26)
    }

    private func toolbar(_ board: ClueBoard) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(board.name).font(.system(size: 19, weight: .semibold)).lineLimit(1)
                Text("\(board.cards.count) \(board.cards.count == 1 ? "card" : "cards") · \(board.connections.count) \(board.connections.count == 1 ? "connection" : "connections")")
                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            PanelIconButton(symbol: "sidebar.right", label: store.isConnectionInspectorVisible ? "Hide connection inspector" : "Show connection inspector",
                            identifier: "clue-map-inspector-toggle", enabled: store.currentConnection != nil) {
                if store.isConnectionInspectorVisible { store.closeConnectionInspector() }
                else if let id = store.selectedConnectionID { store.editConnection(id) }
            }.frame(width: 26, height: 26)
            Button { store.paste(at: store.visibleCenter) } label: { Image(systemName: "doc.on.clipboard") }
                .buttonStyle(.borderless).help("Paste text, a link or an image").accessibilityLabel("Paste")
            Button { chooseImages() } label: { Image(systemName: "photo.badge.plus") }
                .buttonStyle(.borderless).help("Add images or videos").accessibilityLabel("Add media")
            Button { store.createAndEditCard() } label: { Label("New Card", systemImage: "plus").font(.system(size: 12, weight: .medium)) }
                .buttonStyle(.borderedProminent).tint(MapTheme.accent).help("New Card · ⌘N").fixedSize()
        }.padding(.horizontal, 16).frame(height: 76)
    }

    private func canvas(_ board: ClueBoard) -> some View {
        ZStack {
            MapCanvasView(board: board, selectedCardID: store.selectedCardID, selectedConnectionID: store.selectedConnectionID,
                actions: CanvasActions(selectCard: store.selectCard, selectConnection: store.selectConnection,
                    moveCard: { store.moveCard($0, to: $1, final: $2) },
                    connect: { store.connect($0, from: $1, $2, to: $3) },
                    editCard: store.editCard, toggleDetails: store.toggleDetails, deleteSelection: store.deleteSelection,
                    paste: { store.paste(at: $0) }, dropFiles: { store.importImages($0, at: $1, into: $2) },
                    viewportChanged: store.updateViewport, visibleCenterChanged: store.updateVisibleCenter,
                    newCard: { store.createAndEditCard(at: $0) }, connectFreely: store.connectFreely, editConnection: store.editConnection,
                    routeChanged: { store.setConnectionWaypoints($0, waypoints: $1, final: $2) },
                    freeRouteChanged: { store.setFreeConnectionWaypoints($0, waypoints: $1, final: $2) },
                    resizeCard: { store.resizeCard($0, width: $1, height: $2, final: $3) }),
                cardContent: { card, selected in
                    AnyView(ClueCardView(card: card, selected: selected, assets: store.assets,
                        edit: { store.editCard(card.id) }, toggleDetails: { store.toggleDetails(card.id) },
                        openLink: store.openLink, openImage: store.openImage, linkPreviews: store.linkPreviews))
                }, newConnectionType: store.newConnectionType)
            if board.cards.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 38, weight: .light)).foregroundStyle(MapTheme.accent.opacity(0.65))
                    Text("Start with a clue").font(.system(size: 20, weight: .medium))
                    Text("Collect text, links, images and videos, then connect them.").font(.system(size: 12)).foregroundStyle(.secondary)
                    Button("New Card") { store.createAndEditCard() }.buttonStyle(.borderedProminent).tint(MapTheme.accent)
                }.padding(32).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    private func statusBar(_ board: ClueBoard) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "cursorarrow").font(.system(size: 9))
            Text(store.selectedConnectionID != nil ? "Edit in the inspector · Delete to remove" :
                 store.newConnectionType == .free ? "Click a card to edit · Drag a dot to connect" : "Click a card to edit · Connect dot to dot")
                .lineLimit(1)
            Spacer()
            Text("⌘V Paste").padding(.trailing, 12)
            Text("\(Int(board.viewport.magnification * 100))%").monospacedDigit()
        }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 30)
    }
    private var saveText: String {
        switch store.saveStatus { case .loading: "Opening…"; case .saved: "Saved locally"; case .pending, .saving: "Saving…"; case .failed: "Save needs attention" }
    }
    private var saveColor: Color {
        switch store.saveStatus { case .saved: .green.opacity(0.7); case .failed: .orange; default: .secondary.opacity(0.5) }
    }
    private func chooseImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]; panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        store.importMedia(panel.urls)
    }
}

struct PanelIconButton: NSViewRepresentable {
    let symbol: String
    let label: String
    let identifier: String
    var enabled = true
    let action: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(),
                              target: context.coordinator, action: #selector(Coordinator.pressed))
        button.isBordered = false; button.setButtonType(.momentaryPushIn)
        updateNSView(button, context: context)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier); button.setAccessibilityLabel(label)
        button.toolTip = label; button.isEnabled = enabled
    }
    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func pressed() { action() }
    }
}

private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar; view.blendingMode = .behindWindow; view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct BoardNameSheet: View {
    @Environment(\.dismiss) var dismiss
    @State var name: String
    @FocusState private var focused: Bool
    let save: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Board name").font(.headline)
            TextField("For example, Project A", text: $name).textFieldStyle(.roundedBorder).focused($focused)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(name); dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(MapTheme.accent)
            }
        }.padding(24).frame(width: 360).onAppear { focused = true }
    }
}
