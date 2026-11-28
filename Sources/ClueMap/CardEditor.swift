import AppKit
import ClueMapCore
import SwiftUI
import UniformTypeIdentifiers

struct CardEditor: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: CardDraftSession
    @FocusState private var focusedBlockID: UUID?
    let assets: AssetRepository
    private let linkPreviews: LinkPreviewStore?
    private let closeAction: (() -> Void)?
    private let editorHeight: CGFloat

    init(card: ClueCard, assets: AssetRepository, save: @escaping (ClueCard) -> Void,
         reportError: @escaping (String) -> Void = { _ in }, close: (() -> Void)? = nil, height: CGFloat = 730,
         linkPreviews: LinkPreviewStore? = nil) {
        _session = StateObject(wrappedValue: CardDraftSession.reusable(card: card, namespace: assets.directoryURL.absoluteString,
                                                                    reportError: reportError, save: save))
        self.assets = assets
        self.linkPreviews = linkPreviews
        closeAction = close
        editorHeight = height
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Title").font(.system(size: 12, weight: .semibold))
                        TextField("Title (optional)", text: $session.draft.header).textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("clue-map-editor-title")
                        Text("Leave empty to show only the content.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    contentSection(title: "Content", subtitle: "Visible on the board when it contains blocks", items: $session.draft.content, isDetails: false)
                    contentSection(title: "Details", subtitle: "Shown when added; collapsed by default", items: $session.draft.details, isDetails: true)
                }.padding(24)
            }
            Divider()
            HStack {
                if session.importsInFlight > 0 { ProgressView().controlSize(.small) }
                if let error = session.error { Text(error).font(.caption).foregroundStyle(.red).lineLimit(2) }
                Spacer()
                EditorActionButton(title: "Cancel", identifier: "clue-map-editor-cancel", small: false) {
                    session.cancel(); closeEditor()
                }.fixedSize()
                EditorActionButton(title: "Done", identifier: "clue-map-editor-done", small: false, isDefault: true) {
                    session.requestSave(); closeEditor()
                }.fixedSize()
            }.padding(18)
        }
        .frame(width: 640, height: editorHeight)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDisappear { session.requestSave() }
    }

    private func closeEditor() { if let closeAction { closeAction() } else { dismiss() } }

    private func contentSection(title: String, subtitle: String, items: Binding<[ContentBlock]>, isDetails: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            insertionBar(items: items, isDetails: isDetails, anchor: .start(in: items.wrappedValue), atStart: true)
            if items.wrappedValue.isEmpty {
                HStack {
                    Image(systemName: "square.dashed").foregroundStyle(.tertiary)
                    Text("Insert a block above. Mix text, links, images and videos.").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                }.padding(16).background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10))
            }
            ForEach(items) { block in
                let blockID = block.wrappedValue.id
                EditorBlockRow(block: block, assets: assets, linkPreviews: linkPreviews, focusedBlockID: $focusedBlockID,
                    moveUp: { move(blockID, in: items, offset: -1) },
                    moveDown: { move(blockID, in: items, offset: 1) },
                    remove: { items.wrappedValue.removeAll { $0.id == blockID } })
                insertionBar(items: items, isDetails: isDetails,
                             anchor: .after(blockID, in: items.wrappedValue), atStart: false)
            }
        }
    }

    private func insertionBar(items: Binding<[ContentBlock]>, isDetails: Bool,
                              anchor: ContentInsertionAnchor, atStart: Bool) -> some View {
        BlockInsertionBar(atStart: atStart, importing: session.importsInFlight > 0,
            insertText: { insert(kind: .text, at: anchor, into: items) },
            insertLink: { insert(kind: .link, at: anchor, into: items) },
            insertImage: { chooseMedia(video: false, isDetails: isDetails, at: anchor) },
            insertVideo: { chooseMedia(video: true, isDetails: isDetails, at: anchor) },
            pasteImage: { pasteImage(isDetails: isDetails, at: anchor) })
        .accessibilityIdentifier("clue-map-insertion-\(isDetails ? "details" : "content")-\(anchor.previousID?.uuidString ?? "start")")
    }

    private func insert(kind: ContentKind, at anchor: ContentInsertionAnchor, into items: Binding<[ContentBlock]>) {
        let block = ContentBlock(kind: kind)
        var updated = items.wrappedValue
        anchor.insert([block], into: &updated)
        items.wrappedValue = updated
        focusedBlockID = block.id
        session.error = nil
    }

    private func move(_ id: UUID, in items: Binding<[ContentBlock]>, offset: Int) {
        guard let index = items.wrappedValue.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + offset
        guard items.wrappedValue.indices.contains(destination) else { return }
        items.wrappedValue.swapAt(index, destination)
    }

    private func chooseMedia(video: Bool, isDetails: Bool, at anchor: ContentInsertionAnchor) {
        let repository = assets
        let draftSession = session
        guard draftSession.beginImport() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = video ? [.movie] : [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Add to this card"
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            Task { @MainActor in
                guard response == .OK else {
                    draftSession.completeImport([], isDetails: isDetails, anchor: anchor)
                    return
                }
                let urls = panel.urls
                do {
                    let blocks = try await Task.detached(priority: .userInitiated) {
                        var blocks: [ContentBlock] = []
                        for url in urls { blocks.append(try await repository.importMedia(at: url)) }
                        return blocks
                    }.value
                    draftSession.completeImport(blocks, isDetails: isDetails, anchor: anchor)
                } catch { draftSession.completeImport([], error: error.localizedDescription, isDetails: isDetails, anchor: anchor) }
            }
        }
        if let parent = NSApp.keyWindow ?? NSApp.mainWindow { panel.beginSheetModal(for: parent, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }

    private func pasteImage(isDetails: Bool, at anchor: ContentInsertionAnchor) {
        guard let data = NSPasteboard.general.data(forType: .png) ?? NSPasteboard.general.data(forType: .tiff) else {
            session.error = "No image on the clipboard. You can drag in an image file."
            return
        }
        let repository = assets
        let draftSession = session
        guard draftSession.beginImport() else { return }
        Task {
            do {
                let id = try await Task.detached(priority: .userInitiated) { try repository.importImage(data: data) }.value
                let block = ContentBlock(kind: .image, assetID: id)
                draftSession.completeImport([block], isDetails: isDetails, anchor: anchor)
            } catch { draftSession.completeImport([], error: error.localizedDescription, isDetails: isDetails, anchor: anchor) }
        }
    }
}

private struct EditorBlockRow: View {
    @Binding var block: ContentBlock
    let assets: AssetRepository
    let linkPreviews: LinkPreviewStore?
    let focusedBlockID: FocusState<UUID?>.Binding
    let moveUp: () -> Void
    let moveDown: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(.secondary)
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Button(action: moveUp) { Image(systemName: "arrow.up") }.help("Move up")
                Button(action: moveDown) { Image(systemName: "arrow.down") }.help("Move down")
                Button(action: remove) { Image(systemName: "trash") }.help("Remove block")
            }.buttonStyle(.borderless).font(.system(size: 11))
            editor
        }.padding(12).background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.075), lineWidth: 0.7))
    }

    private var title: String {
        switch block.kind { case .text: return "Text"; case .link: return "Link"; case .image: return "Image"; case .video: return "Video" }
    }
    private var symbol: String {
        switch block.kind { case .text: return "text.alignleft"; case .link: return "link"; case .image: return "photo"; case .video: return "video" }
    }

    @ViewBuilder private var editor: some View {
        switch block.kind {
        case .text:
            TextEditor(text: $block.text).font(.system(size: 13)).scrollContentBackground(.hidden)
                .focused(focusedBlockID, equals: block.id)
                .frame(minHeight: 75, maxHeight: 120)
                .padding(5).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        case .link:
            TextField("Display name (optional)", text: $block.text).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("clue-map-link-name-\(block.id.uuidString)")
            TextField("https://…", text: $block.url).textFieldStyle(.roundedBorder)
                .focused(focusedBlockID, equals: block.id)
                .accessibilityIdentifier("clue-map-link-url-\(block.id.uuidString)")
            HStack(spacing: 10) {
                Picker("Link display", selection: $block.linkDisplayMode) {
                    Text("Link").tag(LinkDisplayMode.link)
                    Text("Preview").tag(LinkDisplayMode.preview)
                }.pickerStyle(.segmented).labelsHidden()
                    .accessibilityLabel("Link display mode")
                    .accessibilityIdentifier("clue-map-link-mode-\(block.id.uuidString)")
                if block.linkDisplayMode == .preview, let linkPreviews {
                    LinkPreviewRefreshButton(block: block, linkPreviews: linkPreviews)
                }
            }
            if block.linkDisplayMode == .preview, let linkPreviews {
                LinkPreviewView(block: block, assets: assets, linkPreviews: linkPreviews,
                    openLink: { rawURL in
                        if let url = AppStore.previewURL(rawURL) { NSWorkspace.shared.open(url) }
                    }, loadDelay: .milliseconds(400))
                LinkPreviewEditorStatus(block: block, linkPreviews: linkPreviews)
            }
        case .image:
            if let id = block.assetID { AssetThumbnail(assetID: id, assets: assets, height: 160) }
        case .video:
            if let id = block.assetID { VideoPreview(assetID: id, assets: assets).frame(height: 180) }
        }
    }
}

