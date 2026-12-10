import ClueMapCore
import Combine
import Foundation

/// A closing popover can outlive its view while an import completes. The draft
/// owns that work and commits once; only an explicit Cancel abandons changes.
@MainActor
final class CardDraftSession: ObservableObject {
    private static var openSessions: [UUID: CardDraftSession] = [:]
    private var registryID: UUID?
    private var namespace: String?
    @Published var draft: ClueCard
    @Published private(set) var location: NoteID?
    @Published var destinationBoardID: UUID?
    @Published private(set) var geometryEdits = Set<CardGeometryField>()
    @Published private(set) var importsInFlight = 0
    @Published var error: String?
    private enum Disposition { case editing, saveRequested, cancelled, finished }
    private var disposition = Disposition.editing
    private var activePresentations = 0

    func attachPresentation() { activePresentations += 1 }
    func detachPresentation() {
        activePresentations = max(0, activePresentations - 1)
        if activePresentations == 0 { requestSave() }
    }
    private let save: (ClueCard) -> Void
    private let reportError: (String) -> Void
    private var checkpointAction: ((ClueCard) -> Void)?
    private var folderSaveAction: ((NoteID, ClueCard, UUID, Bool) -> NoteID?)?
    private var editorSaveAction: ((NoteID, ClueCard, UUID, Bool, Set<CardGeometryField>) -> NoteID?)?
    private var folderErrorMessage: String?

    init(card: ClueCard, reportError: @escaping (String) -> Void = { _ in },
         checkpoint: ((ClueCard) -> Void)? = nil, location: NoteID? = nil,
         folderSave: ((NoteID, ClueCard, UUID, Bool) -> NoteID?)? = nil,
         editorSave: ((NoteID, ClueCard, UUID, Bool, Set<CardGeometryField>) -> NoteID?)? = nil,
         save: @escaping (ClueCard) -> Void) {
        draft = card
        self.save = save
        self.reportError = reportError
        checkpointAction = checkpoint
        self.location = location
        destinationBoardID = location?.boardID
        folderSaveAction = folderSave
        editorSaveAction = editorSave
    }

    static func reusable(card: ClueCard, namespace: String, reportError: @escaping (String) -> Void,
                         checkpoint: ((ClueCard) -> Void)? = nil, location: NoteID? = nil,
                         folderSave: ((NoteID, ClueCard, UUID, Bool) -> NoteID?)? = nil,
                         editorSave: ((NoteID, ClueCard, UUID, Bool, Set<CardGeometryField>) -> NoteID?)? = nil,
                         save: @escaping (ClueCard) -> Void) -> CardDraftSession {
        if let session = openSessions.values.first(where: { $0.namespace == namespace && $0.draft.id == card.id }) {
            session.disposition = .editing
            // A still-importing draft can move between the panel and Notes.
            // Its owner stays the same, while autosave follows its presentation.
            session.checkpointAction = checkpoint
            session.folderSaveAction = folderSave
            session.editorSaveAction = editorSave
            var updated = session.draft
            if !session.geometryEdits.contains(.x) { updated.position.x = card.position.x }
            if !session.geometryEdits.contains(.y) { updated.position.y = card.position.y }
            if !session.geometryEdits.contains(.width) {
                updated.width = card.width
                updated.automaticallySizesWidth = card.automaticallySizesWidth
            }
            if !session.geometryEdits.contains(.height) { updated.height = card.height }
            updated.isDetailsExpanded = card.isDetailsExpanded
            if updated != session.draft { session.draft = updated }
            if session.location == nil { session.location = location }
            if session.destinationBoardID == nil { session.destinationBoardID = session.location?.boardID }
            return session
        }
        let session = CardDraftSession(card: card, reportError: reportError, checkpoint: checkpoint,
                                      location: location, folderSave: folderSave, editorSave: editorSave, save: save)
        let id = UUID()
        session.registryID = id
        session.namespace = namespace
        openSessions[id] = session
        return session
    }

    static func saveOpenSessionsAndWait() async {
        while !openSessions.isEmpty {
            for session in Array(openSessions.values) { session.requestSave() }
            if !openSessions.isEmpty { try? await Task.sleep(for: .milliseconds(15)) }
        }
    }

    static func requestSave(cardID: UUID, namespace: String) {
        for session in Array(openSessions.values) where session.draft.id == cardID && session.namespace == namespace {
            session.requestSave()
        }
    }

