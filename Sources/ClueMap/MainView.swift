import AppKit
import ClueMapCore
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @ObservedObject private var localization = AppLocalization.shared
    static let inspectorWidth: CGFloat = 360
    @ObservedObject var store: AppStore
    @State private var renameBoardID: UUID?
    @State private var renameDraft = ""

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: store.isSidebarCollapsed ? 60 : 214).zIndex(2)
            Divider()
            VStack(spacing: 0) {
                if let board = store.currentBoard {
                    toolbar(board)
                    Divider()
                    if store.mode == .notes { NotesView(store: store) }
                    else {
                        canvas(board)
                    }
                    Divider()
                    statusBar(board)
                } else {
                    Spacer()
                    if store.saveStatus == .loading { ProgressView(L10n.text("Opening Clue Map…")) }
                    else { Text(L10n.text("Create a board to start collecting clues.")).foregroundStyle(.secondary) }
                    Spacer()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(store.isSettingsVisible ? 0 : 1)
                .allowsHitTesting(!store.isSettingsVisible)
                .accessibilityHidden(store.isSettingsVisible)
                .overlay {
                    if store.isSettingsVisible {
                        SettingsView(store: store).background(Color(nsColor: .windowBackgroundColor))
                    }
                }
            if !store.isSettingsVisible, store.mode == .whiteboard, rightInspectorVisible {
                Divider()
                Group {
                    if store.isCardInspectorVisible, let id = store.selectedCardID, let board = store.currentBoard,
                       let card = board.cards.first(where: { $0.id == id }) {
                        CardInspector(store: store, request: EditorRequest(id: id, boardID: board.id, card: card))
                    } else if store.isReferencesInspectorVisible {
                        ReferencesInspector(store: store)
                    } else if store.isFrameInspectorVisible, store.currentFrame != nil {
                        if let text = store.currentFrame, text.shape == .text, let board = store.currentBoard {
                            TextInspector(store: store, textID: text.id, boardID: board.id).id(text.id).id(board.id)
                        } else {
                            FrameInspector(store: store)
                        }
                    } else if store.isConnectionInspectorVisible, store.currentConnection != nil {
                        ConnectionInspector(store: store)
                    } else {
                        Text(L10n.text("Select an element to edit its properties."))
                            .font(.callout).foregroundStyle(.secondary).padding(18)
                    }
                }.frame(width: Self.inspectorWidth)
            }
        }.frame(minWidth: 960, minHeight: 660)
        .disabled(store.isClosing)
        .background(CardPopupPresenter(store: store).frame(width: 0, height: 0))
        .sheet(item: $store.boardImportRequest) { request in
            BoardImportView(store: store, request: request)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.easeInOut(duration: 0.16), value: store.isSidebarCollapsed)
        .onChange(of: store.isSidebarCollapsed) { _, collapsed in if collapsed { commitBoardRename() } }
        .onChange(of: store.mode) { _, _ in commitBoardRename() }
        .onChange(of: store.workspace.selectedBoardID) { _, current in if renameBoardID != current { commitBoardRename() } }
        .alert(L10n.text("Unable to complete the action"), isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button(L10n.text("OK"), role: .cancel) { store.errorMessage = nil }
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
                    Text(L10n.text("Clue Map")).font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 0)
                    sidebarToggle
                }.padding(.horizontal, 14).padding(.top, 20).padding(.bottom, 28)
            }
            Group {
                if store.isSidebarCollapsed {
                    Button { store.isSidebarCollapsed = false } label: { Image(systemName: "magnifyingglass").frame(width: 32, height: 30) }
                        .buttonStyle(.plain).help(L10n.text("Search all Boards"))
                } else {
                    CanvasSearchView(store: store, scope: .all).padding(.horizontal, 10)
                }
            }.padding(.bottom, 12).zIndex(3)
            HStack(spacing: 4) {
                modeButton(.whiteboard, title: L10n.text("Canvas"), symbol: "rectangle.3.group")
                modeButton(.notes, title: L10n.text("Notes"), symbol: "doc.text")
            }.padding(.horizontal, store.isSidebarCollapsed ? 2 : 10).padding(.bottom, 20)
            if store.mode == .notes {
                Button { store.showAllNotes() } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "doc.text").font(.system(size: 14)).frame(width: 20)
                        if !store.isSidebarCollapsed {
                            Text(L10n.text("All Notes")).font(.system(size: 12, weight: store.notesShowsAll ? .medium : .regular))
                            Spacer(minLength: 0)
                            Text("\(store.workspace.boards.reduce(0) { $0 + $1.cards.filter(\.isNote).count })").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }.padding(.horizontal, store.isSidebarCollapsed ? 8 : 11).frame(height: 38)
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                        .background(store.notesShowsAll ? MapTheme.accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(store.notesShowsAll ? MapTheme.accent : Color.primary.opacity(0.8))
                }.buttonStyle(.plain).help(L10n.text("All Notes")).accessibilityLabel(L10n.text("All Notes"))
                    .accessibilityIdentifier("clue-map-all-notes").padding(.horizontal, 10).padding(.bottom, 12)
            }
            HStack {
                if !store.isSidebarCollapsed {
                    Text(store.mode == .notes ? L10n.text("FOLDERS") : L10n.text("BOARDS")).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                }
                Button { store.createBoard(name: L10n.text(store.mode == .notes ? "New Folder" : "New Board")) } label: { Image(systemName: "plus").frame(width: 24, height: 24) }
                    .buttonStyle(.plain).help(store.mode == .notes ? L10n.text("New Folder · ⇧⌘N") : L10n.text("New Board · ⇧⌘N"))
                    .accessibilityLabel(store.mode == .notes ? L10n.text("New Folder") : L10n.text("New Board")).disabled(!store.isReady)
            }.padding(.horizontal, store.isSidebarCollapsed ? 10 : 20).padding(.bottom, 9)
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(store.workspace.boards) { board in
                        if renameBoardID == board.id, !store.isSidebarCollapsed {
                            HStack(spacing: 8) {
                                Image(systemName: store.mode == .notes ? "folder" : "rectangle.3.group").font(.system(size: 13)).frame(width: 20)
                                InlineBoardNameField(text: Binding(get: { renameDraft }, set: { renameDraft = $0; store.stageBoardRename(board.id, name: $0) }),
                                    identifier: "clue-map-board-rename-" + board.id.uuidString,
                                    commit: commitBoardRename, cancel: { renameBoardID = nil; store.cancelPendingBoardRename() })
                            }.padding(.horizontal, 10).frame(height: 38)
                                .background(MapTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                        } else {
                        HStack(spacing: 2) {
                        ZStack {
                            HStack(spacing: 9) {
                                Image(systemName: store.mode == .notes ? "folder" : "rectangle.3.group").font(.system(size: 14)).frame(width: 20)
                                if !store.isSidebarCollapsed {
                                    Text(board.name).font(.system(size: 12, weight: boardIsSelected(board.id) ? .medium : .regular)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                            }.padding(.horizontal, store.isSidebarCollapsed ? 8 : 11).frame(height: 38)
                                .frame(maxWidth: .infinity).contentShape(Rectangle())
                                .background(boardIsSelected(board.id) ? MapTheme.accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(boardIsSelected(board.id) ? MapTheme.accent : Color.primary.opacity(0.8))
                                .allowsHitTesting(false)
                            SidebarBoardHitTarget(label: board.name, identifier: "clue-map-board-" + board.id.uuidString) {
                                commitBoardRename(); store.selectBoard(board.id)
                            }
                        }
                        if !store.isSidebarCollapsed {
                            SidebarBoardActionsButton(boardName: board.name, identifier: "clue-map-board-menu-" + board.id.uuidString,
                                rename: { beginBoardRename(board.id, expand: true) }, showReferences: {
                                    commitBoardRename(); store.selectBoard(board.id); store.setMode(.whiteboard)
                                    if !store.isReferencesInspectorVisible { store.toggleReferencesInspector() }
                                }).frame(width: 24, height: 28)
                        }
                        }.frame(height: 38).help(board.name)
                            .contextMenu { Button(L10n.text("Rename")) { beginBoardRename(board.id, expand: true) } }
                        }
                    }
                }.padding(.horizontal, 10)
            }
            Spacer(minLength: 16)
            Button { commitBoardRename(); store.showSettings() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape").frame(width: 20)
                    if !store.isSidebarCollapsed { Text(L10n.text("Settings")); Spacer() }
                }.font(.system(size: 12)).padding(.horizontal, 20).frame(height: 36)
            }.buttonStyle(.plain).foregroundStyle(.secondary).help(L10n.text("Settings · ⌘,"))
                .accessibilityLabel(L10n.text("Settings"))
                .accessibilityIdentifier("clue-map-settings-link")
            HStack(spacing: 6) {
                if store.isSidebarCollapsed {
                    Image(systemName: "internaldrive").font(.system(size: 15)).foregroundStyle(.secondary)
                        .overlay(alignment: .bottomTrailing) { Circle().fill(saveColor).frame(width: 5, height: 5) }
                } else {
                    Circle().fill(saveColor).frame(width: 5, height: 5)
                    Text(L10n.text(saveText)).font(.system(size: 10)).foregroundStyle(.secondary)
                    Spacer()
                }
            }.help(saveText).padding(store.isSidebarCollapsed ? 18 : 20)
        }.background(SidebarMaterial())
    }


    private var brandIcon: some View {
        Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 22, weight: .medium))
            .foregroundStyle(MapTheme.accent).frame(width: 28, height: 30)
    }
    private func beginBoardRename(_ id: UUID, expand: Bool = false) {
        commitBoardRename()
        store.selectBoard(id)
        if expand { store.isSidebarCollapsed = false }
        guard !store.isSidebarCollapsed, let board = store.currentBoard else { return }
        renameDraft = board.name; renameBoardID = id
        store.stageBoardRename(id, name: board.name)
    }
    private func commitBoardRename() {
        guard renameBoardID != nil else { return }
        renameBoardID = nil; store.commitPendingBoardRename()
    }
    private func modeButton(_ mode: WorkspaceMode, title: String, symbol: String) -> some View {
        SidebarModeButton(title: title, symbol: symbol, collapsed: store.isSidebarCollapsed,
                          selected: !store.isSettingsVisible && store.mode == mode, enabled: store.isReady,
                          identifier: "clue-map-mode-" + mode.rawValue) { store.setMode(mode) }
            .frame(maxWidth: .infinity).frame(height: store.isSidebarCollapsed ? 32 : 38)
            .background(!store.isSettingsVisible && store.mode == mode ? MapTheme.accent.opacity(0.10) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8))
    }
    private func boardIsSelected(_ id: UUID) -> Bool {
        store.workspace.selectedBoardID == id && !(store.mode == .notes && store.notesShowsAll)
    }
    private var sidebarToggle: some View {
        PanelIconButton(symbol: "sidebar.left",
                        label: store.isSidebarCollapsed ? "Expand sidebar" : "Collapse sidebar",
                        identifier: "clue-map-sidebar-toggle") { store.isSidebarCollapsed.toggle() }
            .frame(width: 24, height: 26)
    }

    private func toolbar(_ board: ClueBoard) -> some View {
        ViewThatFits(in: .horizontal) {
            toolbarLayout(board, stacked: false).frame(minWidth: 700).frame(height: 76)
            toolbarLayout(board, stacked: true).frame(height: 108)
        }.zIndex(2)
    }

    private func toolbarLayout(_ board: ClueBoard, stacked: Bool) -> some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 600
            let padding: CGFloat = compact ? 10 : 16
            let spacing: CGFloat = compact ? 8 : 12
            let centerWidth: CGFloat = store.mode == .whiteboard ? (compact ? 102 : 130) : 0
            let sideWidth = max(0, min(440, (proxy.size.width - padding * 2 - centerWidth - spacing * 2) / 2))
            VStack(spacing: 0) {
            HStack(spacing: spacing) {
                toolbarTitle(board).frame(width: sideWidth, alignment: .leading)
                Group {
                    if store.mode == .whiteboard {
                        FrameToolbar(compact: compact) { item in
                            commitBoardRename()
                            if item == .filledRoundedRectangle { _ = store.createPresetFrame() }
                            else { _ = store.createFrame(shape: item.shape) }
                        }.frame(width: centerWidth, height: 30)
                    } else { Spacer(minLength: 0) }
                }.frame(maxWidth: .infinity)
                Group {
                    if stacked { Color.clear }
                    else { toolbarActions }
                }.frame(width: sideWidth, alignment: .trailing)
            }.frame(height: stacked ? 60 : 76).zIndex(2)
                if stacked { toolbarActions.frame(height: 38).zIndex(3) }
            }.padding(.horizontal, padding)
        }
    }

    private func toolbarTitle(_ board: ClueBoard) -> some View {
        let textCount = board.frames.filter { $0.shape == .text }.count
        let shapeCount = board.frames.count - textCount
        return VStack(alignment: .leading, spacing: 3) {
            Text(store.mode == .notes && store.notesShowsAll ? L10n.text("All Notes") : board.name)
                .font(.system(size: 19, weight: .semibold)).lineLimit(1)
                .accessibilityIdentifier("clue-map-board-title")
            Text(store.mode == .notes ? L10n.count(notesCount, singular: "note", plural: "notes") :
                [L10n.count(board.cards.count, singular: "card", plural: "cards"),
                 L10n.count(shapeCount, singular: "shape", plural: "shapes"),
                 L10n.count(textCount, singular: "text element", plural: "text elements"),
                 L10n.count(board.connections.count, singular: "connection", plural: "connections")].joined(separator: " · "))
                .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var toolbarActions: some View {
        GeometryReader { proxy in
            let narrow = proxy.size.width < 330
            let tight = proxy.size.width < 260
            let buttonSize: CGFloat = tight ? 22 : (narrow ? 24 : 26)
            HStack(spacing: tight ? 3 : (narrow ? 5 : 10)) {
                if store.mode == .whiteboard {
                    CanvasSearchView(store: store, scope: .board)
                        .frame(width: tight ? 82 : (narrow ? 100 : 148)).zIndex(2)
                    ToolbarActionButton(title: L10n.text("Import AI Board"), symbol: "square.and.arrow.down",
                        identifier: "clue-map-import-board", showsTitle: false) {
                            commitBoardRename(); store.beginBoardImport()
                        }.frame(width: buttonSize, height: buttonSize)
                    ToolbarActionButton(title: L10n.text("Add Image or Video"), symbol: "photo.badge.plus",
                        identifier: "clue-map-add-media", showsTitle: false) { commitBoardRename(); chooseImages() }
                        .frame(width: buttonSize, height: buttonSize)
                }
                ToolbarActionButton(title: store.mode == .notes ? "Add Note" : "Add Card", symbol: "plus",
                    identifier: store.mode == .notes ? "clue-map-new-note" : "clue-map-new-card",
                    showsTitle: proxy.size.width >= 400, primary: true) { commitBoardRename(); store.createAndEditCard() }
                    .frame(width: proxy.size.width >= 400 ? 84 : buttonSize, height: buttonSize)
                    .help(store.mode == .notes ? L10n.text("Add Note · ⌘N") : L10n.text("Add Card · ⌘N"))
                    .accessibilityLabel(store.mode == .notes ? L10n.text("Add Note") : L10n.text("Add Card"))
                    .accessibilityIdentifier(store.mode == .notes ? "clue-map-new-note" : "clue-map-new-card")
                if store.mode == .whiteboard {
                    ToolbarActionButton(title: L10n.text("References"), symbol: "text.book.closed",
                        identifier: "clue-map-references-toggle", showsTitle: proxy.size.width >= 460) {
                            commitBoardRename(); store.toggleReferencesInspector()
                        }.frame(width: proxy.size.width >= 460 ? 88 : buttonSize, height: buttonSize)
                    Toggle(L10n.text("Show Details"), isOn: $store.detailsVisibilityEnabled)
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        .accessibilityLabel(L10n.text("Show Details"))
                        .accessibilityIdentifier("clue-map-details-visibility-toggle")
                        .help(L10n.text("Show or hide Card Details sections"))
                        .frame(width: 38, height: buttonSize)
                    PanelIconButton(symbol: "sidebar.right", label: store.isInspectorPinned ? "Hide inspector" : "Pin inspector",
                                    identifier: "clue-map-inspector-toggle", enabled: store.isReady) {
                        toggleRightInspector()
                    }.frame(width: buttonSize, height: buttonSize)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }.frame(height: 30)
    }

    private var rightInspectorVisible: Bool {
        store.isInspectorPinned || store.isCardInspectorVisible || store.isReferencesInspectorVisible || store.isFrameInspectorVisible || store.isConnectionInspectorVisible
    }
    private func toggleRightInspector() {
        store.togglePinnedProperties()
    }

    private func canvas(_ board: ClueBoard) -> some View {
        ZStack {
            MapCanvasView(board: board, selectedCardID: store.selectedCardID, selectedConnectionID: store.selectedConnectionID,
                actions: CanvasActions(selectCard: store.selectCard,
                    selectConnection: { store.selectConnection($0, revealInspector: false) },
                    moveCard: { store.moveCard($0, to: $1, final: $2) },
                    connect: { store.connect($0, from: $1, $2, to: $3) },
                    editCard: store.editCard, toggleDetails: store.toggleDetails, deleteSelection: store.deleteSelection,
                    paste: { store.paste(at: $0) }, dropFiles: { store.importImages($0, at: $1, into: $2) },
                    viewportChanged: { viewport in
                        guard store.mode == .whiteboard, store.currentBoard?.id == board.id else { return }
                        store.updateViewport(viewport)
                    }, visibleCenterChanged: { point in
                        guard store.mode == .whiteboard, store.currentBoard?.id == board.id else { return }
                        store.updateVisibleCenter(point)
                    },
                    newCard: { store.createAndEditCard(at: $0) }, connectFreely: store.connectFreely, editConnection: store.editConnection,
                    routeChanged: { store.setConnectionWaypoints($0, waypoints: $1, final: $2) },
                    freeRouteChanged: { store.setFreeConnectionWaypoints($0, waypoints: $1, final: $2) },
                    resizeCard: { store.resizeCard($0, width: $1, height: $2, final: $3) },
                    cancelCardResize: store.cancelCardResize,
                    selectFrame: { store.selectFrame($0, revealInspector: false) },
                    moveFrame: { if store.currentBoard?.id == board.id { store.moveFrame($0, to: $1, final: $2) } },
                    resizeFrame: { if store.currentBoard?.id == board.id { store.resizeFrame($0, width: $1, height: $2, final: $3) } },
                    editFrame: store.editFrame, newFrame: { _ = store.createFrame(at: $0) },
                    selectElements: store.selectElements, moveElements: {
                        if store.currentBoard?.id == board.id { store.moveElements($0, final: $1) }
                    },
                    createLinkedCard: { store.createLinkedCard(from: $0, at: $1) },
                    createLinkedCardSized: { store.createLinkedCard(from: $0, at: $1, size: $2) },
                    groupSelection: store.groupSelection, ungroupSelection: store.ungroupSelection, changeLayer: store.changeLayer,
                    updateTextFrame: { store.saveFrameText($0, text: $1, colorRanges: $2, in: board.id) },
                    convertFrameToCard: { store.convertFrameToCard($0, in: board.id) },
                    resizeElements: { store.resizeElements($0, final: $1, in: board.id) },
                    cancelElementResize: { store.cancelElementResize(in: board.id) },
                    createLinkedFrame: { store.createLinkedFrame(from: $0, at: $1, in: board.id) },
                    inspectCard: store.inspectCard,
                    copySelection: { store.copySelection(in: board.id) },
                    createResource: { store.createCanvasResource(at: $0, in: board.id) }),
                cardContent: { card, selected in
                    AnyView(ClueCardView(card: card, selected: selected, assets: store.assets,
                        edit: { store.editCard(card.id) }, toggleDetails: { store.toggleDetails(card.id) },
                        openLink: store.openLink, openImage: store.openImage, linkPreviews: store.linkPreviews,
                        detailsDisplayMode: store.detailsVisibilityEnabled ? .perCard : .none))
                }, newConnectionType: store.newConnectionType,
                requestedFocusCardID: store.canvasFocusNote?.boardID == board.id ? store.canvasFocusNote?.cardID : nil,
                requestedFocusRevision: store.canvasFocusRevision,
                selectedFrameID: store.selectedFrameID, selectedElementIDs: store.selectedElementIDs,
                editTrigger: .doubleClick, usesInspectorEditing: true, usesDirectEditing: true,
                cardPreset: store.cardPreset, detailsDisplayMode: store.detailsVisibilityEnabled ? .perCard : .none)
            if board.cards.isEmpty && board.frames.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 38, weight: .light)).foregroundStyle(MapTheme.accent.opacity(0.65))
                    Text(L10n.text("Start with a clue")).font(.system(size: 20, weight: .medium))
                    Text(L10n.text("Collect text, links, images and videos, then connect them.")).font(.system(size: 12)).foregroundStyle(.secondary)
                    Button(L10n.text("New Card")) { store.createAndEditCard() }.buttonStyle(.borderedProminent).tint(MapTheme.accent)
                }.padding(32).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                    .onTapGesture(count: 2) { store.createCanvasResource(at: store.visibleCenter, in: board.id) }
            }
        }
    }

    private func statusBar(_ board: ClueBoard) -> some View {
        HStack(spacing: 7) {
            Image(systemName: store.mode == .notes ? "doc.text" : "cursorarrow").font(.system(size: 9))
            if store.mode == .notes { Text(L10n.count(notesCount, singular: "note", plural: "notes")) }
            else { Text(store.selectedConnectionID != nil ? L10n.text("Edit in the inspector · Delete to remove") :
                 L10n.text("Double-click to edit · Right-click for actions"))
                .lineLimit(1) }
            Spacer()
            Text(store.mode == .notes ? L10n.text("⌘N New Note") : L10n.text("⌘V Paste")).padding(.trailing, 12)
            if store.mode == .whiteboard { Text("\(Int(board.viewport.magnification * 100))%").monospacedDigit() }
        }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 30)
    }
    private var notesCount: Int {
        store.notesShowsAll ? store.workspace.boards.reduce(0) { $0 + $1.cards.filter(\.isNote).count } : store.currentBoard?.cards.filter(\.isNote).count ?? 0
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

private struct CanvasToolbarLabelStyle: LabelStyle {
    let showsTitle: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            if showsTitle { configuration.title.font(.system(size: 11, weight: .medium)) }
        }
    }
}

