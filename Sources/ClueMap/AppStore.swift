import AppKit
import ClueMapCore
import Combine
import Foundation

struct EditorRequest: Identifiable {
    let id: UUID
    let boardID: UUID
    let card: ClueCard
    var headerPlaceholder: String? = nil
    var reference: NoteID { NoteID(boardID: boardID, cardID: id) }
}

enum ConnectionEditField: Equatable { case width, color, opacity, route }

@MainActor
final class AppStore: ObservableObject {
    enum SaveStatus { case loading, saved, pending, saving, failed }
    static let showAllCardDetailsPreferenceKey = "clueMap.showAllCardDetails"

    @Published private(set) var workspace = WorkspaceDocument()
    @Published private(set) var saveStatus: SaveStatus = .loading
    @Published var selectedCardID: UUID?
    @Published var selectedConnectionID: UUID?
    @Published var selectedFrameID: UUID?
    @Published private(set) var selectedElementIDs = Set<UUID>()
    @Published var cardEditTrigger: CardEditTrigger {
        didSet { preferences?.set(cardEditTrigger.rawValue, forKey: CardEditTrigger.preferenceKey) }
    }
    @Published var canvasCreationKind: CanvasCreationKind {
        didSet { preferences?.set(canvasCreationKind.rawValue, forKey: CanvasCreationKind.preferenceKey) }
    }
    @Published var detailsVisibilityEnabled = true {
        didSet { preferences?.set(detailsVisibilityEnabled, forKey: Self.showAllCardDetailsPreferenceKey) }
    }
    @Published private(set) var framePreset = FramePresetSettings()
    @Published private(set) var cardPreset = CardPresetSettings()
    @Published private(set) var cardEditorWindowSettings = CardEditorWindowSettings()
    @Published private(set) var isSettingsVisible = false
    @Published var maximumEditorBlockHeight = CardEditorSettings.defaultMaximumHeight {
        didSet {
            guard maximumEditorBlockHeight.isFinite, CardEditorSettings.maximumHeightRange.contains(maximumEditorBlockHeight) else {
                maximumEditorBlockHeight = oldValue; return
            }
            preferences?.set(maximumEditorBlockHeight, forKey: CardEditorSettings.maximumHeightKey)
        }
    }
    @Published var language: AppLanguage {
        didSet {
            preferences?.set(language.rawValue, forKey: AppLanguage.preferenceKey)
            AppLocalization.shared.language = language
        }
    }
    @Published var newConnectionStyle: ConnectionStyle = .polyline
    @Published var newConnectionType: ConnectionType = .free
    @Published var isSidebarCollapsed = false
    @Published var isConnectionInspectorVisible = false
    @Published var isFrameInspectorVisible = false
    @Published var isReferencesInspectorVisible = false
    @Published var isCardInspectorVisible = false
    @Published var isInspectorPinned = false
    @Published var editor: EditorRequest?
    @Published var boardImportRequest: BoardImportRequest?
    @Published var errorMessage: String?
    @Published private(set) var isReady = false
    @Published private(set) var isClosing = false
    @Published private(set) var undoRevision = 0
    @Published private(set) var selectedNote: NoteID?
    @Published private(set) var notesShowsAll = false
    @Published private(set) var canvasFocusNote: NoteID?
    @Published private(set) var canvasFocusRevision = 0

    let assets: AssetRepository
    let repository: WorkspaceRepository
    let linkPreviews: LinkPreviewStore
    private let preferences: UserDefaults?
    private var saveTask: Task<Void, Never>?
    private var pendingImports: [UUID: Task<Void, Never>] = [:]
    private var revision = 0
    private var loadFailed = false
    private var undoManagers: [UUID: UndoManager] = [:]
    private var dragOrigins: [UUID: MapPoint] = [:]
    private struct ElementMoveOrigin { let boardID: UUID; let positions: [UUID: MapPoint] }
    private var elementMoveOrigin: ElementMoveOrigin?
    private struct ElementGeometryState: Equatable {
        let position: MapPoint
        let width: Double
        let height: Double?
        // A nil policy distinguishes a Frame from a Card with the same ID.
        let automaticallySizesWidth: Bool?
        init(_ card: ClueCard) {
            position = card.position; width = card.width; height = card.height
            automaticallySizesWidth = card.automaticallySizesWidth
        }
        init(_ frame: ClueFrame) {
            position = frame.position; width = frame.width; height = frame.height
            automaticallySizesWidth = nil
        }
        func changedFields(from original: Self) -> Set<CardGeometryField> {
            var fields = Set<CardGeometryField>()
            if position.x != original.position.x { fields.insert(.x) }
            if position.y != original.position.y { fields.insert(.y) }
            if width != original.width || automaticallySizesWidth != original.automaticallySizesWidth { fields.insert(.width) }
            if height != original.height { fields.insert(.height) }
            return fields
        }
        func matches(_ other: Self, field: CardGeometryField) -> Bool {
            switch field {
            case .x: position.x == other.position.x
            case .y: position.y == other.position.y
            case .width: width == other.width && automaticallySizesWidth == other.automaticallySizesWidth
            case .height: height == other.height
            }
        }
        func apply(to card: inout ClueCard, fields: Set<CardGeometryField>) {
            if fields.contains(.x) { card.position.x = position.x }
            if fields.contains(.y) { card.position.y = position.y }
            if fields.contains(.width), let automaticallySizesWidth {
                card.width = width; card.automaticallySizesWidth = automaticallySizesWidth
            }
            if fields.contains(.height) { card.height = height }
        }
        func apply(to frame: inout ClueFrame, fields: Set<CardGeometryField>) {
            if fields.contains(.x) { frame.position.x = position.x }
            if fields.contains(.y) { frame.position.y = position.y }
            if fields.contains(.width) { frame.width = width }
            if fields.contains(.height), let height { frame.height = height }
        }
    }
    private struct ElementGeometryPatch { let state: ElementGeometryState; let fields: Set<CardGeometryField> }
    private struct ElementResizeOrigin {
        let boardID: UUID
        let states: [UUID: ElementGeometryState]
        var lastStates: [UUID: ElementGeometryState]
    }
    private var elementResizeOrigin: ElementResizeOrigin?
    private struct CardResizeOrigin {
        let boardID: UUID
        let width: Double
        let height: Double?
        let automaticallySizesWidth: Bool
    }
    private var resizeOrigins: [UUID: CardResizeOrigin] = [:]
    private struct ConnectionEditSession {
        let boardID: UUID
        let connection: Connection
        let field: ConnectionEditField
    }
    private var connectionEditSession: ConnectionEditSession?
    private var connectionEditTask: Task<Void, Never>?
    private var connectionGestureActive = false
    private struct NoteContent: Equatable {
        let header: String
        let content: [ContentBlock]
        let details: [ContentBlock]
        let references: String
        let isNote: Bool
        let headerTextStyle: TextStyle?
        let referencesTextStyle: TextStyle?
        init(_ card: ClueCard) {
            header = card.header; content = card.content; details = card.details; references = card.references; isNote = card.isNote
            headerTextStyle = card.headerTextStyle; referencesTextStyle = card.referencesTextStyle
        }
        func apply(to card: inout ClueCard) {
            card.header = header; card.content = content; card.details = details; card.references = references; card.isNote = isNote
            card.headerTextStyle = headerTextStyle; card.referencesTextStyle = referencesTextStyle
        }
    }
    private var noteEditOrigins: [NoteID: NoteContent] = [:]
    private struct GeometryOrigin { var card: ClueCard; var fields: Set<CardGeometryField> }
    private var noteGeometryOrigins: [NoteID: GeometryOrigin] = [:]
    private struct BoardReferences: Equatable {
        let text: String
        let textStyle: TextStyle?
        init(_ board: ClueBoard) { text = board.references; textStyle = board.referencesTextStyle }
        func apply(to board: inout ClueBoard) { board.references = text; board.referencesTextStyle = textStyle }
    }
    private var boardReferenceOrigins: [UUID: BoardReferences] = [:]
    private enum ReferenceDestination: Equatable { case board(UUID), card(NoteID) }
    private var referenceDestination: ReferenceDestination?
    private var pendingBoardRename: (id: UUID, name: String)?
    private struct FrameOrigin { let boardID: UUID; let frame: ClueFrame }
    private var frameDragOrigins: [UUID: FrameOrigin] = [:]
    private var frameResizeOrigins: [UUID: FrameOrigin] = [:]
    private var frameEditOrigin: FrameOrigin?
    private var frameEditTask: Task<Void, Never>?
    private var frameGestureActive = false
    private var notesUndoBoardID: UUID?
    private var noteRedirects: [NoteID: NoteID] = [:]
    private var retiredNoteReferences = Set<NoteID>()
    private struct UndoRoute {
        let id: UUID
        let boardID: UUID
        let sequence: Int
    }
    private var undoRoutes: [UUID: [UndoRoute]] = [:]
    private var redoRoutes: [UUID: [UndoRoute]] = [:]
    private var undoSequence = 0
    private var transferBoards = Set<UUID>()
    private var lastTransferManagerBoardID: UUID?
    private struct TransferDelta {
        let from: NoteID
        let destinationBoardID: UUID
        let insertionIndex: Int
        let restoredConnections: [Connection]
        var restoredConnectionIndices: [UUID: Int] = [:]
        var restoredGroups: [ClueGroup] = []
        var restoredLayerIndex: Int? = nil
    }
    private struct NotesImportContext {
        let selectedNote: NoteID?
        let selectedBoardID: UUID?
        let showsAll: Bool
    }
    private(set) var visibleCenter = MapPoint(x: 0, y: 0)

    init(directoryURL: URL, previewFetcher: any LinkPreviewFetching = LinkPreviewFetcher(), preferences: UserDefaults? = UserDefaults.standard) {
        self.preferences = preferences
        let initialLanguage = preferences?.string(forKey: AppLanguage.preferenceKey).flatMap(AppLanguage.init(rawValue:)) ?? .english
        language = initialLanguage
        AppLocalization.shared.language = initialLanguage
        canvasCreationKind = preferences?.string(forKey: CanvasCreationKind.preferenceKey)
            .flatMap(CanvasCreationKind.init(rawValue:)) ?? .card
        cardEditTrigger = preferences?.string(forKey: CardEditTrigger.preferenceKey).flatMap(CardEditTrigger.init(rawValue:)) ?? .singleClick
        detailsVisibilityEnabled = preferences?.object(forKey: Self.showAllCardDetailsPreferenceKey) as? Bool ?? true
        repository = WorkspaceRepository(directoryURL: directoryURL)
        let assetRepository = AssetRepository(directoryURL: directoryURL.appendingPathComponent("Assets", isDirectory: true))
        assets = assetRepository
        linkPreviews = LinkPreviewStore(repository: LinkPreviewRepository(
            directoryURL: directoryURL.appendingPathComponent("LinkPreviews", isDirectory: true),
            assets: assetRepository, fetcher: previewFetcher))
        if let saved = preferences?.object(forKey: CardEditorSettings.maximumHeightKey) as? Double,
           saved.isFinite, CardEditorSettings.maximumHeightRange.contains(saved) { maximumEditorBlockHeight = saved }
        if let data = preferences?.data(forKey: CardEditorWindowSettings.preferenceKey) {
            do {
                let saved = try JSONDecoder().decode(CardEditorWindowSettings.self, from: data)
                if saved.isValid { cardEditorWindowSettings = saved }
                else { errorMessage = "Saved Dev Settings contain invalid Card editor dimensions." }
            } catch {
                errorMessage = "Could not read Dev Settings: \(error.localizedDescription)"
            }
        }
        if let data = preferences?.data(forKey: CardPresetSettings.preferenceKey),
           let saved = try? JSONDecoder().decode(CardPresetSettings.self, from: data), saved.isValid {
            cardPreset = saved
        }
        if let data = preferences?.data(forKey: FramePresetSettings.preferenceKey) {
            do {
                let saved = try JSONDecoder().decode(FramePresetSettings.self, from: data)
                if saved.isValid {
                    if saved.width == 140 && saved.height == 60 {
                        var updated = saved
                        updated.height = 64
                        let updatedData = try JSONEncoder().encode(updated)
                        preferences?.set(updatedData, forKey: FramePresetSettings.preferenceKey)
                        framePreset = updated
                    } else { framePreset = saved }
                }
                else { errorMessage = "Saved Frame defaults are invalid. Standard defaults are being used." }
            } catch {
                errorMessage = "Could not read Frame defaults: \(error.localizedDescription)"
            }
        }
    }

    func updateCardEditorWindowSettings(_ update: (inout CardEditorWindowSettings) -> Void) {
        var updated = cardEditorWindowSettings
        update(&updated)
        guard updated.isValid else {
            errorMessage = "Editor dimensions must be finite positive values: at most 10,000 points or 100%."
            return
        }
        do {
            let data = try JSONEncoder().encode(updated)
            preferences?.set(data, forKey: CardEditorWindowSettings.preferenceKey)
            cardEditorWindowSettings = updated
        } catch { errorMessage = "Could not save Dev Settings: \(error.localizedDescription)" }
    }

    func showSettings() {
        guard !isClosing else { return }
        finishElementResize()
        CanvasInlineTextEditor.commitAll()
        commitPendingBoardRename()
        checkpointNoteNavigation()
        closeFloatingEditor()
        finishReferencesEditing()
        endFrameEdit(); endConnectionEdit()
        isSettingsVisible = true
    }