private struct LinkPreviewRefreshButton: View {
    let block: ContentBlock
    @ObservedObject var linkPreviews: LinkPreviewStore

    var body: some View {
        let state = linkPreviews.state(for: block.url)
        EditorActionButton(title: "Refresh", symbol: "arrow.clockwise",
            identifier: "clue-map-link-refresh-\(block.id.uuidString)", label: "Refresh link preview",
            enabled: !state.isLoading && LinkPreviewURL.normalized(block.url) != nil) {
                let rawURL = block.url
                Task { await linkPreviews.load(rawURL, refresh: true) }
            }.fixedSize()
    }
}

private struct LinkPreviewEditorStatus: View {
    let block: ContentBlock
    @ObservedObject var linkPreviews: LinkPreviewStore

    var body: some View {
        let state = linkPreviews.state(for: block.url)
        Group {
            if state.error != nil {
                Text(state.snapshot == nil ? "Preview unavailable. Open the link or try Refresh."
                     : "Could not refresh. The saved preview is still available.")
            } else if state.isLoading, state.snapshot != nil {
                Text("Loading preview…")
            } else if let snapshot = state.snapshot {
                Text("Saved preview").help(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened))
            }
        }.font(.system(size: 11)).foregroundStyle(.secondary)
            .accessibilityIdentifier("clue-map-link-preview-status-\(block.id.uuidString)")
    }
}

