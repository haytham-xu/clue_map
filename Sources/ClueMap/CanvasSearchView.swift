import ClueMapCore
import SwiftUI

struct CanvasSearchView: View {
    enum Scope: Hashable, Sendable { case board, all }
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store: AppStore
    let scope: Scope
    @State private var query = ""
    @State private var activeScope: Scope?
    @State private var results: [CardSearchResult] = []
    @State private var completedRequest: Request?
    @FocusState private var focusedScope: Scope?

    private struct Request: Equatable, Sendable {
        let workspace: WorkspaceDocument
        let boardID: UUID?
        let query: String
        let scope: Scope?
    }
    private var request: Request {
        Request(workspace: store.workspace, boardID: activeScope == .board ? store.currentBoard?.id : nil,
            query: query, scope: activeScope)
    }
    private var showsResults: Bool {
        activeScope != nil && !request.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        searchField(scope, title: scope == .board ? "Search current Board" : "Search all Boards",
            query: $query, identifier: scope == .board ? "clue-map-search-board" : "clue-map-search-all")
        .overlay(alignment: scope == .board ? .topTrailing : .topLeading) {
            if showsResults {
                VStack(spacing: 0) {
                if completedRequest != request {
                    ProgressView().controlSize(.small).padding(12)
                } else if results.isEmpty {
                    Text(L10n.text("No matching cards")).font(.system(size: 12)).foregroundStyle(.secondary).padding(12)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(results) { result in
                                Button {
                                    focusedScope = nil
                                    activeScope = nil
                                    store.showCardInWhiteboard(result.reference)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(verbatim: result.title.isEmpty ? L10n.text("Untitled card") : result.title)
                                            .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                        if !result.excerpt.isEmpty {
                                            Text(verbatim: result.excerpt).font(.system(size: 11)).lineLimit(2).foregroundStyle(.secondary)
                                        }
                                        Text(verbatim: result.boardName).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 16).padding(.vertical, 9).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .accessibilityLabel(result.title.isEmpty ? L10n.text("Untitled card") : result.title)
                                    .accessibilityValue(result.boardName)
                                    .accessibilityIdentifier("clue-map-search-result-" + result.id.id)
                                Divider()
                            }
                        }
                    }.frame(height: min(220, CGFloat(results.count) * 76))
                }
                }
                .frame(width: 340)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                .offset(y: 38)
            }
        }
        .onChange(of: focusedScope) { _, scope in
            if let scope { activeScope = scope }
        }
        .onChange(of: store.workspace.selectedBoardID) { _, _ in
            if activeScope == .board { activeScope = nil; focusedScope = nil }
        }
        .onExitCommand { activeScope = nil; focusedScope = nil }
        .task(id: request) {
            let snapshot = request
            guard snapshot.scope != nil, !snapshot.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                results = []; completedRequest = snapshot; return
            }
            let matches = await Task.detached(priority: .userInitiated) {
                CardSearch.results(workspace: snapshot.workspace, boardID: snapshot.boardID, query: snapshot.query)
            }.value
            guard !Task.isCancelled else { return }
            results = matches; completedRequest = snapshot
        }
    }

    private func searchField(_ scope: Scope, title: String, query: Binding<String>, identifier: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L10n.text(scope == .board ? "Search Board" : title), text: query).textFieldStyle(.plain)
                .focused($focusedScope, equals: scope)
                .accessibilityLabel(L10n.text(title)).accessibilityIdentifier(identifier)
                .onChange(of: query.wrappedValue) { _, _ in activeScope = scope }
                .onSubmit {
                    guard completedRequest == request, let result = results.first else { return }
                    focusedScope = nil; activeScope = nil
                    store.showCardInWhiteboard(result.reference)
                }
            if !query.wrappedValue.isEmpty {
                Button { query.wrappedValue = ""; focusedScope = scope } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel(L10n.text("Clear search"))
            }
        }.font(.system(size: 12)).padding(8)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6))
    }
}