struct PanelIconButton: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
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
        button.setAccessibilityIdentifier(identifier); button.setAccessibilityLabel(L10n.text(label))
        button.toolTip = L10n.text(label); button.isEnabled = enabled
    }
    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func pressed() { action() }
    }
}

struct SidebarModeButton: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    let title: String
    let symbol: String
    let collapsed: Bool
    let selected: Bool
    let enabled: Bool
    let identifier: String
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.pressed))
        button.isBordered = false
        button.setButtonType(.momentaryPushIn)
        button.imageScaling = .scaleProportionallyDown
        updateNSView(button, context: context)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.title = collapsed ? "" : title
        button.font = .systemFont(ofSize: 12, weight: selected ? .semibold : .regular)
        button.image = collapsed ? NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)) : nil
        button.imagePosition = collapsed ? .imageOnly : .noImage
        button.alignment = .center
        button.contentTintColor = selected ? NSColor(MapTheme.accent) : .labelColor
        button.isEnabled = enabled
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(L10n.text(title))
        button.setAccessibilityValue(selected ? "Selected" : "")
        button.toolTip = L10n.text(title) + (identifier.hasSuffix("whiteboard") ? " · ⌘1" : " · ⌘2")
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? (collapsed ? 40 : 194), height: proposal.height ?? 38)
    }
    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func pressed() { action() }
    }
}

private struct SidebarMaterial: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar; view.blendingMode = .behindWindow; view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
