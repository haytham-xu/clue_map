import AppKit
import ClueMapCore
import Combine
import Foundation

struct EditorRequest: Identifiable {
    let id: UUID
    let card: ClueCard
}

enum ConnectionEditField: Equatable { case width, color, opacity, route }

@MainActor
final class AppStore: ObservableObject {
    enum SaveStatus { case loading, saved, pending, saving, failed }

    @Published private(set) var workspace = WorkspaceDocument()
    @Published private(set) var saveStatus: SaveStatus = .loading
    @Published var selectedCardID: UUID?
    @Published var selectedConnectionID: UUID?
    @Published var newConnectionStyle: ConnectionStyle = .polyline
    @Published var newConnectionType: ConnectionType = .free
    @Published var isSidebarCollapsed = false
    @Published var isConnectionInspectorVisible = false
    @Published var editor: EditorRequest?
    @Published var errorMessage: String?
    @Published private(set) var isReady = false
    @Published private(set) var isClosing = false
    @Published private(set) var undoRevision = 0

    let assets: AssetRepository
    let repository: WorkspaceRepository
    let linkPreviews: LinkPreviewStore
    private var saveTask: Task<Void, Never>?
    private var pendingImports: [UUID: Task<Void, Never>] = [:]
    private var revision = 0
    private var loadFailed = false
    private var undoManagers: [UUID: UndoManager] = [:]
    private var dragOrigins: [UUID: MapPoint] = [:]
    private struct CardResizeOrigin {
        let boardID: UUID
        let width: Double
        let height: Double?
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
    private(set) var visibleCenter = MapPoint(x: 0, y: 0)

    init(directoryURL: URL, previewFetcher: any LinkPreviewFetching = LinkPreviewFetcher()) {
        repository = WorkspaceRepository(directoryURL: directoryURL)
        let assetRepository = AssetRepository(directoryURL: directoryURL.appendingPathComponent("Assets", isDirectory: true))
        assets = assetRepository
        linkPreviews = LinkPreviewStore(repository: LinkPreviewRepository(
            directoryURL: directoryURL.appendingPathComponent("LinkPreviews", isDirectory: true),
            assets: assetRepository, fetcher: previewFetcher))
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

    var undoManager: UndoManager {
        guard let id = currentBoard?.id else { return UndoManager() }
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
                let board = ClueBoard(name: "My First Board")
                workspace = WorkspaceDocument(selectedBoardID: board.id, boards: [board])
                scheduleSave()
            }
            if !workspace.boards.contains(where: { $0.id == workspace.selectedBoardID }) {
                workspace.selectedBoardID = workspace.boards.first?.id
            }
            isReady = true
            if saveStatus == .loading { saveStatus = .saved }
        } catch {
            loadFailed = true
            saveStatus = .failed
            errorMessage = "Could not open local data. The existing file was preserved.\n\(error.localizedDescription)"
        }
    }

    func createBoard(name: String = "New Board") {
        endConnectionEdit()
        guard !loadFailed, !isClosing else { return }
        let board = ClueBoard(name: name)
        workspace.boards.append(board)
        workspace.selectedBoardID = board.id
        clearSelection()
        scheduleSave()
    }

    func selectBoard(_ id: UUID) {
        endConnectionEdit()
        guard workspace.boards.contains(where: { $0.id == id }) else { return }
        workspace.selectedBoardID = id
        clearSelection()
        scheduleSave()
    }

    func renameBoard(_ id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutateBoard(id: id, action: "Rename board") { $0.name = trimmed }
    }

    @discardableResult
    func createCard(at point: MapPoint? = nil, blocks: [ContentBlock] = [], header: String = "") -> UUID? {
        guard !isClosing, let board = currentBoard else { return nil }
        let center = point ?? visibleCenter
        let offset = Double(board.cards.count % 5) * 20
        let initialHalfHeight = ClueCardGeometry.visibleBlocks(blocks).isEmpty
            ? (header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Double(ClueCardGeometry.minimumShellHeight) / 2 : Double(MapTheme.cardHeaderHeight) / 2)
            : 100
        let position = MapPoint(x: center.x - ClueCard.defaultWidth / 2 + offset,
                                y: center.y - initialHalfHeight + offset)
        let card = ClueCard(header: header, content: blocks, position: position)
        mutateBoard(action: "Add card") { $0.cards.append(card) }
        selectCard(card.id)
        return card.id
    }