    func closeSettings() { isSettingsVisible = false }

    func updateFramePreset(_ update: (inout FramePresetSettings) -> Void) {
        var updated = framePreset
        update(&updated)
        guard updated.isValid else {
            errorMessage = "Frame defaults require positive finite dimensions, a nonnegative finite corner radius, valid colors, a border width from 0.5 to 12, and opacity from 0% to 100%."
            return
        }
        do {
            let data = try JSONEncoder().encode(updated)
            preferences?.set(data, forKey: FramePresetSettings.preferenceKey)
            framePreset = updated
        } catch {
            errorMessage = "Could not save Frame defaults: \(error.localizedDescription)"
        }
    }

    func updateCardPreset(_ update: (inout CardPresetSettings) -> Void) {
        var updated = cardPreset
        update(&updated)
        guard updated.isValid, updated != cardPreset else { return }
        guard let data = try? JSONEncoder().encode(updated) else { return }
        preferences?.set(data, forKey: CardPresetSettings.preferenceKey)
        cardPreset = updated
    }

    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("ClueMap", isDirectory: true)
    }

    var currentBoard: ClueBoard? {
        workspace.boards.first { $0.id == workspace.selectedBoardID }
    }

    var currentConnection: Connection? {
        currentBoard?.connections.first { $0.id == selectedConnectionID }
    }
    var currentFrame: ClueFrame? { currentBoard?.frames.first { $0.id == selectedFrameID } }
    func endpointName(_ id: UUID) -> String {
        if let card = currentBoard?.cards.first(where: { $0.id == id }) {
            let title = card.header.trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? L10n.text(card.isNote ? "Untitled note" : "Untitled card") : title
        }
        let title = currentBoard?.frames.first(where: { $0.id == id })?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? L10n.text("Frame") : title
    }

    var mode: WorkspaceMode { workspace.mode }

    var selectedNoteBoard: ClueBoard? {
        guard let selectedNote else { return nil }
        return workspace.boards.first { $0.id == selectedNote.boardID }
    }

    var selectedNoteCard: ClueCard? {
        guard let selectedNote else { return nil }
        guard let card = card(for: selectedNote), card.isNote else { return nil }
        return card
    }

    var undoManager: UndoManager {
        if !transferBoards.isEmpty, let id = lastTransferManagerBoardID { return manager(for: id) }
        let owner = mode == .notes ? notesUndoBoardID ?? selectedNote?.boardID ?? currentBoard?.id : currentBoard?.id
        guard let id = owner else { return UndoManager() }
        return manager(for: id)
    }

    private func manager(for id: UUID) -> UndoManager {
        if let existing = undoManagers[id] { return existing }
        let manager = UndoManager()
        manager.levelsOfUndo = 100
        manager.groupsByEvent = false
        undoManagers[id] = manager
        return manager
    }

    func load(demo: Bool = false) async {
        do {
            if let loaded = try await repository.load() {
                workspace = loaded
            } else if demo {
                workspace = try DemoWorkspace.make(assets: assets)
                scheduleSave()
            } else {
                let board = ClueBoard(name: L10n.text("My First Board"))
                workspace = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
                scheduleSave()
            }
            if !workspace.boards.contains(where: { $0.id == workspace.selectedBoardID }) {
                workspace.selectedBoardID = workspace.boards.first?.id
            }
            repairNoteSelection()
            isReady = true
            if saveStatus == .loading { saveStatus = .saved }
        } catch {
            loadFailed = true
            saveStatus = .failed
            errorMessage = "Could not open local data. The existing file was preserved.\n\(error.localizedDescription)"
        }
    }

    func createBoard(name: String? = nil) {
        guard !loadFailed, !isClosing else { return }
        isSettingsVisible = false
        finishElementResize()
        CanvasInlineTextEditor.commitAll()
        commitPendingBoardRename()
        checkpointNoteNavigation()
        if mode == .notes, let current = selectedNote { finishNavigationSession(current) }
        closeFloatingEditor()
        endConnectionEdit()
        let board = ClueBoard(name: name ?? L10n.text("New Board"))
        workspace.boards.append(board)
        workspace.selectedBoardID = board.id
        notesShowsAll = false
        notesUndoBoardID = nil
        clearSelection()
        repairNoteSelection()
        scheduleSave()
    }

    func selectBoard(_ id: UUID) {
        guard !isClosing, !loadFailed, workspace.boards.contains(where: { $0.id == id }) else { return }
        isSettingsVisible = false
        finishElementResize()
        CanvasInlineTextEditor.commitAll()
        commitPendingBoardRename()
        checkpointNoteNavigation()
        if mode == .notes, let current = selectedNote { finishNavigationSession(current) }
        closeFloatingEditor()
        endConnectionEdit()
        workspace.selectedBoardID = id
        transferBoards.removeAll()
        lastTransferManagerBoardID = nil
        notesShowsAll = false
        notesUndoBoardID = nil
        canvasFocusNote = nil
        clearSelection()
        repairNoteSelection()
        scheduleSave()
    }

    func renameBoard(_ id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        finishReferencesEditing()
        mutateBoard(id: id, action: "Rename board") { $0.name = trimmed }
    }
    func stageBoardRename(_ id: UUID, name: String) { pendingBoardRename = (id, name) }
    func cancelPendingBoardRename() { pendingBoardRename = nil }
    func commitPendingBoardRename() {
        guard let pending = pendingBoardRename else { return }
        pendingBoardRename = nil; renameBoard(pending.id, name: pending.name)
    }

    @discardableResult
    func createCard(at point: MapPoint? = nil, blocks: [ContentBlock] = [], header: String = "", isNote: Bool = false,
                    staggered: Bool = true) -> UUID? {
        guard !isClosing, let board = currentBoard else { return nil }
        let center = point ?? visibleCenter
        let offset = staggered ? Double(board.cards.count % 5) * 20 : 0
        let initialHalfHeight = cardPreset.height.map { $0 / 2 } ?? (ClueCardGeometry.visibleBlocks(blocks).isEmpty
            ? (header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Double(ClueCardGeometry.minimumShellHeight) / 2 : Double(MapTheme.cardHeaderHeight) / 2)
            : 100)
        let position = MapPoint(x: center.x - cardPreset.width / 2 + offset,
                                y: center.y - initialHalfHeight + offset)
        let card = ClueCard(header: header, content: blocks, position: position, width: cardPreset.width,
            height: cardPreset.height, isNote: isNote, automaticallySizesWidth: cardPreset.automaticallySizesWidth)
        mutateBoard(action: "Add card") { $0.cards.append(card) }
        selectCard(card.id)
        return card.id
    }

    func createAndEditCard(at point: MapPoint? = nil) {
        isSettingsVisible = false
        CanvasInlineTextEditor.commitAll()
        if mode == .notes { _ = createNote(); return }
        if let id = createCard(at: point) { editCard(id) }
    }

    func createCanvasResource(at point: MapPoint, in boardID: UUID) {
        guard isReady, !loadFailed, !isClosing, mode == .whiteboard, currentBoard?.id == boardID else { return }
        CanvasInlineTextEditor.commitAll()
        closeFloatingEditor()
        switch canvasCreationKind {
        case .card:
            if let id = createCard(at: point, staggered: false) { editCard(id) }
        case .filledRoundedRectangle: _ = createPresetFrame(at: point)
        case .rectangle: _ = createFrame(at: point, shape: .rectangle)
        case .roundedRectangle: _ = createFrame(at: point, shape: .roundedRectangle)
        case .ellipse: _ = createFrame(at: point, shape: .ellipse)
        case .diamond: _ = createFrame(at: point, shape: .diamond)
        case .text: _ = createFrame(at: point, shape: .text)
        }
    }

    func selectCard(_ id: UUID?) {
        let retainsProperties = id != nil && selectedCardID == id && isCardInspectorVisible
        if let request = editor, request.id != id { closeFloatingEditor() }
        finishElementResize()
        endFrameEdit()
        endConnectionEdit()
        selectedCardID = id
        selectedElementIDs = id.map { currentBoard?.expandedSelection([$0]) ?? [$0] } ?? []
        selectedConnectionID = nil
        selectedFrameID = nil; isFrameInspectorVisible = false
        isConnectionInspectorVisible = false
        isCardInspectorVisible = id != nil && (isInspectorPinned || retainsProperties)
        if id != nil { isReferencesInspectorVisible = false }
    }

    func selectConnection(_ id: UUID?, revealInspector: Bool = true) {
        if id != nil { closeFloatingEditor() }
        finishElementResize()
        endFrameEdit(); finishReferencesEditing()
        if selectedConnectionID != id { endConnectionEdit() }
        selectedConnectionID = id
        selectedElementIDs = []
        selectedCardID = nil
        selectedFrameID = nil; isFrameInspectorVisible = false; isReferencesInspectorVisible = false
        isCardInspectorVisible = false
        isConnectionInspectorVisible = id != nil && (revealInspector || isInspectorPinned)
    }

    func clearSelection() {
        CanvasInlineTextEditor.commitAll()
        closeFloatingEditor()
        finishReferencesEditing()
        finishElementResize()
        endFrameEdit()
        endConnectionEdit()
        selectedCardID = nil
        selectedElementIDs = []
        selectedConnectionID = nil
        selectedFrameID = nil; isFrameInspectorVisible = false
        isConnectionInspectorVisible = false
        isReferencesInspectorVisible = false
        isCardInspectorVisible = false
    }

    func selectElements(_ ids: Set<UUID>) {
        if ids.isEmpty { clearSelection(); return }
        guard let board = currentBoard else { return }
        if let request = editor, !ids.contains(request.id) { closeFloatingEditor() }
        finishElementResize()
        endFrameEdit(); endConnectionEdit()
        let available = Set(board.cards.map(\.id) + board.frames.map(\.id))
        selectedElementIDs = board.expandedSelection(ids.intersection(available))
        selectedCardID = board.cards.first { selectedElementIDs.contains($0.id) }?.id
        selectedFrameID = selectedCardID == nil ? board.frames.first { selectedElementIDs.contains($0.id) }?.id : nil
        selectedConnectionID = nil
        isConnectionInspectorVisible = false
        isCardInspectorVisible = selectedCardID != nil && isInspectorPinned
        isFrameInspectorVisible = selectedFrameID != nil && isInspectorPinned
        isReferencesInspectorVisible = false
    }

    func moveElements(_ positions: [UUID: MapPoint], final: Bool) {
        guard !isClosing, let board = currentBoard, !positions.isEmpty,
              positions.values.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              let index = workspace.boards.firstIndex(where: { $0.id == board.id }) else { return }
        finishElementResize()
        if elementMoveOrigin?.boardID != board.id {
            for card in board.cards where positions[card.id] != nil {
                let reference = NoteID(boardID: board.id, cardID: card.id)
                if noteGeometryOrigins[reference] != nil { finishNoteEditing(reference) }
            }
            var originals: [UUID: MapPoint] = [:]
            for card in board.cards where positions[card.id] != nil { originals[card.id] = card.position }
            for frame in board.frames where positions[frame.id] != nil { originals[frame.id] = frame.position }
            elementMoveOrigin = ElementMoveOrigin(boardID: board.id, positions: originals)
        }
        var updated = workspace.boards[index]
        for cardIndex in updated.cards.indices {
            if let point = positions[updated.cards[cardIndex].id] { updated.cards[cardIndex].position = point }
        }
        for frameIndex in updated.frames.indices {
            if let point = positions[updated.frames[frameIndex].id] { updated.frames[frameIndex].position = point }
        }
        workspace.boards[index] = updated
        if final, let origin = elementMoveOrigin {
            elementMoveOrigin = nil
            if origin.positions.contains(where: { positions[$0.key] != $0.value }) {
                registerElementPositionsUndo(boardID: board.id, positions: origin.positions)
            }
            synchronizeMovedCards(in: updated, ids: Set(positions.keys))
            scheduleSave()
        }
    }

    func resizeElements(_ geometries: [UUID: CanvasElementGeometry], final: Bool) {
        guard let boardID = currentBoard?.id else { return }
        resizeElements(geometries, final: final, in: boardID)
    }

    /// A captured canvas callback may outlive a Board change. Its destination
    /// must be checked before a fresh resize origin can be established.
    func resizeElements(_ geometries: [UUID: CanvasElementGeometry], final: Bool, in boardID: UUID) {
        guard !isClosing, !loadFailed, mode == .whiteboard, currentBoard?.id == boardID,
              !geometries.isEmpty, geometries.values.allSatisfy(\.isValid),
              let index = workspace.boards.firstIndex(where: { $0.id == boardID }) else { return }
        let ids = Set(geometries.keys)
        if elementResizeOrigin == nil {
            let available = Set(workspace.boards[index].cards.map(\.id) + workspace.boards[index].frames.map(\.id))
            guard ids.count >= 2, ids.isSubset(of: selectedElementIDs), ids.isSubset(of: available) else { return }
            endFrameEdit(); endConnectionEdit(); finishReferencesEditing()
            for card in workspace.boards[index].cards where ids.contains(card.id) {
                let reference = NoteID(boardID: boardID, cardID: card.id)
                if noteGeometryOrigins[reference] != nil { finishNoteEditing(reference) }
            }
            let states = elementGeometryStates(in: workspace.boards[index], ids: ids)
            elementResizeOrigin = ElementResizeOrigin(boardID: boardID, states: states, lastStates: states)
        }
        guard let origin = elementResizeOrigin, origin.boardID == boardID, ids == Set(origin.states.keys) else { return }
        guard elementGeometryStates(in: workspace.boards[index], ids: ids) == origin.lastStates else {
            cancelElementResize(in: boardID)
            return
        }
        var updated = workspace.boards[index]
        for cardIndex in updated.cards.indices {
            let id = updated.cards[cardIndex].id
            guard origin.states[id]?.automaticallySizesWidth != nil, let geometry = geometries[id],
                  resolveNoteReference(NoteID(boardID: boardID, cardID: id)).boardID == boardID else { continue }
            var card = updated.cards[cardIndex]
            card.position = geometry.position
            if abs(geometry.width - Double(ClueCardGeometry.displayWidth(for: card))) > 0.001 {
                card.width = min(ClueCard.widthRange.upperBound, max(ClueCard.widthRange.lowerBound, geometry.width))
                card.automaticallySizesWidth = false
            }
            card.height = min(ClueCard.heightRange.upperBound, max(Double(ClueCardGeometry.minimumHeight(card)), geometry.height))
            updated.cards[cardIndex] = card
        }
        for frameIndex in updated.frames.indices {
            let id = updated.frames[frameIndex].id
            guard let state = origin.states[id], state.automaticallySizesWidth == nil, let geometry = geometries[id] else { continue }
            updated.frames[frameIndex].position = geometry.position
            updated.frames[frameIndex].width = geometry.width
            updated.frames[frameIndex].height = geometry.height
        }
        elementResizeOrigin?.lastStates = elementGeometryStates(in: updated, ids: ids)
        if updated != workspace.boards[index] { workspace.boards[index] = updated }
        if final { finishElementResize() }
    }

    func cancelElementResize() {
        guard let origin = elementResizeOrigin else { return }
        elementResizeOrigin = nil
        let patches = elementResizePatches(origin)
        guard !patches.isEmpty else { return }
        _ = restoreElementGeometry(patches, in: origin.boardID)
        scheduleSave()
    }

    func cancelElementResize(in boardID: UUID) {
        guard elementResizeOrigin?.boardID == boardID else { return }
        cancelElementResize()
    }

    private func finishElementResize() {
        guard let origin = elementResizeOrigin else { return }
        elementResizeOrigin = nil
        let patches = elementResizePatches(origin)
        guard !patches.isEmpty else { return }
        registerElementGeometryUndo(boardID: origin.boardID, patches: patches)
        if let board = workspace.boards.first(where: { $0.id == origin.boardID }) {
            synchronizeResizedCards(in: board, patches: patches)
        }
        scheduleSave()
    }

    private func elementGeometryStates(in board: ClueBoard, ids: Set<UUID>) -> [UUID: ElementGeometryState] {
        var states: [UUID: ElementGeometryState] = [:]
        for card in board.cards where ids.contains(card.id) { states[card.id] = ElementGeometryState(card) }
        for frame in board.frames where ids.contains(frame.id) { states[frame.id] = ElementGeometryState(frame) }
        return states
    }

    private func elementResizePatches(_ origin: ElementResizeOrigin) -> [UUID: ElementGeometryPatch] {
        guard let board = workspace.boards.first(where: { $0.id == origin.boardID }) else { return [:] }
        let current = elementGeometryStates(in: board, ids: Set(origin.states.keys))
        var patches: [UUID: ElementGeometryPatch] = [:]
        for (id, original) in origin.states {
            guard let state = current[id], let preview = origin.lastStates[id],
                  (state.automaticallySizesWidth == nil) == (original.automaticallySizesWidth == nil) else { continue }
            let fields = Set(preview.changedFields(from: original).filter { state.matches(preview, field: $0) })
            if !fields.isEmpty { patches[id] = ElementGeometryPatch(state: original, fields: fields) }
        }
        return patches
    }

    @discardableResult private func restoreElementGeometry(_ patches: [UUID: ElementGeometryPatch], in boardID: UUID) -> [UUID: ElementGeometryPatch] {
        guard let index = workspace.boards.firstIndex(where: { $0.id == boardID }) else { return [:] }
        var updated = workspace.boards[index]
        var inverse: [UUID: ElementGeometryPatch] = [:]
        for cardIndex in updated.cards.indices {
            let id = updated.cards[cardIndex].id
            guard let patch = patches[id], patch.state.automaticallySizesWidth != nil,
                  resolveNoteReference(NoteID(boardID: boardID, cardID: id)).boardID == boardID else { continue }
            inverse[id] = ElementGeometryPatch(state: ElementGeometryState(updated.cards[cardIndex]), fields: patch.fields)
            patch.state.apply(to: &updated.cards[cardIndex], fields: patch.fields)
        }
        for frameIndex in updated.frames.indices {
            let id = updated.frames[frameIndex].id
            guard let patch = patches[id], patch.state.automaticallySizesWidth == nil else { continue }
            inverse[id] = ElementGeometryPatch(state: ElementGeometryState(updated.frames[frameIndex]), fields: patch.fields)
            patch.state.apply(to: &updated.frames[frameIndex], fields: patch.fields)
        }
        if updated != workspace.boards[index] { workspace.boards[index] = updated }
        synchronizeResizedCards(in: updated, patches: patches.filter { inverse[$0.key] != nil })
        return inverse
    }

    private func synchronizeResizedCards(in board: ClueBoard, patches: [UUID: ElementGeometryPatch]) {
        for card in board.cards {
            guard let patch = patches[card.id] else { continue }
            CardDraftSession.synchronizeClosingGeometry(card: card, fields: patch.fields,
                namespace: noteNamespace(for: NoteID(boardID: board.id, cardID: card.id)))
        }
    }

    private func registerElementGeometryUndo(boardID: UUID, patches: [UUID: ElementGeometryPatch], route: UndoRoute? = nil) {
        let manager = manager(for: boardID)
        let entry = recordUndoRoute(manager: manager, boardID: boardID, existing: route)
        let standalone = !manager.isUndoing && !manager.isRedoing
        if standalone { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                let inverse = target.restoreElementGeometry(patches, in: boardID)
                guard !inverse.isEmpty else { return }
                target.registerElementGeometryUndo(boardID: boardID, patches: inverse, route: entry)
                if target.currentBoard?.id == boardID { target.selectElements(Set(inverse.keys)) }
                target.scheduleSave()
            }
        }
        manager.setActionName("Resize selection")
        if standalone { manager.endUndoGrouping() }
    }

    private func synchronizeMovedCards(in board: ClueBoard, ids: Set<UUID>) {
        for card in board.cards where ids.contains(card.id) {
            CardDraftSession.synchronizeClosingGeometry(card: card, fields: [.x, .y],
                namespace: noteNamespace(for: NoteID(boardID: board.id, cardID: card.id)))
        }
    }

    private func registerElementPositionsUndo(boardID: UUID, positions: [UUID: MapPoint], route: UndoRoute? = nil) {
        let manager = manager(for: boardID)
        let entry = recordUndoRoute(manager: manager, boardID: boardID, existing: route)
        let standalone = !manager.isUndoing && !manager.isRedoing
        if standalone { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                guard let index = target.workspace.boards.firstIndex(where: { $0.id == boardID }) else { return }
                var updated = target.workspace.boards[index]
                var inverse: [UUID: MapPoint] = [:]
                for cardIndex in updated.cards.indices {
                    let id = updated.cards[cardIndex].id
                    if let point = positions[id] { inverse[id] = updated.cards[cardIndex].position; updated.cards[cardIndex].position = point }
                }
                for frameIndex in updated.frames.indices {
                    let id = updated.frames[frameIndex].id
                    if let point = positions[id] { inverse[id] = updated.frames[frameIndex].position; updated.frames[frameIndex].position = point }
                }
                guard !inverse.isEmpty else { return }
                target.workspace.boards[index] = updated
                target.synchronizeMovedCards(in: updated, ids: Set(inverse.keys))
                target.registerElementPositionsUndo(boardID: boardID, positions: inverse, route: entry)
                target.selectElements(Set(inverse.keys)); target.scheduleSave()
            }
        }
        manager.setActionName("Move selection")
        if standalone { manager.endUndoGrouping() }
    }

    func groupSelection() {
        guard let board = currentBoard, selectedElementIDs.count >= 2 else { return }
        endFrameEdit(); finishReferencesEditing()
        let selected = board.expandedSelection(selectedElementIDs)
        let members = board.orderedElementIDs.filter { selected.contains($0) }
        guard members.count >= 2 else { return }
        mutateBoard(action: "Group") { board in
            board.groups.removeAll { !Set($0.memberIDs).isDisjoint(with: selected) }
            board.groups.append(ClueGroup(memberIDs: members))
        }
        selectElements(selected)
    }

    func ungroupSelection() {
        let selected = selectedElementIDs
        endFrameEdit(); finishReferencesEditing()
        mutateBoard(action: "Ungroup") { board in
            board.groups.removeAll { !Set($0.memberIDs).isDisjoint(with: selected) }
        }
        selectElements(selected)
    }

    func changeLayer(_ action: CanvasLayerAction) {
        guard let board = currentBoard, !selectedElementIDs.isEmpty else { return }
        endFrameEdit(); finishReferencesEditing()
        let selected = board.expandedSelection(selectedElementIDs)
        var order = board.orderedElementIDs
        switch action {
        case .bringToFront: order = order.filter { !selected.contains($0) } + order.filter { selected.contains($0) }
        case .sendToBack: order = order.filter { selected.contains($0) } + order.filter { !selected.contains($0) }
        case .bringForward:
            if order.count > 1 {
                for index in stride(from: order.count - 2, through: 0, by: -1) where selected.contains(order[index]) && !selected.contains(order[index + 1]) { order.swapAt(index, index + 1) }
            }
        case .sendBackward:
            if order.count > 1 {
                for index in 1..<order.count where selected.contains(order[index]) && !selected.contains(order[index - 1]) { order.swapAt(index, index - 1) }
            }
        }
        mutateBoard(action: action.displayName) { $0.layerOrder = order }
    }

    func createLinkedCard(from parentID: UUID, at point: MapPoint, size: CGSize? = nil) {
        guard !isClosing, let parent = currentBoard?.cards.first(where: { $0.id == parentID }) else { return }
        let revealInspector = isInspectorPinned || isCardInspectorVisible || isFrameInspectorVisible || isConnectionInspectorVisible || isReferencesInspectorVisible
        let content = parent.content.first.map { [ContentBlock(kind: $0.kind)] } ?? []
        let details = parent.details.first.map { [ContentBlock(kind: $0.kind)] } ?? []
        let card = ClueCard(header: "", content: content, details: details, position: point,
            width: Double(size?.width ?? ClueCardGeometry.displayWidth(for: parent)),
            height: Double(size?.height ?? max(CGFloat(parent.height ?? 0), ClueCardGeometry.minimumHeight(parent))), automaticallySizesWidth: false)
        guard point.x.isFinite, point.y.isFinite, card.width.isFinite, card.width > 0,
              card.height.map({ $0.isFinite && ClueCard.heightRange.contains($0) }) == true else { return }
        mutateBoard(action: "Add linked card") { board in
            board.cards.append(card)
            board.connections.append(Connection(a: parentID, b: card.id, type: .free))
        }

        selectCard(card.id)
        isCardInspectorVisible = revealInspector
        finishReferencesEditing()
        isReferencesInspectorVisible = false
        let placeholder = parent.header.trimmingCharacters(in: .whitespacesAndNewlines)
        if let boardID = currentBoard?.id {
            editor = EditorRequest(id: card.id, boardID: boardID, card: card,
                                   headerPlaceholder: placeholder.isEmpty ? nil : parent.header)
        }
    }

    func createLinkedFrame(from parentID: UUID, at point: MapPoint, in boardID: UUID) {
        guard !isClosing, !loadFailed, mode == .whiteboard, currentBoard?.id == boardID,
              var frame = currentBoard?.frames.first(where: { $0.id == parentID }),
              frame.shape != .text, frame.fillColor != nil, frame.fillOpacity > 0 else { return }
        let revealInspector = isInspectorPinned || isCardInspectorVisible || isFrameInspectorVisible || isConnectionInspectorVisible || isReferencesInspectorVisible
        finishReferencesEditing(); endFrameEdit(); closeFloatingEditor()
        frame.id = UUID()
        frame.title = ""; frame.text = ""; frame.position = point
        guard frame.isValid else { errorMessage = "Could not create the linked Frame: invalid geometry or style."; return }
        mutateBoard(action: "Add linked frame") { board in
            board.frames.append(frame)
            board.connections.append(Connection(a: parentID, b: frame.id, type: .free))
        }
        selectFrame(frame.id, revealInspector: revealInspector)
    }

    func editCard(_ id: UUID) {
        guard !isClosing, let board = currentBoard, let card = board.cards.first(where: { $0.id == id }) else { return }
        if mode == .notes { selectNote(NoteID(boardID: board.id, cardID: id)); return }
        selectCard(id)
        finishReferencesEditing()
        isReferencesInspectorVisible = false
        editor = EditorRequest(id: id, boardID: board.id, card: card)
    }

    func saveCard(_ draft: ClueCard) {
        let ownerID: UUID?
        if let request = editor, request.id == draft.id { ownerID = request.boardID }
        else if currentBoard?.cards.contains(where: { $0.id == draft.id }) == true { ownerID = currentBoard?.id }
        else { ownerID = workspace.boards.first(where: { $0.cards.contains(where: { $0.id == draft.id }) })?.id }
        guard let ownerID else { return }
        saveCard(draft, in: ownerID)
    }

    func saveCard(_ draft: ClueCard, in originalBoardID: UUID) {
        guard draft.hasValidTextStyles else { return }
        let reference = resolveNoteReference(NoteID(boardID: originalBoardID, cardID: draft.id))
        let boardID = reference.boardID
        guard workspace.boards.first(where: { $0.id == boardID })?.cards.contains(where: { $0.id == draft.id }) == true else { return }
        mutateBoard(id: boardID, action: "Edit card") { board in
            guard let index = board.cards.firstIndex(where: { $0.id == draft.id }) else { return }
            var updated = draft
            updated.position = board.cards[index].position
            updated.width = board.cards[index].width
            updated.height = board.cards[index].height
            updated.automaticallySizesWidth = board.cards[index].automaticallySizesWidth
            updated.isDetailsExpanded = ClueCardGeometry.hasDetails(updated) && board.cards[index].isDetailsExpanded
            board.cards[index] = updated
        }
        if editor?.reference == NoteID(boardID: boardID, cardID: draft.id) { editor = nil }
    }

    func setMode(_ mode: WorkspaceMode) {
        guard isReady, !loadFailed, !isClosing else { return }
        isSettingsVisible = false
        canvasFocusNote = nil
        guard workspace.mode != mode else { return }
        finishElementResize()
        CanvasInlineTextEditor.commitAll()
        commitPendingBoardRename()
        endFrameEdit(); finishReferencesEditing()
        isReferencesInspectorVisible = false; isFrameInspectorVisible = false; selectedFrameID = nil
        checkpointNoteNavigation()
        if self.mode == .notes, let current = selectedNote { finishNavigationSession(current) }
        closeFloatingEditor()
        endConnectionEdit()
        selectedConnectionID = nil
        isConnectionInspectorVisible = false
        workspace.mode = mode
        repairNoteSelection()
        scheduleSave()
    }

    func showAllNotes() {
        guard isReady, !loadFailed, !isClosing else { return }
        isSettingsVisible = false
        checkpointNoteNavigation()
        notesShowsAll = true
        repairNoteSelection()
    }

    func selectNote(_ reference: NoteID?) {
        guard !isClosing, reference.map({ card(for: resolveNoteReference($0))?.isNote == true }) ?? true else { return }
        guard selectedNote != reference.map(resolveNoteReference) else { return }
        checkpointNoteNavigation()
        let target = reference.map(resolveNoteReference)
        if let current = selectedNote, current != target { finishNavigationSession(current) }
        selectedNote = target
        if let target, !transferBoards.contains(target.boardID) { transferBoards.removeAll(); lastTransferManagerBoardID = nil }
    }

    @discardableResult
    func createNote() -> NoteID? {
        guard !isClosing, !loadFailed else { return nil }
        checkpointNoteNavigation()
        guard let owner = noteCreationBoard else { return nil }
        if let current = selectedNote { finishNavigationSession(current) }
        return insertNote(blocks: [ContentBlock(kind: .text)], header: "", boardID: owner.id, center: owner.viewport.origin)
    }

    func saveNote(_ original: NoteID, draft: ClueCard, final: Bool) {
        guard draft.hasValidTextStyles else { return }
        let reference = resolveNoteReference(original)
        guard !loadFailed, draft.id == reference.cardID, let current = card(for: reference) else {
            noteEditOrigins[reference] = nil
            return
        }
        if NoteContent(current) != NoteContent(draft) {
            if noteEditOrigins[reference] == nil { noteEditOrigins[reference] = NoteContent(current) }
            mutateBoard(id: reference.boardID, action: "Edit note", undoable: false) { board in
                guard let index = board.cards.firstIndex(where: { $0.id == reference.cardID }) else { return }
                NoteContent(draft).apply(to: &board.cards[index])
            }
            notesUndoBoardID = reference.boardID
        }
        if final { finishNoteEditing(reference) }
        if !draft.isNote, selectedNote == reference {
            finishNoteEditing(reference)
            repairNoteSelection()
        }
    }

    func finishNoteEditing(_ original: NoteID) {
        let reference = resolveNoteReference(original)
        let originalContent = noteEditOrigins.removeValue(forKey: reference)
        let originalGeometry = noteGeometryOrigins.removeValue(forKey: reference)
        guard var before = workspace.boards.first(where: { $0.id == reference.boardID }),
              let index = before.cards.firstIndex(where: { $0.id == reference.cardID }) else { return }
        let current = before.cards[index]
        if let originalContent { originalContent.apply(to: &before.cards[index]) }
        if let originalGeometry { applyGeometry(from: originalGeometry.card, fields: originalGeometry.fields, to: &before.cards[index]) }
        guard before.cards[index] != current else { return }
        notesUndoBoardID = reference.boardID
        registerUndo(before: before, action: "Edit note")
    }

    func deleteNote(_ original: NoteID) {
        guard !isClosing, card(for: resolveNoteReference(original)) != nil else { return }
        checkpointNoteNavigation()
        let reference = resolveNoteReference(original)
        retiredNoteReferences.insert(reference)
        guard card(for: reference) != nil else { return }
        CardDraftSession.cancel(cardID: reference.cardID, namespace: noteNamespace(for: reference))
        noteEditOrigins[reference] = nil
        mutateBoard(id: reference.boardID, action: "Delete note") { board in
            board.cards.removeAll { $0.id == reference.cardID }
            board.connections.removeAll { $0.a == reference.cardID || $0.b == reference.cardID }
        }
        notesUndoBoardID = reference.boardID
        if selectedNote == reference { selectedNote = nil }
        if currentBoard?.id == reference.boardID, selectedCardID == reference.cardID { selectedCardID = nil }
        if editor?.reference == reference { editor = nil }
        repairNoteSelection()
    }

    func showNoteInWhiteboard(_ original: NoteID) {
        showCardInWhiteboard(original)
    }

    func showCardInWhiteboard(_ original: NoteID) {
        guard !isClosing, card(for: resolveNoteReference(original)) != nil else { return }
        isSettingsVisible = false
        checkpointNoteNavigation()
        let reference = resolveNoteReference(original)
        guard card(for: reference) != nil else { return }
        finishNavigationSession(reference)
        closeFloatingEditor()
        finishReferencesEditing()
        endFrameEdit()
        endConnectionEdit()
        workspace.selectedBoardID = reference.boardID
        workspace.mode = .whiteboard
        selectedNote = card(for: reference)?.isNote == true ? reference : nil
        selectedCardID = reference.cardID
        selectedElementIDs = currentBoard?.expandedSelection([reference.cardID]) ?? [reference.cardID]
        selectedFrameID = nil; isFrameInspectorVisible = false; isReferencesInspectorVisible = false
        selectedConnectionID = nil
        isConnectionInspectorVisible = false
        canvasFocusNote = reference
        canvasFocusRevision += 1
        scheduleSave()
    }

    func noteNamespace(for reference: NoteID) -> String {
        assets.directoryURL.absoluteString + "#" + reference.boardID.uuidString
    }

    func resolveNoteReference(_ original: NoteID) -> NoteID {
        var current = original
        var visited = Set<NoteID>()
        while let next = noteRedirects[current], next != current, visited.insert(current).inserted { current = next }
        return current
    }

    @discardableResult
    func saveEditorDraft(_ original: NoteID, draft: ClueCard, destinationBoardID: UUID, final: Bool, geometryEdits: Set<CardGeometryField> = []) -> NoteID? {
        guard draft.hasValidTextStyles else { return nil }
        let reference = resolveNoteReference(original)
        guard !loadFailed, draft.id == reference.cardID, card(for: reference) != nil else { return nil }
        if !geometryEdits.isEmpty { saveEditorGeometry(reference, draft: draft, fields: geometryEdits) }
        let changingFolder = destinationBoardID != reference.boardID
        let followsEditor = editor.map { resolveNoteReference($0.reference) == reference } == true
            || (mode == .notes && selectedNote.map(resolveNoteReference) == reference)
            || (editor == nil && mode == .whiteboard && currentBoard?.id == reference.boardID
                && selectedCardID == reference.cardID)
        // Typed contents survive a destination that became invalid after the
        // picker was shown, including a collision created while media loaded.
        saveNote(reference, draft: draft, final: final || changingFolder)
        var saved = reference
        if changingFolder {
            if let moved = performTransfer(reference, to: destinationBoardID, follow: followsEditor) { saved = moved }
        }
        if final, let request = editor, resolveNoteReference(request.reference) == saved { editor = nil }
        return saved
    }

    @discardableResult
    func moveNote(_ original: NoteID, to destinationBoardID: UUID) -> NoteID? {
        guard !isClosing, card(for: resolveNoteReference(original)) != nil else { return nil }
        checkpointNoteNavigation()
        let reference = resolveNoteReference(original)
        guard card(for: reference) != nil else { return nil }
        finishNoteEditing(reference)
        if reference.boardID == destinationBoardID { return reference }
        return performTransfer(reference, to: destinationBoardID)
    }

    private func performTransfer(_ reference: NoteID, to destinationBoardID: UUID, follow: Bool = true) -> NoteID? {
        guard let destination = workspace.boards.first(where: { $0.id == destinationBoardID }) else {
            errorMessage = "The selected folder is no longer available. Your content remains in its original folder."
            return nil
        }
        guard !destination.cards.contains(where: { $0.id == reference.cardID }), !destination.frames.contains(where: { $0.id == reference.cardID }) else {
            errorMessage = "That folder already contains a card with the same identity. Your content remains in its original folder."
            return nil
        }
        finishElementResize()
        let delta = TransferDelta(from: reference, destinationBoardID: destinationBoardID,
                                  insertionIndex: destination.cards.count, restoredConnections: [])
        guard let inverse = applyTransfer(delta, follow: follow) else { return nil }
        if follow {
            transferBoards.formUnion([reference.boardID, destinationBoardID])
            lastTransferManagerBoardID = reference.boardID
        }
        registerTransferUndo(inverse, managerBoardID: reference.boardID)
        return NoteID(boardID: destinationBoardID, cardID: reference.cardID)
    }

    /// A reversible ownership delta carries only the Card and its incident
    /// edges. It never restores entire source/target Board snapshots.
    private func applyTransfer(_ delta: TransferDelta, follow: Bool = true) -> TransferDelta? {
        let reference = resolveNoteReference(delta.from)
        guard reference.boardID != delta.destinationBoardID,
              let sourceIndex = workspace.boards.firstIndex(where: { $0.id == reference.boardID }),
              let targetIndex = workspace.boards.firstIndex(where: { $0.id == delta.destinationBoardID }),
              let cardIndex = workspace.boards[sourceIndex].cards.firstIndex(where: { $0.id == reference.cardID }) else { return nil }
        guard !workspace.boards[targetIndex].cards.contains(where: { $0.id == reference.cardID }),
              !workspace.boards[targetIndex].frames.contains(where: { $0.id == reference.cardID }) else {
            errorMessage = "The card cannot change folders because its identity is already in the destination."
            return nil
        }
        let destinationReference = NoteID(boardID: delta.destinationBoardID, cardID: reference.cardID)
        let destinationOwner = resolveNoteReference(destinationReference)
        let reserved = retiredNoteReferences.contains(destinationReference)
            || noteRedirects.values.contains { resolveNoteReference($0) == destinationReference }
        guard destinationOwner == reference || (destinationOwner == destinationReference && !reserved) else {
            errorMessage = "That folder identity still belongs to another moved card. Your content remains in its original folder."
            return nil
        }
        CardDraftSession.cancel(cardID: reference.cardID, namespace: noteNamespace(for: destinationReference))
        var source = workspace.boards[sourceIndex]
        var target = workspace.boards[targetIndex]
        let detachedGroups = source.groups.filter { $0.memberIDs.contains(reference.cardID) }
        let originalLayerIndex = source.layerOrder.firstIndex(of: reference.cardID)
        let moved = source.cards.remove(at: cardIndex)
        let detached = source.connections.filter { $0.a == moved.id || $0.b == moved.id }
        let detachedIndices = Dictionary(uniqueKeysWithValues: source.connections.enumerated().compactMap { index, edge in
            edge.a == moved.id || edge.b == moved.id ? (edge.id, index) : nil
        })
        source.connections.removeAll { $0.a == moved.id || $0.b == moved.id }
        target.cards.insert(moved, at: min(max(0, delta.insertionIndex), target.cards.count))
        normalizeBoardElements(&source)
        var targetOrder = target.layerOrder.filter { $0 != moved.id }
        if let restoredIndex = delta.restoredLayerIndex {
            targetOrder.insert(moved.id, at: min(max(0, restoredIndex), targetOrder.count))
        }
        target.layerOrder = targetOrder
        let availableMembers = Set(target.cards.map(\.id) + target.frames.map(\.id))
        for group in delta.restoredGroups where Set(group.memberIDs).isSubset(of: availableMembers) {
            let conflicting = target.groups.filter { $0.id != group.id }.contains { !Set($0.memberIDs).isDisjoint(with: group.memberIDs) }
            guard !conflicting else { continue }
            target.groups.removeAll { $0.id == group.id }; target.groups.append(group)
        }
        let cards = Set(target.cards.map(\.id) + target.frames.map(\.id))
        let restoredEdges = delta.restoredConnections.sorted {
            (delta.restoredConnectionIndices[$0.id] ?? Int.max) < (delta.restoredConnectionIndices[$1.id] ?? Int.max)
        }
        for edge in restoredEdges where cards.contains(edge.a) && cards.contains(edge.b) {
            guard !target.connections.contains(where: { $0.id == edge.id || $0.connects(edge.a, edge.b) }) else { continue }
            target.connections.insert(edge, at: min(delta.restoredConnectionIndices[edge.id] ?? target.connections.count, target.connections.count))
        }
        var document = workspace
        document.boards[sourceIndex] = source
        document.boards[targetIndex] = target
        workspace = document
        let movedReference = NoteID(boardID: target.id, cardID: moved.id)
        let redirectedKeys = noteRedirects.keys.filter { resolveNoteReference($0) == reference }
        for key in redirectedKeys { noteRedirects[key] = key == movedReference ? nil : movedReference }
        noteRedirects[reference] = movedReference
        noteRedirects[movedReference] = nil
        noteEditOrigins[reference] = nil
        CardDraftSession.relocate(cardID: moved.id, fromNamespace: noteNamespace(for: reference),
                                  toNamespace: noteNamespace(for: movedReference), reference: movedReference)
        if follow {
            notesUndoBoardID = target.id
            workspace.selectedBoardID = target.id
            selectedNote = moved.isNote ? movedReference : nil
            if mode == .whiteboard {
                selectedCardID = moved.id
                selectedElementIDs = target.expandedSelection([moved.id])
                canvasFocusNote = movedReference
            }
            selectedConnectionID = nil
            isConnectionInspectorVisible = false
            if mode == .notes { repairNoteSelection() }
        }
        if let request = editor, resolveNoteReference(request.reference) == movedReference {
            editor = EditorRequest(id: moved.id, boardID: target.id, card: moved)
        }
        scheduleSave()
        return TransferDelta(from: movedReference, destinationBoardID: source.id,
                             insertionIndex: cardIndex, restoredConnections: detached, restoredConnectionIndices: detachedIndices,
                             restoredGroups: detachedGroups, restoredLayerIndex: originalLayerIndex)
    }

    private func registerTransferUndo(_ delta: TransferDelta, managerBoardID: UUID, route: UndoRoute? = nil) {
        let manager = manager(for: managerBoardID)
        let entry = recordUndoRoute(manager: manager, boardID: managerBoardID, existing: route)
        let standalone = !manager.isUndoing && !manager.isRedoing
        if standalone { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                guard let inverse = target.applyTransfer(delta) else { return }
                target.lastTransferManagerBoardID = managerBoardID
                target.registerTransferUndo(inverse, managerBoardID: managerBoardID, route: entry)
            }
        }
        manager.setActionName("Move note")
        if standalone { manager.endUndoGrouping() }
    }

    func card(for reference: NoteID) -> ClueCard? {
        workspace.boards.first(where: { $0.id == reference.boardID })?.cards.first(where: { $0.id == reference.cardID })
    }

    private var noteCreationBoard: ClueBoard? {
        notesShowsAll ? selectedNoteBoard ?? currentBoard : currentBoard
    }

    private func repairNoteSelection() {
        if let selectedNote, card(for: selectedNote)?.isNote == true,
           notesShowsAll || selectedNote.boardID == currentBoard?.id { return }
        selectedNote = NotesProjection.entries(workspace: workspace,
            boardID: notesShowsAll ? nil : workspace.selectedBoardID).first?.reference
    }

    private func checkpointNoteNavigation() {
        if mode == .notes || !noteEditOrigins.isEmpty {
            CardDraftSession.checkpointAllOpenSessions(namespacePrefix: assets.directoryURL.absoluteString + "#")
        }
        for reference in Set(noteEditOrigins.keys).union(noteGeometryOrigins.keys) { finishNoteEditing(reference) }
    }

    private func closeFloatingEditor() {
        guard let request = editor else { return }
        if isCardInspectorVisible && selectedCardID == request.id {
            CardDraftSession.checkpointAllOpenSessions(namespacePrefix: noteNamespace(for: request.reference))
        } else {
            CardDraftSession.requestSave(cardID: request.id, namespace: noteNamespace(for: request.reference))
        }
        editor = nil
    }

    func closeCardInspector() { closeFloatingEditor() }

    func closeCardPopup() { closeFloatingEditor() }

    func inspectCard(_ id: UUID) {
        guard currentBoard?.cards.contains(where: { $0.id == id }) == true else { return }
        selectCard(id)
        isReferencesInspectorVisible = false
        isCardInspectorVisible = true
    }

    func closeProperties() {
        CanvasInlineTextEditor.commitAll()
        endFrameEdit(); endConnectionEdit(); finishReferencesEditing()
        isCardInspectorVisible = false; isFrameInspectorVisible = false
        isConnectionInspectorVisible = false; isReferencesInspectorVisible = false
        isInspectorPinned = false
    }

    func togglePinnedProperties() {
        if isInspectorPinned {
            closeProperties()
        } else {
            isInspectorPinned = true
            if let id = selectedCardID { inspectCard(id) }
            else if let id = selectedFrameID { editFrame(id) }
            else if let id = selectedConnectionID { editConnection(id) }
        }
    }

    private func finishNavigationSession(_ original: NoteID) {
        let reference = resolveNoteReference(original)
        CardDraftSession.requestSave(cardID: reference.cardID, namespace: noteNamespace(for: reference))
        finishNoteEditing(reference)
    }

    @discardableResult
    private func insertNote(blocks: [ContentBlock], header: String, boardID: UUID, center: MapPoint) -> NoteID? {
        guard let owner = workspace.boards.first(where: { $0.id == boardID }) else { return nil }
        let offset = Double(owner.cards.count % 5) * 20
        let halfHeight = cardPreset.height.map { $0 / 2 } ?? (ClueCardGeometry.visibleBlocks(blocks).isEmpty ? Double(ClueCardGeometry.minimumShellHeight) / 2 : 100)
        let card = ClueCard(header: header, content: blocks,
            position: MapPoint(x: center.x - cardPreset.width / 2 + offset, y: center.y - halfHeight + offset),
            width: cardPreset.width, height: cardPreset.height, isNote: true,
            automaticallySizesWidth: cardPreset.automaticallySizesWidth)
        mutateBoard(id: boardID, action: "Add note") { $0.cards.append(card) }
        let reference = NoteID(boardID: boardID, cardID: card.id)
        selectedNote = reference
        notesUndoBoardID = boardID
        return reference
    }

    func toggleDetails(_ id: UUID) {
        mutateBoard(action: "Expand details", undoable: false) { board in
            guard let index = board.cards.firstIndex(where: { $0.id == id }),
                  ClueCardGeometry.hasDetails(board.cards[index]) else { return }
            board.cards[index].isDetailsExpanded.toggle()
        }
    }

    func moveCard(_ id: UUID, to point: MapPoint, final: Bool) {
        guard let boardID = currentBoard?.id,
              let boardIndex = workspace.boards.firstIndex(where: { $0.id == boardID }),
              let cardIndex = workspace.boards[boardIndex].cards.firstIndex(where: { $0.id == id }) else { return }
        finishElementResize()
        if dragOrigins[id] == nil {
            let reference = NoteID(boardID: boardID, cardID: id)
            if noteGeometryOrigins[reference] != nil { finishNoteEditing(reference) }
            dragOrigins[id] = workspace.boards[boardIndex].cards[cardIndex].position
        }
        workspace.boards[boardIndex].cards[cardIndex].position = point
        if final {
            if let origin = dragOrigins.removeValue(forKey: id), origin != point {
                var before = workspace.boards[boardIndex]
                before.cards[cardIndex].position = origin
                registerUndo(before: before, action: "Move card")
            }
            CardDraftSession.synchronizeClosingGeometry(card: workspace.boards[boardIndex].cards[cardIndex], fields: [.x, .y], namespace: noteNamespace(for: NoteID(boardID: boardID, cardID: id)))
            scheduleSave()
        }
    }

    func connect(_ a: UUID, from aPort: ConnectionPort, _ b: UUID, to bPort: ConnectionPort) {
        if newConnectionType == .free {
            connectFreely(a, b)
            return
        }
        createConnection(a, b, style: newConnectionStyle, aPort: aPort, bPort: bPort)
    }

    func resizeCard(_ id: UUID, width: Double, height: Double?, final: Bool) {
        finishElementResize()
        let owner = currentBoard?.cards.contains(where: { $0.id == id }) == true
            ? currentBoard : workspace.boards.first(where: { $0.cards.contains { $0.id == id } })
        guard width.isFinite, width > 0, height?.isFinite ?? true,
              let owner,
              let boardIndex = workspace.boards.firstIndex(where: { $0.id == owner.id }),
              let cardIndex = workspace.boards[boardIndex].cards.firstIndex(where: { $0.id == id }) else { return }
        let card = workspace.boards[boardIndex].cards[cardIndex]
        if resizeOrigins[id] == nil {
            let reference = NoteID(boardID: owner.id, cardID: id)
            if noteGeometryOrigins[reference] != nil { finishNoteEditing(reference) }
            resizeOrigins[id] = CardResizeOrigin(boardID: owner.id, width: card.width, height: card.height, automaticallySizesWidth: card.automaticallySizesWidth)
        }
        if abs(width - Double(ClueCardGeometry.displayWidth(for: card))) > 0.001 {
            workspace.boards[boardIndex].cards[cardIndex].width = min(ClueCard.widthRange.upperBound, max(ClueCard.widthRange.lowerBound, width))
            workspace.boards[boardIndex].cards[cardIndex].automaticallySizesWidth = false
        }
        workspace.boards[boardIndex].cards[cardIndex].height = height.map {
            min(ClueCard.heightRange.upperBound, max(Double(ClueCardGeometry.minimumHeight(card)), $0))
        }
        if final {
            if let origin = resizeOrigins.removeValue(forKey: id),
               origin.width != workspace.boards[boardIndex].cards[cardIndex].width || origin.height != workspace.boards[boardIndex].cards[cardIndex].height
                || origin.automaticallySizesWidth != workspace.boards[boardIndex].cards[cardIndex].automaticallySizesWidth {
                var before = workspace.boards[boardIndex]
                before.cards[cardIndex].width = origin.width
                before.cards[cardIndex].height = origin.height
                before.cards[cardIndex].automaticallySizesWidth = origin.automaticallySizesWidth
                registerUndo(before: before, action: "Resize card")
            }
            let reference = NoteID(boardID: owner.id, cardID: id)
            CardDraftSession.synchronizeClosingGeometry(card: workspace.boards[boardIndex].cards[cardIndex], fields: [.width, .height], namespace: noteNamespace(for: reference))
            scheduleSave()
        }
    }

    func cancelCardResize(_ id: UUID) {
        guard let origin = resizeOrigins.removeValue(forKey: id),
              let boardIndex = workspace.boards.firstIndex(where: { $0.id == origin.boardID }),
              let cardIndex = workspace.boards[boardIndex].cards.firstIndex(where: { $0.id == id }) else { return }
        workspace.boards[boardIndex].cards[cardIndex].width = origin.width
        workspace.boards[boardIndex].cards[cardIndex].height = origin.height
        workspace.boards[boardIndex].cards[cardIndex].automaticallySizesWidth = origin.automaticallySizesWidth
        CardDraftSession.synchronizeClosingGeometry(card: workspace.boards[boardIndex].cards[cardIndex], fields: [.width, .height],
            namespace: noteNamespace(for: NoteID(boardID: origin.boardID, cardID: id)))
        scheduleSave()
    }

    func connectFreely(_ a: UUID, _ b: UUID) {
        createConnection(a, b, style: .straight, aPort: nil, bPort: nil, type: .free)
    }

    func editConnection(_ id: UUID) {
        guard currentBoard?.connections.contains(where: { $0.id == id }) == true else { return }
        selectConnection(id)
        isConnectionInspectorVisible = true
    }

    func closeConnectionInspector() {
        endConnectionEdit()
        isConnectionInspectorVisible = false
    }

    private func createConnection(
        _ a: UUID, _ b: UUID, style: ConnectionStyle,
        aPort: ConnectionPort?, bPort: ConnectionPort?, type: ConnectionType = .anchored
    ) {
        guard a != b, let board = currentBoard,
              board.cards.contains(where: { $0.id == a }) || board.frames.contains(where: { $0.id == a }),
              board.cards.contains(where: { $0.id == b }) || board.frames.contains(where: { $0.id == b }) else { return }
        if let existing = board.connections.first(where: { ($0.a == a && $0.b == b) || ($0.a == b && $0.b == a) }) {
            selectConnection(existing.id)
            return
        }
        let edge = Connection(a: a, b: b, style: style, aPort: aPort, bPort: bPort, type: type)
        mutateBoard(action: "Connect cards") { $0.connections.append(edge) }
        selectConnection(edge.id)
    }

    func bindConnectionPorts(_ id: UUID, aPort: ConnectionPort, bPort: ConnectionPort) {
        _ = updateConnection(id) { connection in
            connection.type = .anchored
            connection.aPort = aPort
            connection.bPort = bPort
        }
        selectConnection(id)
    }

    func deleteSelection() {
        finishElementResize()
        if mode == .notes {
            if let selectedNote { deleteNote(selectedNote) }
            return
        }
        let fallback = Set([selectedCardID, selectedFrameID].compactMap { $0 })
        let ids = currentBoard?.expandedSelection(selectedElementIDs.isEmpty ? fallback : selectedElementIDs) ?? []
        if !ids.isEmpty {
            if let board = currentBoard {
                for card in board.cards where ids.contains(card.id) {
                    let reference = NoteID(boardID: board.id, cardID: card.id)
                    retiredNoteReferences.insert(reference)
                    CardDraftSession.cancel(cardID: card.id, namespace: noteNamespace(for: reference))
                }
            }
            mutateBoard(action: ids.count > 1 ? "Delete selection" : selectedCardID != nil ? "Delete card" : "Delete frame") { board in
                board.cards.removeAll { ids.contains($0.id) }
                board.frames.removeAll { ids.contains($0.id) }
                board.connections.removeAll { ids.contains($0.a) || ids.contains($0.b) }
            }
        } else if let id = selectedConnectionID {
            mutateBoard(action: "Delete connection") { $0.connections.removeAll { $0.id == id } }
        }
        clearSelection()
    }

    func setConnectionStyle(_ id: UUID, style: ConnectionStyle) {
        _ = updateConnection(id) { $0.style = style }
    }

    /// A discrete edit still forms one undo step; inspector controls use live
    /// field edits, coalescing high-frequency values into a gesture.
    @discardableResult
    func saveConnection(_ draft: Connection) -> Bool {
        updateConnection(draft.id) { $0 = draft }
    }

    @discardableResult
    func updateConnection(_ id: UUID, field: ConnectionEditField? = nil, _ change: (inout Connection) -> Void) -> Bool {
        guard isReady, !loadFailed,
              let owner = workspace.boards.first(where: { board in
                  board.connections.contains { $0.id == id }
              }),
              let existing = owner.connections.first(where: { $0.id == id }) else { return false }
        var draft = existing
        change(&draft)
        if draft.type == .anchored {
            draft.aPort = draft.aPort ?? .right
            draft.bPort = draft.bPort ?? .left
        }
        guard draft.id == existing.id, draft.a == existing.a, draft.b == existing.b,
              draft.appearance.isValid, (draft.waypoints + draft.freeWaypoints).allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return false }
        guard existing != draft else { return true }
        if let field { startConnectionEdit(id, field: field) }
        else { endConnectionEdit() }
        mutateBoard(id: owner.id, action: "Edit connection", undoable: field == nil) { board in
            guard let index = board.connections.firstIndex(where: { $0.id == id }) else { return }
            board.connections[index] = draft
        }
        if field != nil && !connectionGestureActive {
            connectionEditTask?.cancel()
            connectionEditTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.endConnectionEdit()
            }
        }
        return true
    }

    func beginConnectionEdit(_ id: UUID, field: ConnectionEditField) {
        startConnectionEdit(id, field: field)
        connectionGestureActive = true
        connectionEditTask?.cancel()
    }

    func setConnectionWaypoints(_ id: UUID, waypoints: [MapPoint], final: Bool) {
        guard let connection = workspace.boards.flatMap(\.connections).first(where: { $0.id == id }),
              connection.type == .anchored else { endConnectionEdit(); return }
        if !final { beginConnectionEdit(id, field: .route) }
        _ = updateConnection(id, field: .route) { $0.waypoints = waypoints }
        if final { endConnectionEdit() }
    }

    func setFreeConnectionWaypoints(_ id: UUID, waypoints: [MapPoint], final: Bool) {
        guard let connection = workspace.boards.flatMap(\.connections).first(where: { $0.id == id }),
              connection.type == .free else { endConnectionEdit(); return }
        if !final { beginConnectionEdit(id, field: .route) }
        _ = updateConnection(id, field: .route) { $0.freeWaypoints = waypoints }
        if final { endConnectionEdit() }
    }

    func resetConnectionRoute(_ id: UUID) {
        _ = updateConnection(id) {
            if $0.type == .free { $0.freeWaypoints = [] } else { $0.waypoints = [] }
        }
    }

    private func startConnectionEdit(_ id: UUID, field: ConnectionEditField) {
        if let session = connectionEditSession, session.connection.id == id, session.field == field { return }
        endConnectionEdit()
        guard let board = workspace.boards.first(where: { $0.connections.contains { $0.id == id } }),
              let connection = board.connections.first(where: { $0.id == id }) else { return }
        connectionEditSession = ConnectionEditSession(boardID: board.id, connection: connection, field: field)
    }

    func endConnectionEdit() {
        connectionEditTask?.cancel(); connectionEditTask = nil
        connectionGestureActive = false
        guard let session = connectionEditSession else { return }
        connectionEditSession = nil
        guard var before = workspace.boards.first(where: { $0.id == session.boardID }),
              let index = before.connections.firstIndex(where: { $0.id == session.connection.id }),
              before.connections[index] != session.connection else { return }
        before.connections[index] = session.connection
        registerUndo(before: before, action: "Edit connection")
    }

    func updateViewport(_ viewport: CanvasViewport) {
        guard let index = workspace.boards.firstIndex(where: { $0.id == workspace.selectedBoardID }) else { return }
        guard workspace.boards[index].viewport != viewport else { return }
        workspace.boards[index].viewport = viewport
        scheduleSave()
    }

    func updateVisibleCenter(_ point: MapPoint) { visibleCenter = point }

    func undo() {
        finishElementResize()
        endConnectionEdit(); endFrameEdit()
        if let text = NSApp?.keyWindow?.firstResponder as? NSTextView, let manager = text.undoManager, manager.canUndo {
            manager.undo()
        } else {
            finishReferencesEditing(); commitPendingBoardRename()
            checkpointNoteNavigation()
            routedManager(redo: false).undo()
            undoRevision += 1
        }
    }

    func redo() {
        finishElementResize()
        endConnectionEdit(); endFrameEdit()
        if let text = NSApp?.keyWindow?.firstResponder as? NSTextView, let manager = text.undoManager, manager.canRedo {
            manager.redo()
        } else {
            finishReferencesEditing(); commitPendingBoardRename()
            checkpointNoteNavigation()
            routedManager(redo: true).redo()
            undoRevision += 1
        }
    }

    func importImages(_ urls: [URL], at point: MapPoint? = nil, into cardID: UUID? = nil) {
        importMedia(urls, at: point, into: cardID)
    }

    func importMedia(_ urls: [URL], at point: MapPoint? = nil, into cardID: UUID? = nil) {
        if mode == .notes { checkpointNoteNavigation() }
        guard !isClosing, let owner = mode == .notes ? noteCreationBoard : currentBoard else { return }
        let boardID = owner.id
        let placement = point ?? (mode == .notes ? owner.viewport.origin : visibleCenter)
        let notesContext = mode == .notes ? NotesImportContext(selectedNote: selectedNote,
            selectedBoardID: workspace.selectedBoardID, showsAll: notesShowsAll) : nil
        let repository = assets
        let token = UUID()
        pendingImports[token] = Task {
            defer { pendingImports[token] = nil }
            do {
                let blocks = try await Task.detached(priority: .userInitiated) {
                    var imported: [ContentBlock] = []
                    for url in urls {
                        imported.append(try await repository.importMedia(at: url))
                    }
                    return imported
                }.value
                appendImported(blocks, at: placement, into: cardID, boardID: boardID, notesContext: notesContext)
            } catch { errorMessage = "Could not add media: \(error.localizedDescription)" }
        }
    }

    func importImageData(_ data: Data, at point: MapPoint? = nil, into cardID: UUID? = nil) {
        if mode == .notes { checkpointNoteNavigation() }
        guard !isClosing, let owner = mode == .notes ? noteCreationBoard : currentBoard else { return }
        let boardID = owner.id
        let placement = point ?? (mode == .notes ? owner.viewport.origin : visibleCenter)
        let notesContext = mode == .notes ? NotesImportContext(selectedNote: selectedNote,
            selectedBoardID: workspace.selectedBoardID, showsAll: notesShowsAll) : nil
        let repository = assets
        let token = UUID()
        pendingImports[token] = Task {
            defer { pendingImports[token] = nil }
            do {
                let assetID = try await Task.detached(priority: .userInitiated) {
                    try repository.importImage(data: data)
                }.value
                appendImported([ContentBlock(kind: .image, assetID: assetID)], at: placement, into: cardID,
                               boardID: boardID, notesContext: notesContext)
            } catch { errorMessage = "Could not add image: \(error.localizedDescription)" }
        }
    }

    static let canvasClipboardType = NSPasteboard.PasteboardType("app.cluemap.canvas-selection.v1")

    func copySelection(to clipboard: NSPasteboard = .general, in boardID: UUID? = nil) {
        guard isReady, !loadFailed, !isClosing, mode == .whiteboard,
              let board = currentBoard, boardID == nil || board.id == boardID,
              !selectedElementIDs.isEmpty else { return }
        CanvasInlineTextEditor.commitAll()
        CardDraftSession.checkpointAllOpenSessions(namespacePrefix: assets.directoryURL.absoluteString)
        finishReferencesEditing(); endFrameEdit(); endConnectionEdit()
        guard let updated = currentBoard, updated.id == board.id else { return }
        let snapshot = CanvasSelectionCopy(board: updated, selection: selectedElementIDs)
        guard snapshot.isValid else { return }
        do {
            let data = try JSONEncoder().encode(snapshot)
            clipboard.clearContents()
            clipboard.setData(data, forType: Self.canvasClipboardType)
        } catch { errorMessage = "Could not copy the selection: \(error.localizedDescription)" }
    }

    func paste(at point: MapPoint, from clipboard: NSPasteboard = .general) {
        guard isReady, !loadFailed, !isClosing else { return }
        if mode == .whiteboard, let data = clipboard.data(forType: Self.canvasClipboardType) {
            do {
                let snapshot = try JSONDecoder().decode(CanvasSelectionCopy.self, from: data)
                guard snapshot.isValid, point.x.isFinite, point.y.isFinite else { return }
                CanvasInlineTextEditor.commitAll()
                closeFloatingEditor(); finishReferencesEditing(); endFrameEdit(); endConnectionEdit()
                let copied = try snapshot.materialized(at: point)
                mutateBoard(action: "Paste selection") { board in
                    let existingOrder = board.orderedElementIDs
                    board.cards.append(contentsOf: copied.cards)
                    board.frames.append(contentsOf: copied.frames)
                    board.connections.append(contentsOf: copied.connections)
                    board.groups.append(contentsOf: copied.groups)
                    board.layerOrder = existingOrder + copied.order
                }
                selectElements(Set(copied.order))
            } catch { errorMessage = "Could not paste the selection: \(error.localizedDescription)" }
            return
        }
        if let data = clipboard.data(forType: .png) ?? clipboard.data(forType: .tiff) {
            importImageData(data, at: point)
            return
        }
        if let values = clipboard.readObjects(forClasses: [NSURL.self],
             options: [.urlReadingFileURLsOnly: true]) as? [URL], !values.isEmpty {
            importImages(values, at: point)
            return
        }
        guard let text = clipboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return }
        let isLink = Self.webURL(text) != nil && !text.contains("\n")
        let block = isLink ? ContentBlock(kind: .link, url: text) : ContentBlock(kind: .text, text: text)
        let header = isLink ? (Self.webURL(text)?.host ?? "Link") : String(text.split(separator: "\n").first.map(String.init)?.prefix(32) ?? "New Card")
        if mode == .notes {
            checkpointNoteNavigation()
            guard let owner = noteCreationBoard else { return }
            if let current = selectedNote { finishNavigationSession(current) }
            _ = insertNote(blocks: [block], header: header, boardID: owner.id, center: owner.viewport.origin)
        } else { _ = createCard(at: point, blocks: [block], header: header) }
    }

    static func webURL(_ value: String) -> URL? {
        guard let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
        return url
    }

    static func previewURL(_ value: String) -> URL? {
        if let original = webURL(value) { return original }
        guard let normalized = LinkPreviewURL.normalized(value),
              var components = URLComponents(url: normalized, resolvingAgainstBaseURL: false) else { return nil }
        // Fragments do not distinguish cached pages, but must survive opening
        // a link to a specific wiki heading in the user's browser.
        components.fragment = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines))?.fragment
        return components.url
    }

    func openLink(_ value: String) {
        guard let url = Self.webURL(value) else { errorMessage = "Enter a complete URL."; return }
        NSWorkspace.shared.open(url)
    }

    func openImage(_ assetID: String) {
        do { NSWorkspace.shared.open(try assets.url(for: assetID)) }
        catch { errorMessage = "Could not open image: \(error.localizedDescription)" }
    }

    func flush() async {
        finishElementResize()
        checkpointNoteNavigation()
        while !pendingImports.isEmpty {
            for task in Array(pendingImports.values) { await task.value }
        }
        endConnectionEdit()
        saveTask?.cancel()
        saveTask = nil
        guard !loadFailed, isReady else { return }
        while true {
            let pendingRevision = revision
            await saveNow()
            if saveStatus == .failed || revision == pendingRevision { break }
        }
    }

    func prepareForTermination() {
        finishElementResize()
        commitPendingBoardRename()
        endFrameEdit(); finishReferencesEditing()
        for id in Array(frameDragOrigins.keys) { finishFrameGesture(id, origins: &frameDragOrigins, action: "Move frame") }
        for id in Array(frameResizeOrigins.keys) { finishFrameGesture(id, origins: &frameResizeOrigins, action: "Resize frame") }
        isClosing = true
        editor = nil
        linkPreviews.cancelPendingLoads()
    }
    func cancelTermination() { isClosing = false }

    private func appendImported(_ blocks: [ContentBlock], at point: MapPoint?, into cardID: UUID?, boardID: UUID,
                                notesContext: NotesImportContext? = nil) {
        let resolvedBoardID = cardID.map { resolveNoteReference(NoteID(boardID: boardID, cardID: $0)).boardID } ?? boardID
        guard !blocks.isEmpty, let owner = workspace.boards.first(where: { $0.id == resolvedBoardID }) else { return }
        if let id = cardID {
            // A targeted import is not a request to create another Card when
            // the original Note has since been deleted.
            guard owner.cards.contains(where: { $0.id == id }) else { return }
            mutateBoard(id: resolvedBoardID, action: "Add media") { board in
                guard let index = board.cards.firstIndex(where: { $0.id == id }) else { return }
                board.cards[index].content.append(contentsOf: blocks)
            }
        } else {
            let center = point ?? visibleCenter
            let card = ClueCard(header: "", content: blocks,
                position: MapPoint(x: center.x - ClueCard.defaultWidth / 2, y: center.y - 100))
            mutateBoard(id: boardID, action: "Add media") { $0.cards.append(card) }
            if let context = notesContext {
                notesUndoBoardID = boardID
                if mode == .notes, selectedNote == context.selectedNote,
                   workspace.selectedBoardID == context.selectedBoardID, notesShowsAll == context.showsAll {
                    selectedNote = NoteID(boardID: boardID, cardID: card.id)
                }
            } else if mode == .whiteboard, currentBoard?.id == boardID { selectCard(card.id) }
        }
    }

    private func applyGeometry(from source: ClueCard, fields: Set<CardGeometryField>, to target: inout ClueCard) {
        if fields.contains(.width) { target.width = source.width; target.automaticallySizesWidth = source.automaticallySizesWidth }
        if fields.contains(.height) { target.height = source.height }
        if fields.contains(.x) { target.position.x = source.position.x }
        if fields.contains(.y) { target.position.y = source.position.y }
    }

    private func saveEditorGeometry(_ reference: NoteID, draft: ClueCard, fields: Set<CardGeometryField>) {
        guard let current = card(for: reference) else { return }
        var updated = current
        applyGeometry(from: draft, fields: fields, to: &updated)
        guard updated.width.isFinite, updated.width > 0, updated.position.x.isFinite, updated.position.y.isFinite,
              updated.height.map({ $0.isFinite && $0 > 0 }) ?? true else {
            errorMessage = "Use positive sizes and valid numeric coordinates."; return
        }
        updated.width = min(ClueCard.widthRange.upperBound, updated.width)
        if fields.contains(.height) { updated.height = updated.height.map { min(ClueCard.heightRange.upperBound, max(Double(ClueCardGeometry.minimumHeight(draft)), $0)) } }
        guard updated.width != current.width || updated.height != current.height || updated.position != current.position
                || updated.automaticallySizesWidth != current.automaticallySizesWidth else { return }
        if noteGeometryOrigins[reference] == nil { noteGeometryOrigins[reference] = GeometryOrigin(card: current, fields: fields) }
        else if var origin = noteGeometryOrigins[reference] {
            applyGeometry(from: current, fields: fields.subtracting(origin.fields), to: &origin.card)
            origin.fields.formUnion(fields); noteGeometryOrigins[reference] = origin
        }
        mutateBoard(id: reference.boardID, action: "Edit layout", undoable: false) { board in
            guard let index = board.cards.firstIndex(where: { $0.id == reference.cardID }) else { return }
            applyGeometry(from: updated, fields: fields, to: &board.cards[index])
        }
    }

    func setBoardReferences(_ boardID: UUID, text: String, final: Bool = false) {
        guard !isClosing, !loadFailed, let board = workspace.boards.first(where: { $0.id == boardID }) else { return }
        let destination = ReferenceDestination.board(boardID)
        if referenceDestination != destination { finishReferencesEditing(); referenceDestination = destination }
        if board.references != text {
            if boardReferenceOrigins[boardID] == nil { boardReferenceOrigins[boardID] = BoardReferences(board) }
            mutateBoard(id: boardID, action: "Edit references", undoable: false) { $0.references = text }
        }
        if final { finishReferencesEditing() }
    }

    func setCardReferences(_ original: NoteID, text: String, final: Bool = false) {
        let reference = resolveNoteReference(original)
        guard !isClosing, !loadFailed, var draft = card(for: reference) else { return }
        let destination = ReferenceDestination.card(reference)
        if referenceDestination != destination { finishReferencesEditing(); finishNoteEditing(reference); referenceDestination = destination }
        draft.references = text
        saveNote(reference, draft: draft, final: false)
        CardDraftSession.synchronizeReferences(cardID: reference.cardID, references: text, namespace: noteNamespace(for: reference))
        if final { finishReferencesEditing() }
    }

    func setBoardReferencesTextStyle(_ boardID: UUID, style: TextStyle?) {
        guard !isClosing, !loadFailed, style?.isValid ?? true,
              let board = workspace.boards.first(where: { $0.id == boardID }) else { return }
        let destination = ReferenceDestination.board(boardID)
        if referenceDestination != destination { finishReferencesEditing(); referenceDestination = destination }
        guard board.referencesTextStyle != style else { return }
        if boardReferenceOrigins[boardID] == nil { boardReferenceOrigins[boardID] = BoardReferences(board) }
        mutateBoard(id: boardID, action: "Edit references", undoable: false) { $0.referencesTextStyle = style }
    }

    func setCardReferencesTextStyle(_ original: NoteID, style: TextStyle?) {
        let reference = resolveNoteReference(original)
        guard !isClosing, !loadFailed, style?.isValid ?? true, var draft = card(for: reference) else { return }
        let destination = ReferenceDestination.card(reference)
        if referenceDestination != destination { finishReferencesEditing(); finishNoteEditing(reference); referenceDestination = destination }
        draft.referencesTextStyle = style
        saveNote(reference, draft: draft, final: false)
        CardDraftSession.synchronizeReferencesTextStyle(cardID: reference.cardID, style: style, namespace: noteNamespace(for: reference))
    }

    func finishReferencesEditing() {
        let destination = referenceDestination
        referenceDestination = nil
        switch destination {
        case .card(let reference): finishNoteEditing(reference)
        case .board(let id):
            if let original = boardReferenceOrigins.removeValue(forKey: id),
               var before = workspace.boards.first(where: { $0.id == id }), BoardReferences(before) != original {
                original.apply(to: &before); registerUndo(before: before, action: "Edit references")
            }
        case nil: break
        }
    }

    func toggleReferencesInspector() {
        closeFloatingEditor()
        endFrameEdit(); endConnectionEdit(); finishReferencesEditing()
        isReferencesInspectorVisible.toggle()
        if isReferencesInspectorVisible {
            isCardInspectorVisible = false; isFrameInspectorVisible = false; isConnectionInspectorVisible = false
        }
    }
    func closeReferencesInspector() { finishReferencesEditing(); isReferencesInspectorVisible = false }

    @discardableResult func createPresetFrame(at point: MapPoint? = nil) -> UUID? {
        createFrame(at: point, shape: .roundedRectangle, preset: framePreset)
    }

    @discardableResult func createFrame(at point: MapPoint? = nil, shape: FrameShape = .rectangle, preset: FramePresetSettings? = nil) -> UUID? {
        guard !isClosing, !loadFailed, mode == .whiteboard, currentBoard != nil else { return nil }
        finishReferencesEditing(); endFrameEdit()
        let center = point ?? visibleCenter
        let width = preset?.width ?? (shape == .text ? ClueCard.defaultWidth : ClueFrame.defaultWidth)
        let height = preset?.height ?? (shape == .text ? Double(MapTheme.cardHeaderHeight) : ClueFrame.defaultHeight)
        let frame = ClueFrame(title: "",
            position: MapPoint(x: center.x - width / 2, y: center.y - height / 2),
            width: width, height: height, appearance: preset?.appearance ?? ClueFrame.defaultAppearance,
            shape: shape, text: shape == .text ? L10n.text("Text") : "",
            fillColor: preset.map { $0.filled ? $0.fillColor : nil } ?? nil,
            fillOpacity: preset?.fillOpacity ?? 0.15, cornerRadius: preset?.cornerRadius ?? 18)
        mutateBoard(action: "Add frame") { $0.frames.append(frame) }
        selectFrame(frame.id)
        return frame.id
    }

    func selectFrame(_ id: UUID?, revealInspector: Bool = true) {
        if id != nil { closeFloatingEditor() }
        finishElementResize()
        endConnectionEdit(); endFrameEdit(); finishReferencesEditing()
        selectedFrameID = id; selectedCardID = nil; selectedConnectionID = nil
        selectedElementIDs = id.map { currentBoard?.expandedSelection([$0]) ?? [$0] } ?? []
        isConnectionInspectorVisible = false; isReferencesInspectorVisible = false
        isCardInspectorVisible = false
        isFrameInspectorVisible = id != nil && (revealInspector || isInspectorPinned)
    }
    func editFrame(_ id: UUID) {
        guard currentBoard?.frames.contains(where: { $0.id == id }) == true else { return }
        selectFrame(id); isFrameInspectorVisible = true
    }
    func saveFrameText(_ id: UUID, text: String, colorRanges: [TextColorRange]? = nil, in boardID: UUID) {
        guard !isClosing, workspace.boards.first(where: { $0.id == boardID })?.frames.contains(where: { $0.id == id && ($0.shape == .text || $0.fillColor != nil) }) == true else { return }
        endFrameEdit()
        mutateBoard(id: boardID, action: "Edit text") { board in
            if let index = board.frames.firstIndex(where: { $0.id == id }) {
                board.frames[index].text = text
                if let colorRanges {
                    board.frames[index].textColorRanges = colorRanges.filter { $0.fits(utf16Length: text.utf16.count) }
                } else {
                    board.frames[index].textColorRanges.removeAll { !$0.fits(utf16Length: text.utf16.count) }
                }
            }
        }
    }
    func convertFrameToCard(_ id: UUID, in boardID: UUID? = nil) {
        guard !isClosing, let board = workspace.boards.first(where: { $0.id == (boardID ?? currentBoard?.id) }),
              let frame = board.frames.first(where: { $0.id == id && $0.shape == .roundedRectangle && $0.fillColor != nil }) else { return }
        endFrameEdit()
        finishReferencesEditing()
        let content = ContentBlock(kind: .text, text: frame.text, textStyle: frame.textStyle,
            textColorRanges: frame.textColorRanges.filter { $0.fits(utf16Length: frame.text.utf16.count) })
        let card = ClueCard(header: frame.title, content: [content], position: frame.position,
            width: frame.width, height: max(frame.height, ClueCard.heightRange.lowerBound), automaticallySizesWidth: false,
            headerTextStyle: frame.titleTextStyle)
        let elementOrder = board.orderedElementIDs
        mutateBoard(id: board.id, action: "Convert frame to Card") { board in
            board.frames.removeAll { $0.id == frame.id }
            board.cards.append(card)
            for index in board.connections.indices {
                if board.connections[index].a == frame.id { board.connections[index].a = card.id }
                if board.connections[index].b == frame.id { board.connections[index].b = card.id }
            }
            for index in board.groups.indices {
                board.groups[index].memberIDs = board.groups[index].memberIDs.map { $0 == frame.id ? card.id : $0 }
            }
            board.layerOrder = elementOrder.map { $0 == frame.id ? card.id : $0 }
        }
        selectCard(card.id)
        isCardInspectorVisible = true
        isFrameInspectorVisible = false
    }
    func closeFrameInspector() { endFrameEdit(); isFrameInspectorVisible = false }
    func beginFrameEdit(_ id: UUID) {
        guard frameEditOrigin?.frame.id != id, let board = currentBoard, let frame = board.frames.first(where: { $0.id == id }) else { return }
        endFrameEdit(); frameEditOrigin = FrameOrigin(boardID: board.id, frame: frame)
    }
    func endFrameEdit() {
        frameGestureActive = false
        frameEditTask?.cancel(); frameEditTask = nil
        guard let original = frameEditOrigin else { return }
        frameEditOrigin = nil
        guard var before = workspace.boards.first(where: { $0.id == original.boardID }),
              let index = before.frames.firstIndex(where: { $0.id == original.frame.id }), before.frames[index] != original.frame else { return }
        before.frames[index] = original.frame; registerUndo(before: before, action: "Edit frame")
    }
    func setFrameEditingGesture(_ editing: Bool) {
        if editing {
            endFrameEdit()
            if let id = selectedFrameID { beginFrameEdit(id); frameGestureActive = true }
        } else { endFrameEdit() }
    }
    func updateFrame(_ id: UUID, coalescing: Bool = false, _ change: (inout ClueFrame) -> Void) {
        guard !isClosing, let board = currentBoard, let index = board.frames.firstIndex(where: { $0.id == id }) else { return }
        var frame = board.frames[index]; change(&frame)
        guard frame.isValid else {
            errorMessage = "Frame properties require positive finite dimensions, a nonnegative finite corner radius, and valid colors, opacity and typography."
            return
        }
        if coalescing { beginFrameEdit(id) } else { endFrameEdit() }
        mutateBoard(id: board.id, action: "Edit frame", undoable: !coalescing) { $0.frames[index] = frame }
        if coalescing && !frameGestureActive {
            frameEditTask?.cancel()
            frameEditTask = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                guard !Task.isCancelled else { return }; endFrameEdit()
            }
        }
    }
    func moveFrame(_ id: UUID, to point: MapPoint, final: Bool) {
        guard !isClosing, point.x.isFinite, point.y.isFinite, let board = currentBoard, let index = board.frames.firstIndex(where: { $0.id == id }) else { return }
        finishElementResize()
        endFrameEdit()
        if frameDragOrigins[id] == nil { frameDragOrigins[id] = FrameOrigin(boardID: board.id, frame: board.frames[index]) }
        workspace.boards[workspace.boards.firstIndex(where: { $0.id == board.id })!].frames[index].position = point
        if final { finishFrameGesture(id, origins: &frameDragOrigins, action: "Move frame") }
    }
    func resizeFrame(_ id: UUID, width: Double, height: Double, final: Bool) {
        guard !isClosing, width.isFinite, width > 0, height.isFinite, height > 0, let board = currentBoard,
              let index = board.frames.firstIndex(where: { $0.id == id }) else { return }
        finishElementResize()
        endFrameEdit()
        if frameResizeOrigins[id] == nil { frameResizeOrigins[id] = FrameOrigin(boardID: board.id, frame: board.frames[index]) }
        let boardIndex = workspace.boards.firstIndex(where: { $0.id == board.id })!
        workspace.boards[boardIndex].frames[index].width = width; workspace.boards[boardIndex].frames[index].height = height
        if final { finishFrameGesture(id, origins: &frameResizeOrigins, action: "Resize frame") }
    }
    private func finishFrameGesture(_ id: UUID, origins: inout [UUID: FrameOrigin], action: String) {
        guard let original = origins.removeValue(forKey: id), var before = workspace.boards.first(where: { $0.id == original.boardID }),
              let index = before.frames.firstIndex(where: { $0.id == id }) else { return }
        if before.frames[index] != original.frame { before.frames[index] = original.frame; registerUndo(before: before, action: action) }
        scheduleSave()
    }

    func beginBoardImport() {
        guard isReady, !loadFailed, !isClosing, mode == .whiteboard, let board = currentBoard else { return }
        isSettingsVisible = false
        CanvasInlineTextEditor.commitAll()
        closeFloatingEditor()
        finishReferencesEditing()
        endFrameEdit()
        boardImportRequest = BoardImportRequest(boardID: board.id, boardName: board.name)
    }

    func importBoardJSON(_ text: String, into boardID: UUID) async throws {
        func checkDestination() throws {
            guard isReady, !loadFailed, !isClosing, mode == .whiteboard, currentBoard?.id == boardID else {
                throw BoardExchangeError("The destination Board is no longer active. Reopen Import on the intended Board.")
            }
        }
        try checkDestination()
        var imported = try await Task.detached(priority: .userInitiated) {
            try BoardExchange.decode(text).materialize()
        }.value
        try Task.checkCancellation()
        try checkDestination()
        var sizes: [UUID: CGSize] = [:]
        for card in imported.cards {
            sizes[card.id] = try BoardImportMeasurement.size(of: card, assets: assets)
            await Task.yield()
            try Task.checkCancellation()
            try checkDestination()
        }
        for index in imported.frames.indices {
            let size = BoardImportMeasurement.size(of: imported.frames[index])
            imported.frames[index].height = size.height
            sizes[imported.frames[index].id] = size
        }
        // Finalize owned drafts before taking the current geometry snapshot.
        CanvasInlineTextEditor.commitAll()
        closeFloatingEditor()
        finishReferencesEditing()
        endFrameEdit()
        finishElementResize()
        guard let board = currentBoard else { throw BoardExchangeError("The destination Board was removed.") }
        let occupied = board.cards.map {
            CGRect(x: $0.position.x, y: $0.position.y, width: ClueCardGeometry.displayWidth(for: $0), height: 1)
        } + board.frames.map {
            CGRect(x: $0.position.x, y: $0.position.y, width: $0.width, height: $0.height)
                .insetBy(dx: -max(8, $0.appearance.width), dy: -8)
        }
        let orderedSizes = try imported.order.map { id in
            guard let size = sizes[id] else { throw BoardExchangeError("Could not prepare every imported element.") }
            return size
        }
        let origin = CGPoint(x: visibleCenter.x, y: visibleCenter.y)
        // Layout is bounded (at most 100 nodes); no existing element is moved.
        let positions = BoardImportLayout.positions(sizes: orderedSizes, occupied: occupied, preferredOrigin: origin)
        let positionsByID = Dictionary(uniqueKeysWithValues: zip(imported.order, positions))
        for index in imported.cards.indices {
            guard let point = positionsByID[imported.cards[index].id], point.x.isFinite, point.y.isFinite else {
                throw BoardExchangeError("Could not place the imported Cards safely.")
            }
            imported.cards[index].position = MapPoint(x: point.x, y: point.y)
        }
        for index in imported.frames.indices {
            guard let point = positionsByID[imported.frames[index].id], point.x.isFinite, point.y.isFinite else {
                throw BoardExchangeError("Could not place the imported shapes safely.")
            }
            imported.frames[index].position = MapPoint(x: point.x, y: point.y)
        }
        try Task.checkCancellation()
        try checkDestination()
        let metadata = [imported.title, imported.references].filter { !$0.isEmpty }.joined(separator: "\n\n")
        mutateBoard(id: boardID, action: "Import AI board") { board in
            board.layerOrder = board.orderedElementIDs + imported.order
            board.cards.append(contentsOf: imported.cards)
            board.frames.append(contentsOf: imported.frames)
            board.connections.append(contentsOf: imported.connections)
            if !metadata.isEmpty {
                board.references = [board.references, metadata].filter { !$0.isEmpty }.joined(separator: "\n\n")
            }
            if let first = positions.first, let size = orderedSizes.first {
                board.viewport.origin = MapPoint(x: first.x + size.width / 2, y: first.y + size.height / 2)
                board.viewport.isCentered = true
            }
        }
        canvasFocusNote = nil
        selectElements(Set(imported.order))
    }

    private func mutateBoard(id: UUID? = nil, action: String, undoable: Bool = true, _ mutation: (inout ClueBoard) -> Void) {
        if undoable { finishElementResize() }
        if undoable { endConnectionEdit() }
        guard !loadFailed, let index = workspace.boards.firstIndex(where: { $0.id == (id ?? workspace.selectedBoardID) }) else { return }
        let before = workspace.boards[index]
        mutation(&workspace.boards[index])
        guard before != workspace.boards[index] else { return }
        let oldIDs = Set(before.orderedElementIDs)
        let order = workspace.boards[index].orderedElementIDs
        if order.contains(where: { !oldIDs.contains($0) }) {
            workspace.boards[index].layerOrder = order.filter { oldIDs.contains($0) } + order.filter { !oldIDs.contains($0) }
        }
        normalizeBoardElements(&workspace.boards[index])
        if undoable { registerUndo(before: before, action: action) }
        scheduleSave()
    }

    private func normalizeBoardElements(_ board: inout ClueBoard) {
        let available = Set(board.cards.map(\.id) + board.frames.map(\.id))
        board.layerOrder.removeAll { !available.contains($0) }
        board.groups = board.groups.compactMap { group in
            let members = group.memberIDs.filter { available.contains($0) }
            return members.count >= 2 ? ClueGroup(id: group.id, memberIDs: members) : nil
        }
    }

    private func registerUndo(before: ClueBoard, action: String, route: UndoRoute? = nil, expectedCardIDs: Set<UUID>? = nil) {
        let manager = manager(for: before.id)
        let expected = expectedCardIDs ?? Set(workspace.boards.first(where: { $0.id == before.id })?.cards.map(\.id) ?? [])
        let entry = recordUndoRoute(manager: manager, boardID: before.id, existing: route)
        let standalone = !manager.isUndoing && !manager.isRedoing
        if standalone { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.restoreBoard(before, action: action, route: entry, expectedCardIDs: expected) }
        }
        manager.setActionName(L10n.text(action))
        if standalone { manager.endUndoGrouping() }
    }

    private func restoreBoard(_ snapshot: ClueBoard, action: String, route: UndoRoute? = nil, expectedCardIDs: Set<UUID>) {
        guard let index = workspace.boards.firstIndex(where: { $0.id == snapshot.id }) else { return }
        let current = workspace.boards[index]
        var restored = snapshot
        restored.viewport = current.viewport
        restored.cards.removeAll { resolveNoteReference(NoteID(boardID: snapshot.id, cardID: $0.id)).boardID != snapshot.id }
        // A Board's older history cannot remove Cards that arrived later
        // through a transfer, or recreate Cards that now belong elsewhere.
        let arrivals = current.cards.filter { card in
            let reference = NoteID(boardID: current.id, cardID: card.id)
            return !expectedCardIDs.contains(card.id) && noteRedirects.values.contains { resolveNoteReference($0) == reference }
        }
        for card in arrivals {
            if let existing = restored.cards.firstIndex(where: { $0.id == card.id }) { restored.cards[existing] = card }
            else { restored.cards.append(card) }
        }
        let cardIDs = Set(restored.cards.map(\.id))
        let endpointIDs = cardIDs.union(restored.frames.map(\.id))
        for removed in current.cards where !cardIDs.contains(removed.id) {
            let reference = NoteID(boardID: current.id, cardID: removed.id)
            retiredNoteReferences.insert(reference)
            CardDraftSession.cancel(cardID: removed.id, namespace: noteNamespace(for: reference))
            if editor?.reference == reference { editor = nil }
        }
        restored.connections.removeAll { !endpointIDs.contains($0.a) || !endpointIDs.contains($0.b) }
        let arrivalIDs = Set(arrivals.map(\.id))
        for edge in current.connections where arrivalIDs.contains(edge.a) || arrivalIDs.contains(edge.b) {
            if endpointIDs.contains(edge.a), endpointIDs.contains(edge.b), !restored.connections.contains(where: { $0.id == edge.id }) {
                restored.connections.append(edge)
            }
        }
        normalizeBoardElements(&restored)
        registerUndo(before: current, action: action, route: route, expectedCardIDs: cardIDs)
        workspace.boards[index] = restored
        for card in restored.cards {
            let reference = NoteID(boardID: restored.id, cardID: card.id)
            CardDraftSession.synchronize(card: card, namespace: noteNamespace(for: reference))
        }
        if let selectedConnectionID, restored.connections.contains(where: { $0.id == selectedConnectionID }) {
            selectedCardID = nil
        } else { clearSelection() }
        repairNoteSelection()
        scheduleSave()
    }

    private func recordUndoRoute(manager: UndoManager, boardID: UUID, existing: UndoRoute?) -> UndoRoute {
        let route: UndoRoute
        if let existing { route = existing }
        else { undoSequence += 1; route = UndoRoute(id: UUID(), boardID: boardID, sequence: undoSequence) }
        if manager.isUndoing {
            undoRoutes[boardID]?.removeAll { $0.id == route.id }
            redoRoutes[boardID, default: []].append(route)
        } else if manager.isRedoing {
            redoRoutes[boardID]?.removeAll { $0.id == route.id }
            undoRoutes[boardID, default: []].append(route)
        } else {
            redoRoutes[boardID] = []
            undoRoutes[boardID, default: []].append(route)
        }
        if transferBoards.contains(boardID) { lastTransferManagerBoardID = boardID }
        return route
    }

    /// A transfer spans two Boards. While following that transaction, command
    /// Undo/Redo routes to its chronological owner rather than whichever folder
    /// became selected after the move. Explicit folder selection exits this
    /// context and retains the original per-Board history behavior.
    private func routedManager(redo: Bool) -> UndoManager {
        guard !transferBoards.isEmpty else { return undoManager }
        let candidates = transferBoards.compactMap { boardID -> UndoRoute? in
            let candidate = manager(for: boardID)
            guard redo ? candidate.canRedo : candidate.canUndo else { return nil }
            return redo ? redoRoutes[boardID]?.last : undoRoutes[boardID]?.last
        }
        let route = redo ? candidates.min(by: { $0.sequence < $1.sequence }) : candidates.max(by: { $0.sequence < $1.sequence })
        guard let route else { return undoManager }
        lastTransferManagerBoardID = route.boardID
        return manager(for: route.boardID)
    }

    private func scheduleSave() {
        guard !loadFailed else { return }
        revision += 1
        saveStatus = .pending
        saveTask?.cancel()
        saveTask = Task {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard !Task.isCancelled else { return }
            await saveNow()
        }
    }

    private func saveNow() async {
        let snapshot = workspace
        let savingRevision = revision
        saveStatus = .saving
        do {
            try await repository.save(snapshot)
            if revision == savingRevision { saveStatus = .saved }
        } catch {
            saveStatus = .failed
            errorMessage = "Could not save. Your edits are still available in this window.\n\(error.localizedDescription)"
        }
    }
}
