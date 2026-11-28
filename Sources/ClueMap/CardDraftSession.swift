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
    @Published private(set) var importsInFlight = 0
    @Published var error: String?
    private enum Disposition { case editing, saveRequested, cancelled, finished }
    private var disposition = Disposition.editing
    private let save: (ClueCard) -> Void
    private let reportError: (String) -> Void

    init(card: ClueCard, reportError: @escaping (String) -> Void = { _ in }, save: @escaping (ClueCard) -> Void) {
        draft = card
        self.save = save
        self.reportError = reportError
    }

    static func reusable(card: ClueCard, namespace: String, reportError: @escaping (String) -> Void,
                         save: @escaping (ClueCard) -> Void) -> CardDraftSession {
        if let session = openSessions.values.first(where: { $0.namespace == namespace && $0.draft.id == card.id }) {
            session.disposition = .editing
            return session
        }
        let session = CardDraftSession(card: card, reportError: reportError, save: save)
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
                        isDetails: Bool, anchor: ContentInsertionAnchor) {
        guard importsInFlight > 0 else { return }
        importsInFlight -= 1
        guard disposition != .cancelled && disposition != .finished else { return }
        if let error {
            self.error = error
            if disposition == .saveRequested { reportError(error) }
        }
        if isDetails { anchor.insert(blocks, into: &draft.details) }
        else { anchor.insert(blocks, into: &draft.content) }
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
        save(result)
    }

    private static func isEmpty(_ block: ContentBlock) -> Bool {
        switch block.kind {
        case .text: block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .link: block.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .image, .video: block.assetID == nil
        }
    }
}