    static func checkpointAllOpenSessions(namespacePrefix: String? = nil) {
        for session in Array(openSessions.values) {
            if let namespacePrefix, session.namespace?.hasPrefix(namespacePrefix) != true { continue }
            session.checkpoint()
        }
    }

    static func cancel(cardID: UUID, namespace: String) {
        for session in Array(openSessions.values) where session.draft.id == cardID && session.namespace == namespace {
            session.cancel()
        }
    }

    static func synchronize(card: ClueCard, namespace: String) {
        for session in Array(openSessions.values) where session.draft.id == card.id && session.namespace == namespace {
            session.reloadFromExternal(card)
        }
    }

    static func synchronizeReferences(cardID: UUID, references: String, namespace: String) {
        for session in Array(openSessions.values) where session.draft.id == cardID && session.namespace == namespace {
            guard session.disposition == .editing || session.disposition == .saveRequested else { continue }
            if session.draft.references != references { session.draft.references = references }
        }
    }

    static func synchronizeReferencesTextStyle(cardID: UUID, style: TextStyle?, namespace: String) {
        for session in Array(openSessions.values) where session.draft.id == cardID && session.namespace == namespace {
            guard session.disposition == .editing || session.disposition == .saveRequested else { continue }
            if session.draft.referencesTextStyle != style { session.draft.referencesTextStyle = style }
        }
    }
    static func synchronizeClosingGeometry(card: ClueCard, fields: Set<CardGeometryField>, namespace: String) {
        for session in Array(openSessions.values) where session.draft.id == card.id && session.namespace == namespace && session.disposition == .saveRequested {
            var updated = session.draft
            if fields.contains(.width) { updated.width = card.width; updated.automaticallySizesWidth = card.automaticallySizesWidth }
            if fields.contains(.height) { updated.height = card.height }
            if fields.contains(.x) { updated.position.x = card.position.x }
            if fields.contains(.y) { updated.position.y = card.position.y }
            session.geometryEdits.subtract(fields); session.draft = updated
        }
    }

    static func relocate(cardID: UUID, fromNamespace: String, toNamespace: String, reference: NoteID) {
        for session in Array(openSessions.values) where session.draft.id == cardID && session.namespace == fromNamespace {
            session.namespace = toNamespace
            session.location = reference
            session.destinationBoardID = reference.boardID
        }
    }

    /// Persist the current text without ending the editing/import session.
    /// Blank editing blocks remain addressable until the final save cleans them.
    func checkpoint() {
        guard disposition == .editing || disposition == .saveRequested else { return }
        var result = draft
        result.header = result.header.trimmingCharacters(in: .whitespacesAndNewlines)
        if !saveToFolder(result, final: false) { checkpointAction?(result) }
    }

    /// Structural Undo updates the owned content, not the lifetime of imports.
    /// Ordinary autosave echoes deliberately never call this method.
    func reloadFromExternal(_ card: ClueCard) {
        guard disposition == .editing || disposition == .saveRequested, card.id == draft.id else { return }
        geometryEdits.removeAll()
        draft = card
    }

    /// Keep geometry intent separate from the Card's saved layout. A later
    /// checkpoint applies only fields explicitly edited in the metadata rail.
    func collapseRemovedContent(from previous: ClueCard) {
        guard !geometryEdits.contains(.height), ClueCardGeometry.hasHeader(draft),
              !ClueCardGeometry.visibleBlocks(previous.content).isEmpty,
              ClueCardGeometry.visibleBlocks(draft.content).isEmpty else { return }
        updateGeometry(.height, value: nil)
    }

    @discardableResult
    func updateGeometry(_ field: CardGeometryField, value: Double?) -> Bool {
        guard disposition == .editing else { return false }
        switch field {
        case .width:
            guard let value, value.isFinite, value > 0, value <= ClueCard.widthRange.upperBound else { return false }
            guard draft.width != value || draft.automaticallySizesWidth else { return true }
            geometryEdits.insert(.width)
            draft.automaticallySizesWidth = false
            draft.width = value
        case .height:
            guard value.map({ $0.isFinite && ClueCard.heightRange.contains($0) }) ?? true else { return false }
            guard draft.height != value else { return true }
            geometryEdits.insert(.height)
            draft.height = value
        case .x:
            guard let value, value.isFinite else { return false }
            guard draft.position.x != value else { return true }
            geometryEdits.insert(.x)
            draft.position.x = value
        case .y:
            guard let value, value.isFinite else { return false }
            guard draft.position.y != value else { return true }
            geometryEdits.insert(.y)
            draft.position.y = value
        }
        return true
    }

