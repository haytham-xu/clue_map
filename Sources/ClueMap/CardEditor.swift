import AppKit
import ClueMapCore
import SwiftUI
import UniformTypeIdentifiers

enum CardEditorPresentation: Equatable { case panel, inspector, notes, popup, layout }

struct CardEditor: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: CardDraftSession
    @FocusState private var focusedBlockID: UUID?
    @FocusState private var titleFocused: Bool
    @State private var headerHintDismissed = false
    @State private var notesDetailsExpanded = false
    @State private var checkpointTask: Task<Void, Never>?
    let assets: AssetRepository
    private let linkPreviews: LinkPreviewStore?
    private let closeAction: (() -> Void)?
    private let editorHeight: CGFloat
    private let presentation: CardEditorPresentation
    private let currentCard: ClueCard
    private let synchronizationRevision: Int
    private let endEditing: (() -> Void)?
    private let folders: [ClueBoard]
    private let initialLocation: NoteID?
    private let headerPlaceholder: String?
    private var isNotes: Bool { presentation == .notes }
    private var isInspector: Bool { presentation == .inspector }
    private var autosaves: Bool { isNotes || isInspector || presentation == .popup || presentation == .layout }
    private var ownsSession: Bool { initialLocation == nil || session.location == initialLocation }

    init(card: ClueCard, assets: AssetRepository, save: @escaping (ClueCard) -> Void,
         reportError: @escaping (String) -> Void = { _ in }, close: (() -> Void)? = nil, height: CGFloat = 730,
         linkPreviews: LinkPreviewStore? = nil, presentation: CardEditorPresentation = .panel,
         checkpoint: ((ClueCard) -> Void)? = nil, namespace: String? = nil,
         synchronizationRevision: Int = 0, endEditing: (() -> Void)? = nil,
         folders: [ClueBoard] = [], location: NoteID? = nil,
         folderSave: ((NoteID, ClueCard, UUID, Bool) -> NoteID?)? = nil,
         editorSave: ((NoteID, ClueCard, UUID, Bool, Set<CardGeometryField>) -> NoteID?)? = nil,
         headerPlaceholder: String? = nil) {
        _session = StateObject(wrappedValue: CardDraftSession.reusable(card: card,
            namespace: namespace ?? assets.directoryURL.absoluteString,
            reportError: reportError, checkpoint: checkpoint, location: location, folderSave: folderSave, editorSave: editorSave, save: save))
        self.assets = assets
        self.linkPreviews = linkPreviews
        closeAction = close
        editorHeight = height
        self.presentation = presentation
        currentCard = card
        self.synchronizationRevision = synchronizationRevision
        self.endEditing = endEditing
        self.folders = folders
        initialLocation = location
        self.headerPlaceholder = headerPlaceholder
    }

    var body: some View {
        Group {
            if autosaves {
                editorBody.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: isNotes ? .textBackgroundColor : .windowBackgroundColor))
                    .accessibilityIdentifier(isNotes ? "clue-map-note-editor" : "clue-map-card-editor")
            } else {
                editorBody.frame(maxWidth: .infinity).frame(height: editorHeight)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .onChange(of: session.draft) { _, _ in
            scheduleCheckpoint()
        }
        .onChange(of: session.destinationBoardID) { _, _ in
            scheduleCheckpoint()
        }
        .onChange(of: session.geometryEdits) { _, _ in
            if !session.geometryEdits.isEmpty { scheduleCheckpoint() }
        }
        .onChange(of: synchronizationRevision) { _, _ in
            guard autosaves, ownsSession else { return }
            checkpointTask?.cancel()
            session.reloadFromExternal(currentCard)
        }
        .onAppear {
            if autosaves { session.attachPresentation() }
            if isNotes, session.draft.header.isEmpty,
               let block = session.draft.content.first, block.kind == .text || block.kind == .markdown, block.text.isEmpty {
                focusedBlockID = block.id
            }
        }
        .onDisappear {
            checkpointTask?.cancel()
            defer { if autosaves { session.detachPresentation() } }
            guard ownsSession else { return }
            if autosaves {
                session.checkpoint()
                // A checkpoint can synchronously move the draft to another
                // Folder. Its new editor must keep that session alive.
                guard ownsSession else { return }
            }
            if !autosaves { session.requestSave() }
            if isNotes { endEditing?() }
        }
    }

    private var editorBody: some View {
        VStack(spacing: 0) {
            if presentation == .layout {
                ScrollView { CardGeometryRail(session: session, compact: true).padding(18) }
                    .accessibilityIdentifier("clue-map-card-layout")
            } else if isInspector {
                editingColumn.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    if presentation != .popup {
                        CardGeometryRail(session: session).frame(width: 128).frame(maxHeight: .infinity)
                        Divider()
                    }
                    HSplitView {
                        editingColumn.frame(minWidth: isNotes ? 170 : 260, idealWidth: isNotes ? 330 : 500,
                                            maxWidth: .infinity, maxHeight: .infinity)
                        livePreview
                            .frame(minWidth: 140, idealWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .accessibilityIdentifier("clue-map-editor-split")
            }
            editorFooter
        }
    }

    @ViewBuilder private var livePreview: some View {
        if isNotes {
            NotesContentPreview(card: session.draft, assets: assets, linkPreviews: linkPreviews)
        } else {
            CardEditorPreview(card: session.draft, assets: assets, linkPreviews: linkPreviews)
        }
    }

    private var editingColumn: some View {
        VStack(spacing: 0) {
            if !folders.isEmpty, session.location != nil {
                folderPicker
                Divider()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if isInspector {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Layout").font(.system(size: 12, weight: .semibold))
                            CardGeometryRail(session: session, compact: true)
                        }
                    }
                    Toggle("Show in Notes", isOn: $session.draft.isNote)
                        .toggleStyle(.checkbox).font(.system(size: 12))
                        .help("Only checked cards appear in Notes.")
                        .accessibilityIdentifier("clue-map-editor-is-note")
                    if isNotes {
                        TextField("Title", text: $session.draft.header, axis: .vertical)
                            .textFieldStyle(.plain).font(TextStyleResolver.swiftUIFont(session.draft.headerTextStyle, size: 26, weight: .semibold))
                            .accessibilityIdentifier("clue-map-note-title")
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Title").font(.system(size: 12, weight: .semibold))
                            TextField("Title (optional)", text: $session.draft.header,
                                      prompt: Text(titlePrompt).foregroundStyle(.secondary))
                                .textFieldStyle(.roundedBorder).focused($titleFocused)
                                .font(.system(size: 13))
                                .onChange(of: titleFocused) { _, focused in
                                    if focused { headerHintDismissed = true }
                                }
                                .accessibilityIdentifier("clue-map-editor-title")
                            Text("Leave empty to show only the content.").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    if isInspector || presentation == .popup {
                        titleFontControls
                    } else {
                        DisclosureGroup("Title font") { titleFontControls.padding(.top, 8) }
                            .font(.system(size: 12)).accessibilityIdentifier("clue-map-header-font-disclosure")
                    }
                    contentSection(title: "Content", subtitle: "Visible on the board when it contains blocks", items: $session.draft.content, isDetails: false)
                    if isNotes {
                        Divider()
                        DisclosureGroup("Details", isExpanded: $notesDetailsExpanded) {
                            contentSection(title: "Details", subtitle: "", items: $session.draft.details, isDetails: true)
                                .padding(.top, 12)
                        }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("clue-map-note-details-toggle")
                    } else {
                        contentSection(title: "Details", subtitle: "Shown when added; collapsed by default", items: $session.draft.details, isDetails: true)
                    }
                    referencesSection
                }.padding(isNotes ? 12 : 20).frame(maxWidth: isNotes ? 860 : .infinity, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .accessibilityIdentifier("clue-map-editor-form")
    }

    private var titlePrompt: String {
        let hint = headerPlaceholder?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !hint.isEmpty else { return "Title (optional)" }
        return headerHintDismissed ? "" : hint
    }

    private var titleFontControls: some View {
        TextStyleControls(title: isInspector ? "Title font" : "Font", style: $session.draft.headerTextStyle,
            defaultSize: isNotes ? 26 : 14, defaultWeight: .semibold,
            identifierPrefix: "clue-map-header-font-" + session.draft.id.uuidString)
    }

    private var referencesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Label("References", systemImage: "text.book.closed")
                .font(.system(size: isNotes ? 12 : 14, weight: .semibold))
                .foregroundStyle(isNotes ? Color.secondary : Color.primary)
            if isNotes {
                GrowingNoteTextEditor(text: $session.draft.references, identifier: "clue-map-note-references-" + session.draft.id.uuidString,
                    textStyle: session.draft.referencesTextStyle)
                    .frame(minHeight: 90).fixedSize(horizontal: false, vertical: true)
                    .padding(8).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.7))
            } else {
                TextEditor(text: $session.draft.references).font(TextStyleResolver.swiftUIFont(session.draft.referencesTextStyle, size: 13)).scrollContentBackground(.hidden)
                    .frame(minHeight: 100, maxHeight: 150).padding(6)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.7))
                    .accessibilityIdentifier("clue-map-editor-references")
            }
            DisclosureGroup("References font") {
                TextStyleControls(title: "Font", style: $session.draft.referencesTextStyle,
                    defaultSize: isNotes ? 15 : 13,
                    identifierPrefix: "clue-map-references-font-" + session.draft.id.uuidString)
                    .padding(.top, 8)
            }.font(.system(size: 12)).accessibilityIdentifier("clue-map-references-font-disclosure")
        }.accessibilityIdentifier("clue-map-editor-references-section")
    }

    @ViewBuilder private var editorFooter: some View {
            if presentation == .panel || session.importsInFlight > 0 || session.error != nil {
                Divider()
                HStack {
                    if session.importsInFlight > 0 {
                        ProgressView().controlSize(.small)
                        Text("Adding media…").font(.caption).foregroundStyle(.secondary)
                    }
                    if let error = session.error { Text(error).font(.caption).foregroundStyle(.red).lineLimit(2) }
                    Spacer()
                    if presentation == .panel {
                        EditorActionButton(title: "Cancel", identifier: "clue-map-editor-cancel", small: false) {
                            session.cancel(); closeEditor()
                        }.fixedSize()
                        EditorActionButton(title: "Done", identifier: "clue-map-editor-done", small: false, isDefault: true) {
                            session.requestSave(); closeEditor()
                        }.fixedSize()
                    }
                }.padding(isNotes ? 12 : 18)
            }
    }

    private var folderPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Folder", systemImage: "folder").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            Picker("Folder", selection: $session.destinationBoardID) {
                ForEach(folders) { board in
                    Text(board.name).tag(Optional(board.id))
                        .disabled(board.id != session.location?.boardID && board.cards.contains { $0.id == session.draft.id })
                }
            }.pickerStyle(.menu).labelsHidden().controlSize(.regular)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("clue-map-editor-folder")
        }.padding(.horizontal, isNotes ? 12 : 20).padding(.vertical, 12)
    }

    private func scheduleCheckpoint() {
        guard autosaves, ownsSession else { return }
        checkpointTask?.cancel()
        if !isNotes {
            session.checkpoint()
            return
        }
        let draftSession = session
        let owner = initialLocation
        checkpointTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard !Task.isCancelled, owner == nil || draftSession.location == owner else { return }
            draftSession.checkpoint()
        }
    }

    private func closeEditor() { if let closeAction { closeAction() } else { dismiss() } }

    private func contentSection(title: String, subtitle: String, items: Binding<[ContentBlock]>, isDetails: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !isNotes {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 14, weight: .semibold))
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            insertionBar(items: items, isDetails: isDetails, anchor: .start(in: items.wrappedValue), atStart: true)
            if items.wrappedValue.isEmpty {
                HStack {
                    Image(systemName: "square.dashed").foregroundStyle(.tertiary)
                    Text("Insert a block above. Mix text, Markdown, links, images and videos.").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                }.padding(16).background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10))
            }
            ForEach(items) { block in
                let blockID = block.wrappedValue.id
                EditorBlockRow(block: block, assets: assets, linkPreviews: linkPreviews, presentation: presentation, focusedBlockID: $focusedBlockID,
                    moveUp: { move(blockID, in: items, offset: -1) },
                    moveDown: { move(blockID, in: items, offset: 1) },
                    remove: { items.wrappedValue.removeAll { $0.id == blockID } },
                    chooseMedia: { video in chooseMedia(video: video, isDetails: isDetails,
                        at: .after(blockID, in: items.wrappedValue), replacingBlockID: blockID) })
                insertionBar(items: items, isDetails: isDetails,
                             anchor: .after(blockID, in: items.wrappedValue), atStart: false)
            }
        }
    }

    private func insertionBar(items: Binding<[ContentBlock]>, isDetails: Bool,
                              anchor: ContentInsertionAnchor, atStart: Bool) -> some View {
        BlockInsertionBar(atStart: atStart, importing: session.importsInFlight > 0, compact: true,
            insertText: { insert(kind: .text, at: anchor, into: items) },
            insertMarkdown: { insert(kind: .markdown, at: anchor, into: items) },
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

    private func chooseMedia(video: Bool, isDetails: Bool, at anchor: ContentInsertionAnchor, replacingBlockID: UUID? = nil) {
        let repository = assets
        let draftSession = session
        guard draftSession.beginImport() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = video ? [.movie] : [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = isNotes ? "Add to this note" : "Add to this card"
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
                    draftSession.completeImport(blocks, isDetails: isDetails, anchor: anchor, replacingBlockID: replacingBlockID)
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
    let presentation: CardEditorPresentation
    let focusedBlockID: FocusState<UUID?>.Binding
    let moveUp: () -> Void
    let moveDown: () -> Void
    let remove: () -> Void
    let chooseMedia: (Bool) -> Void
    @State private var hovering = false
    private var isNotes: Bool { presentation == .notes }
    private var quietText: Bool { isNotes && block.kind == .text }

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
                .opacity(quietText && !hovering && focusedBlockID.wrappedValue != block.id ? 0 : 1)
                .allowsHitTesting(!quietText || hovering || focusedBlockID.wrappedValue == block.id)
            editor
            if block.kind == .text || block.kind == .markdown || block.kind == .link {
                if presentation == .inspector || presentation == .popup {
                    fontControls
                } else {
                    DisclosureGroup("Font") { fontControls.padding(.top, 8) }
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .accessibilityIdentifier("clue-map-block-font-disclosure-" + block.id.uuidString)
                }
            }
        }.padding(quietText ? 5 : 12)
            .background(Color.primary.opacity(quietText ? 0 : 0.025), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(quietText ? 0 : 0.075), lineWidth: 0.7))
            .onHover { hovering = $0 }
    }

    private var title: String {
        switch block.kind { case .text: return "Text"; case .markdown: return "Markdown"; case .link: return "Link"; case .image: return "Image"; case .video: return "Video" }
    }
    private var fontControls: some View {
        TextStyleControls(title: "Typography", style: $block.textStyle,
            defaultSize: isNotes ? 15 : (block.kind == .link ? 12 : 13),
            defaultWeight: block.kind == .link ? .medium : .regular,
            identifierPrefix: "clue-map-block-font-" + block.id.uuidString)
    }
    private var symbol: String {
        switch block.kind { case .text: return "text.alignleft"; case .markdown: return "textformat"; case .link: return "link"; case .image: return "photo"; case .video: return "video" }
    }

    @ViewBuilder private var editor: some View {
        switch block.kind {
        case .text, .markdown:
            if isNotes {
                GrowingNoteTextEditor(text: $block.text, identifier: (block.kind == .markdown ? "clue-map-note-markdown-" : "clue-map-note-text-") + block.id.uuidString,
                    requestsFocus: focusedBlockID.wrappedValue == block.id,
                    didFocus: { focusedBlockID.wrappedValue = block.id }, textStyle: block.textStyle)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                TextEditor(text: $block.text).font(TextStyleResolver.swiftUIFont(block.textStyle, size: 13,
                    monospaced: block.kind == .markdown)).scrollContentBackground(.hidden)
                    .focused(focusedBlockID, equals: block.id)
                    .accessibilityIdentifier((block.kind == .markdown ? "clue-map-editor-markdown-" : "clue-map-editor-text-") + block.id.uuidString)
                    .frame(minHeight: 75, maxHeight: 120)
                    .padding(5).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            }
        case .link:
            TextField("Display name (optional)", text: $block.text).textFieldStyle(.roundedBorder)
                .font(TextStyleResolver.swiftUIFont(block.textStyle, size: 13))
                .accessibilityIdentifier("clue-map-link-name-\(block.id.uuidString)")
            TextField("https://…", text: $block.url).textFieldStyle(.roundedBorder)
                .focused(focusedBlockID, equals: block.id)
                .accessibilityIdentifier("clue-map-link-url-\(block.id.uuidString)")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    linkModePicker
                    if block.linkDisplayMode == .preview, let linkPreviews {
                        LinkPreviewRefreshButton(block: block, linkPreviews: linkPreviews)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    linkModePicker
                    if block.linkDisplayMode == .preview, let linkPreviews {
                        LinkPreviewRefreshButton(block: block, linkPreviews: linkPreviews)
                    }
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
            if let id = block.assetID { AssetThumbnail(assetID: id, assets: assets, height: isNotes ? 260 : 160) }
            else { Button("Choose an image") { chooseMedia(false) }.accessibilityIdentifier("clue-map-choose-image-" + block.id.uuidString) }
        case .video:
            if let id = block.assetID { VideoPreview(assetID: id, assets: assets).frame(height: isNotes ? 240 : 180) }
            else { Button("Choose a video") { chooseMedia(true) }.accessibilityIdentifier("clue-map-choose-video-" + block.id.uuidString) }
        }
    }

    private var linkModePicker: some View {
        Picker("Link display", selection: $block.linkDisplayMode) {
            Text("Link").tag(LinkDisplayMode.link)
            Text("Preview").tag(LinkDisplayMode.preview)
        }.pickerStyle(.segmented).labelsHidden()
            .accessibilityLabel("Link display mode")
            .accessibilityIdentifier("clue-map-link-mode-\(block.id.uuidString)")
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
    var compact = false
    let insertText: () -> Void
    let insertMarkdown: () -> Void
    let insertLink: () -> Void
    let insertImage: () -> Void
    let insertVideo: () -> Void
    let pasteImage: () -> Void
    @State private var hovering = false

    var body: some View {
        Group {
            if compact {
                ViewThatFits(in: .horizontal) {
                    singleRow
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 7) { textButton; markdownButton; linkButton; Spacer(minLength: 0) }
                        HStack(spacing: 7) { imageButton; videoButton; pasteButton; Spacer(minLength: 0) }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 7) { textButton; markdownButton; Spacer(minLength: 0) }
                        HStack(spacing: 7) { linkButton; imageButton; Spacer(minLength: 0) }
                        HStack(spacing: 7) { videoButton; pasteButton; Spacer(minLength: 0) }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        textButton; markdownButton; linkButton; imageButton; videoButton; pasteButton
                    }
                }
            } else { singleRow }
        }
        .font(.system(size: 11)).controlSize(.small).buttonStyle(.bordered)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Color.primary.opacity(hovering ? 0.045 : 0.018), in: RoundedRectangle(cornerRadius: 8))
        .onHover { hovering = $0 }
    }

    private var singleRow: some View {
        HStack(spacing: 7) {
            if !compact {
                Text(atStart ? "Start" : "Insert here")
                    .font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 54, alignment: .leading)
            }
            textButton; markdownButton; linkButton; imageButton; videoButton; pasteButton
            Spacer(minLength: 0)
        }
    }
    private var textButton: some View {
        EditorActionButton(title: "Text", symbol: "plus", identifier: "clue-map-insert-text",
                           label: "Insert text here", action: insertText).fixedSize()
    }
    private var markdownButton: some View {
        EditorActionButton(title: "Markdown", symbol: "plus", identifier: "clue-map-insert-markdown",
                           label: "Insert Markdown here", action: insertMarkdown).fixedSize()
    }
    private var linkButton: some View {
        EditorActionButton(title: "Link", symbol: "plus", identifier: "clue-map-insert-link",
                           label: "Insert a link here", action: insertLink).fixedSize()
    }
    private var imageButton: some View {
        EditorActionButton(title: "Image", symbol: "plus", identifier: "clue-map-insert-image",
                           label: "Insert an image here", enabled: !importing, action: insertImage).fixedSize()
    }
    private var videoButton: some View {
        EditorActionButton(title: "Video", symbol: "plus", identifier: "clue-map-insert-video",
                           label: "Insert a video here", enabled: !importing, action: insertVideo).fixedSize()
    }
    private var pasteButton: some View {
        EditorActionButton(title: "", symbol: "doc.on.clipboard", identifier: "clue-map-insert-paste-image",
                           label: "Paste an image here", enabled: !importing, action: pasteImage).fixedSize()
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