private struct BlockInsertionBar: View {
    let atStart: Bool
    let importing: Bool
    let insertText: () -> Void
    let insertLink: () -> Void
    let insertImage: () -> Void
    let insertVideo: () -> Void
    let pasteImage: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            Text(atStart ? "Start" : "Insert here")
                .font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 54, alignment: .leading)
            EditorActionButton(title: "Text", symbol: "plus", identifier: "clue-map-insert-text",
                               label: "Insert text here", action: insertText).fixedSize()
            EditorActionButton(title: "Link", symbol: "plus", identifier: "clue-map-insert-link",
                               label: "Insert a link here", action: insertLink).fixedSize()
            EditorActionButton(title: "Image", symbol: "plus", identifier: "clue-map-insert-image",
                               label: "Insert an image here", enabled: !importing, action: insertImage).fixedSize()
            EditorActionButton(title: "Video", symbol: "plus", identifier: "clue-map-insert-video",
                               label: "Insert a video here", enabled: !importing, action: insertVideo).fixedSize()
            EditorActionButton(title: "", symbol: "doc.on.clipboard", identifier: "clue-map-insert-paste-image",
                               label: "Paste an image here", enabled: !importing, action: pasteImage).fixedSize()
            Spacer(minLength: 0)
        }
        .font(.system(size: 11)).controlSize(.small).buttonStyle(.bordered)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Color.primary.opacity(hovering ? 0.045 : 0.018), in: RoundedRectangle(cornerRadius: 8))
        .onHover { hovering = $0 }
    }
}

private struct EditorActionButton: NSViewRepresentable {
    let title: String
    var symbol: String?
    let identifier: String
    var label: String?
    var enabled = true
    var small = true
    var isDefault = false
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.pressed))
        button.bezelStyle = .rounded
        updateNSView(button, context: context)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.title = title
        button.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.controlSize = small ? .small : .regular
        button.font = .systemFont(ofSize: small ? 11 : 12)
        button.isEnabled = enabled
        button.keyEquivalent = isDefault ? "\r" : ""
        button.bezelColor = isDefault ? MapTheme.accentNS : nil
        button.contentTintColor = isDefault ? .white : nil
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(label ?? title)
        button.toolTip = label
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSButton, context: Context) -> CGSize? { nsView.intrinsicContentSize }
    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func pressed() { action() }
    }
}
