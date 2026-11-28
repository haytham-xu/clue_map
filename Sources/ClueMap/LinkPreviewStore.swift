import ClueMapCore
import Combine
import Foundation

struct LinkPreviewState: Equatable, Sendable {
    var snapshot: LinkPreviewSnapshot?
    var isLoading: Bool
    var error: String?

    init(snapshot: LinkPreviewSnapshot? = nil, isLoading: Bool = false, error: String? = nil) {
        self.snapshot = snapshot
        self.isLoading = isLoading
        self.error = error
    }
}

/// Owns loads independently of a card/editor view lifetime. No preview result
/// changes the card draft or creates a document undo step.
@MainActor
final class LinkPreviewStore: ObservableObject {
    @Published private(set) var states: [String: LinkPreviewState] = [:]
    private let repository: LinkPreviewRepository
    private struct Pending { let id: UUID; let task: Task<Void, Never> }
    private var pending: [String: Pending] = [:]
    private var completed: Set<String> = []
    private var cancellationBarrier: Task<Void, Never>?

    init(repository: LinkPreviewRepository) { self.repository = repository }

    func state(for rawURL: String) -> LinkPreviewState {
        guard let url = LinkPreviewURL.normalized(rawURL) else {
            return LinkPreviewState(error: rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil : LinkPreviewRepositoryError.invalidURL.localizedDescription)
        }
        return states[url.absoluteString] ?? LinkPreviewState()
    }

    func load(_ rawURL: String, refresh: Bool = false) async {
        guard let url = LinkPreviewURL.normalized(rawURL) else { return }
        let key = url.absoluteString
        if let existing = pending[key] { await existing.task.value; return }
        if !refresh, completed.contains(key) { return }
        let id = UUID()
        let previous = states[key]?.snapshot
        states[key] = LinkPreviewState(snapshot: previous, isLoading: true)
        let barrier = cancellationBarrier
        let task = Task { [weak self, repository] in
            await barrier?.value
            guard !Task.isCancelled else { return }
            var snapshot = previous
            if snapshot == nil {
                snapshot = await repository.cached(for: url)
                guard !Task.isCancelled, let self, self.pending[key]?.id == id else { return }
                self.states[key] = LinkPreviewState(snapshot: snapshot, isLoading: refresh || snapshot == nil)
            }
            if !refresh, let snapshot {
                self?.finish(key: key, id: id, snapshot: snapshot, error: nil)
                return
            }
            do {
                let loaded = try await repository.load(url: url, forceRefresh: refresh, onMetadata: { [weak self] preview in
                    await self?.publishMetadata(preview, key: key, id: id)
                })
                guard !Task.isCancelled else { return }
                self?.finish(key: key, id: id, snapshot: loaded, error: nil)
            } catch is CancellationError {
                self?.finish(key: key, id: id, snapshot: snapshot, error: nil, completed: false)
            } catch {
                guard !Task.isCancelled else { return }
                self?.finish(key: key, id: id, snapshot: snapshot,
                    error: snapshot == nil ? "Preview unavailable. Open this link in your browser."
                        : "Could not refresh. Showing the saved preview.")
            }
        }
        pending[key] = Pending(id: id, task: task)
        await task.value
    }

    func cancelPendingLoads() {
        let requests = pending
        pending.removeAll()
        for (key, request) in requests {
            request.task.cancel()
            states[key] = LinkPreviewState(snapshot: states[key]?.snapshot)
        }
        let prior = cancellationBarrier
        cancellationBarrier = Task { [repository] in
            await prior?.value
            await repository.cancelPendingLoads()
        }
    }

    private func publishMetadata(_ snapshot: LinkPreviewSnapshot, key: String, id: UUID) {
        guard let request = pending[key], request.id == id, !request.task.isCancelled else { return }
        var preview = snapshot
        if let previous = states[key]?.snapshot, previous.metadata.imageURL == preview.metadata.imageURL {
            preview.imageAssetID = previous.imageAssetID
        }
        states[key] = LinkPreviewState(snapshot: preview, isLoading: true)
    }

    private func finish(key: String, id: UUID, snapshot: LinkPreviewSnapshot?, error: String?, completed: Bool = true) {
        guard pending[key]?.id == id else { return }
        states[key] = LinkPreviewState(snapshot: snapshot, error: error)
        pending[key] = nil
        if completed { self.completed.insert(key) }
    }
}