    private func unregister() {
        if let registryID { Self.openSessions[registryID] = nil }
        registryID = nil
    }

    @discardableResult func beginImport() -> Bool {
        guard disposition == .editing else { return false }
        importsInFlight += 1
        error = nil
        return true
    }

    func completeImport(_ blocks: [ContentBlock], error: String? = nil,
                        isDetails: Bool, anchor: ContentInsertionAnchor, replacingBlockID: UUID? = nil) {
        guard importsInFlight > 0 else { return }
        importsInFlight -= 1
        guard disposition != .cancelled && disposition != .finished else { return }
        if let error {
            self.error = error
            folderErrorMessage = nil
            if disposition == .saveRequested { reportError(error) }
        }
        var items = isDetails ? draft.details : draft.content
        if let replacingBlockID, let first = blocks.first,
           first.kind == .image || first.kind == .video,
           let index = items.firstIndex(where: { $0.id == replacingBlockID && $0.assetID == nil }) {
            // A type switch keeps the owned import destination. Populate only
            // its asset, retaining the current kind, text, URL and typography.
            items[index].assetID = first.assetID
            ContentInsertionAnchor.after(replacingBlockID, in: items).insert(Array(blocks.dropFirst()), into: &items)
        } else if replacingBlockID == nil {
            anchor.insert(blocks, into: &items)
        }
        // A removed or already-filled template slot must not
        // create a new row when its pending replacement arrives.
        if isDetails { draft.details = items } else { draft.content = items }
        finishIfReady()
    }

    func requestSave() {
        guard disposition == .editing || disposition == .saveRequested else { return }
        disposition = .saveRequested
        finishIfReady()
    }

    func cancel() {
        guard disposition != .finished else { return }
        disposition = .cancelled
        unregister()
    }

    private func finishIfReady() {
        guard disposition == .saveRequested, importsInFlight == 0 else { return }
        disposition = .finished
        unregister()
        var result = draft
        result.header = result.header.trimmingCharacters(in: .whitespacesAndNewlines)
        result.content.removeAll(where: Self.isEmpty)
        result.details.removeAll(where: Self.isEmpty)
        if !saveToFolder(result, final: true) { save(result) }
    }

    /// Folder callbacks always receive the current owner, including an owner
    /// changed by Undo while an import was pending. Legacy staged edits keep
    /// their original callback when folder-aware saving is not configured.
    private func saveToFolder(_ result: ClueCard, final: Bool) -> Bool {
        guard let location, editorSaveAction != nil || folderSaveAction != nil else { return false }
        let destination = destinationBoardID ?? location.boardID
        let fields = geometryEdits
        let savedReference: NoteID?
        if let editorSaveAction {
            savedReference = editorSaveAction(location, result, destination, final, fields)
        } else {
            savedReference = folderSaveAction?(location, result, destination, final)
        }
        guard let saved = savedReference, saved.cardID == result.id else {
            let message = "This note could not be saved to its folder."
            error = message
            folderErrorMessage = message
            if final { reportError(message) }
            return true
        }
        if editorSaveAction != nil {
            // A synchronous save may refresh or retarget a still-live draft.
            // Do not clear a new edit introduced while applying the snapshot.
            for field in fields where geometryValue(field, in: draft) == geometryValue(field, in: result) {
                geometryEdits.remove(field)
            }
        }
        self.location = saved
        destinationBoardID = saved.boardID
        if let namespace {
            let prefix = namespace.lastIndex(of: "#").map { String(namespace[..<$0]) } ?? namespace
            self.namespace = prefix + "#" + saved.boardID.uuidString
        }
        if saved.boardID != destination {
            let message = "Could not change folder. Your content was kept in its original folder."
            error = message
            folderErrorMessage = message
            if final { reportError(message) }
        } else {
            if let folderErrorMessage, error == folderErrorMessage { error = nil }
            folderErrorMessage = nil
        }
        return true
    }

    private func geometryValue(_ field: CardGeometryField, in card: ClueCard) -> Double? {
        switch field {
        case .width: card.width
        case .height: card.height
        case .x: card.position.x
        case .y: card.position.y
        }
    }

    private static func isEmpty(_ block: ContentBlock) -> Bool {
        // Type changes retain hidden payloads, including media destinations.
        block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && block.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && block.assetID == nil
    }
}