    func createAndEditCard(at point: MapPoint? = nil) {
        if let id = createCard(at: point) { editCard(id) }
    }

    func selectCard(_ id: UUID?) {
        endConnectionEdit()
        selectedCardID = id
        selectedConnectionID = nil
        isConnectionInspectorVisible = false
    }

    func selectConnection(_ id: UUID?) {
        if selectedConnectionID != id { endConnectionEdit() }
        selectedConnectionID = id
        selectedCardID = nil
        isConnectionInspectorVisible = id != nil
    }

    func clearSelection() {
        endConnectionEdit()
        selectedCardID = nil
        selectedConnectionID = nil
        isConnectionInspectorVisible = false
    }

    func editCard(_ id: UUID) {
        guard !isClosing, let card = currentBoard?.cards.first(where: { $0.id == id }) else { return }
        editor = EditorRequest(id: id, card: card)
    }

    func saveCard(_ draft: ClueCard) {
        guard let owner = workspace.boards.first(where: { $0.cards.contains(where: { $0.id == draft.id }) }) else { return }
        mutateBoard(id: owner.id, action: "Edit card") { board in
            guard let index = board.cards.firstIndex(where: { $0.id == draft.id }) else { return }
            var updated = draft
            updated.position = board.cards[index].position
            updated.width = board.cards[index].width
            updated.height = board.cards[index].height
            updated.isDetailsExpanded = ClueCardGeometry.hasDetails(updated) && board.cards[index].isDetailsExpanded
            board.cards[index] = updated
        }
        if editor?.id == draft.id { editor = nil }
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
        if dragOrigins[id] == nil { dragOrigins[id] = workspace.boards[boardIndex].cards[cardIndex].position }
        workspace.boards[boardIndex].cards[cardIndex].position = point
        if final {
            if let origin = dragOrigins.removeValue(forKey: id), origin != point {
                var before = workspace.boards[boardIndex]
                before.cards[cardIndex].position = origin
                registerUndo(before: before, action: "Move card")
            }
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
        guard width.isFinite, height?.isFinite ?? true,
              let owner = workspace.boards.first(where: { $0.cards.contains { $0.id == id } }),
              let boardIndex = workspace.boards.firstIndex(where: { $0.id == owner.id }),
              let cardIndex = workspace.boards[boardIndex].cards.firstIndex(where: { $0.id == id }) else { return }
        let card = workspace.boards[boardIndex].cards[cardIndex]
        if resizeOrigins[id] == nil {
            resizeOrigins[id] = CardResizeOrigin(boardID: owner.id, width: card.width, height: card.height)
        }
        workspace.boards[boardIndex].cards[cardIndex].width = min(ClueCard.widthRange.upperBound, max(ClueCard.widthRange.lowerBound, width))
        workspace.boards[boardIndex].cards[cardIndex].height = height.map {
            min(ClueCard.heightRange.upperBound, max(Double(ClueCardGeometry.minimumHeight(card)), $0))
        }
        if final {
            if let origin = resizeOrigins.removeValue(forKey: id),
               origin.width != workspace.boards[boardIndex].cards[cardIndex].width || origin.height != workspace.boards[boardIndex].cards[cardIndex].height {
                var before = workspace.boards[boardIndex]
                before.cards[cardIndex].width = origin.width
                before.cards[cardIndex].height = origin.height
                registerUndo(before: before, action: "Resize card")
            }
            scheduleSave()
        }
    }

    func cancelCardResize(_ id: UUID) {
        guard let origin = resizeOrigins.removeValue(forKey: id),
              let boardIndex = workspace.boards.firstIndex(where: { $0.id == origin.boardID }),
              let cardIndex = workspace.boards[boardIndex].cards.firstIndex(where: { $0.id == id }) else { return }
        workspace.boards[boardIndex].cards[cardIndex].width = origin.width
        workspace.boards[boardIndex].cards[cardIndex].height = origin.height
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
              board.cards.contains(where: { $0.id == a }), board.cards.contains(where: { $0.id == b }) else { return }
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
        if let id = selectedCardID {
            mutateBoard(action: "Delete card") { board in
                board.cards.removeAll { $0.id == id }
                board.connections.removeAll { $0.a == id || $0.b == id }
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
        endConnectionEdit()
        if let text = NSApp?.keyWindow?.firstResponder as? NSTextView, let manager = text.undoManager, manager.canUndo {
            manager.undo()
        } else {
            undoManager.undo()
            undoRevision += 1
        }
    }

    func redo() {
        endConnectionEdit()
        if let text = NSApp?.keyWindow?.firstResponder as? NSTextView, let manager = text.undoManager, manager.canRedo {
            manager.redo()
        } else {
            undoManager.redo()
            undoRevision += 1
        }
    }

    func importImages(_ urls: [URL], at point: MapPoint? = nil, into cardID: UUID? = nil) {
        importMedia(urls, at: point, into: cardID)
    }

    func importMedia(_ urls: [URL], at point: MapPoint? = nil, into cardID: UUID? = nil) {
        guard !isClosing, let boardID = currentBoard?.id else { return }
        let placement = point ?? visibleCenter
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
                appendImported(blocks, at: placement, into: cardID, boardID: boardID)
            } catch { errorMessage = "Could not add media: \(error.localizedDescription)" }
        }
    }

    func importImageData(_ data: Data, at point: MapPoint? = nil, into cardID: UUID? = nil) {
        guard !isClosing, let boardID = currentBoard?.id else { return }
        let placement = point ?? visibleCenter
        let repository = assets
        let token = UUID()
        pendingImports[token] = Task {
            defer { pendingImports[token] = nil }
            do {
                let assetID = try await Task.detached(priority: .userInitiated) {
                    try repository.importImage(data: data)
                }.value
                appendImported([ContentBlock(kind: .image, assetID: assetID)], at: placement, into: cardID, boardID: boardID)
            } catch { errorMessage = "Could not add image: \(error.localizedDescription)" }
        }
    }

    func paste(at point: MapPoint) {
        let clipboard = NSPasteboard.general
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
        _ = createCard(at: point, blocks: [block], header: header)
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
        isClosing = true
        editor = nil
        linkPreviews.cancelPendingLoads()
    }
    func cancelTermination() { isClosing = false }

    private func appendImported(_ blocks: [ContentBlock], at point: MapPoint?, into cardID: UUID?, boardID: UUID) {
        guard !blocks.isEmpty, let owner = workspace.boards.first(where: { $0.id == boardID }) else { return }
        if let id = cardID, owner.cards.contains(where: { $0.id == id }) {
            mutateBoard(id: boardID, action: "Add media") { board in
                guard let index = board.cards.firstIndex(where: { $0.id == id }) else { return }
                board.cards[index].content.append(contentsOf: blocks)
            }
        } else {
            let center = point ?? visibleCenter
            let card = ClueCard(header: "", content: blocks,
                position: MapPoint(x: center.x - ClueCard.defaultWidth / 2, y: center.y - 100))
            mutateBoard(id: boardID, action: "Add media") { $0.cards.append(card) }
            if currentBoard?.id == boardID { selectCard(card.id) }
        }
    }

    private func mutateBoard(id: UUID? = nil, action: String, undoable: Bool = true, _ mutation: (inout ClueBoard) -> Void) {
        if undoable { endConnectionEdit() }
        guard !loadFailed, let index = workspace.boards.firstIndex(where: { $0.id == (id ?? workspace.selectedBoardID) }) else { return }
        let before = workspace.boards[index]
        mutation(&workspace.boards[index])
        guard before != workspace.boards[index] else { return }
        if undoable { registerUndo(before: before, action: action) }
        scheduleSave()
    }

    private func registerUndo(before: ClueBoard, action: String) {
        let manager: UndoManager
        if let existing = undoManagers[before.id] { manager = existing }
        else { manager = UndoManager(); manager.levelsOfUndo = 100; manager.groupsByEvent = false; undoManagers[before.id] = manager }
        let standalone = !manager.isUndoing && !manager.isRedoing
        if standalone { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.restoreBoard(before, action: action) }
        }
        manager.setActionName(action)
        if standalone { manager.endUndoGrouping() }
        undoRevision += 1
    }

    private func restoreBoard(_ snapshot: ClueBoard, action: String) {
        guard let index = workspace.boards.firstIndex(where: { $0.id == snapshot.id }) else { return }
        let current = workspace.boards[index]
        registerUndo(before: current, action: action)
        var restored = snapshot
        restored.viewport = current.viewport
        workspace.boards[index] = restored
        if let selectedConnectionID, restored.connections.contains(where: { $0.id == selectedConnectionID }) {
            selectedCardID = nil
        } else { clearSelection() }
        scheduleSave()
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
