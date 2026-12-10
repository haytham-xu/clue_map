import AppKit
import ClueMapCore
import SwiftUI
import UniformTypeIdentifiers

enum CardEditorPresentation: Equatable { case panel, inspector, notes, popup, layout }

struct CardEditor: View {
    @ObservedObject private var localization = AppLocalization.shared
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: CardDraftSession
    @FocusState private var focusedBlockID: UUID?
    @FocusState private var titleFocused: Bool
    @State private var headerHintDismissed = false
    @State private var notesDetailsExpanded = false
    @State private var titleFontExpanded = false
    private let maximumBlockHeight: CGFloat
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
         headerPlaceholder: String? = nil, maximumBlockHeight: CGFloat = CardEditorSettings.defaultMaximumHeight) {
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
        self.maximumBlockHeight = maximumBlockHeight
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
        .onChange(of: session.draft) { previous, _ in
            if !isNotes, session.draft != currentCard { session.collapseRemovedContent(from: previous) }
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
                            Text(L10n.text("Layout")).font(.system(size: 12, weight: .semibold))
                            CardGeometryRail(session: session, compact: true)
                        }
                    }
                    Toggle(L10n.text("Show in Notes"), isOn: $session.draft.isNote)
                        .toggleStyle(.checkbox).font(.system(size: 12))
                        .help(L10n.text("Only checked cards appear in Notes."))
                        .accessibilityIdentifier("clue-map-editor-is-note")
                    if isNotes {
                        HStack(alignment: .top) {
                            TextField(L10n.text("Title"), text: $session.draft.header, axis: .vertical)
                                .textFieldStyle(.plain).font(TextStyleResolver.swiftUIFont(session.draft.headerTextStyle, size: 26, weight: .semibold))
                                .foregroundStyle(TextStyleResolver.color(session.draft.headerTextStyle?.color) ?? .primary)
                                .accessibilityIdentifier("clue-map-note-title")
                            titleFontToggle
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(L10n.text("Title")).font(.system(size: 12, weight: .semibold))
                                Spacer()
                                titleFontToggle
                            }
                            TextField(L10n.text("Title (optional)"), text: $session.draft.header,
                                      prompt: Text(titlePrompt).foregroundStyle(.secondary))
                                .textFieldStyle(.roundedBorder).focused($titleFocused)
                                .font(.system(size: 13))
                                .foregroundStyle(TextStyleResolver.color(session.draft.headerTextStyle?.color) ?? .primary)
                                .onChange(of: titleFocused) { _, focused in
                                    if focused { headerHintDismissed = true }
                                }
                                .accessibilityIdentifier("clue-map-editor-title")
                        }
                    }
                    if titleFontExpanded { titleFontControls }
                    contentSection(title: L10n.text("Content"), items: $session.draft.content, isDetails: false)
                    if isNotes {
                        Divider()
                        DisclosureGroup(L10n.text("Details"), isExpanded: $notesDetailsExpanded) {
                            contentSection(title: L10n.text("Details"), items: $session.draft.details, isDetails: true)
                                .padding(.top, 12)
                        }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("clue-map-note-details-toggle")
                    } else {
                        contentSection(title: L10n.text("Details"), items: $session.draft.details, isDetails: true)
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
        guard !hint.isEmpty else { return L10n.text("Title (optional)") }
        return headerHintDismissed ? "" : hint
    }

    private var titleFontToggle: some View {
        ToolbarActionButton(title: L10n.text("Font"), symbol: titleFontExpanded ? "chevron.down" : "chevron.right",
            identifier: "clue-map-header-font-disclosure", showsTitle: true) { titleFontExpanded.toggle() }.fixedSize()
    }

    private var titleFontControls: some View {
        TextStyleControls(title: isInspector ? "Title font" : "Font", style: $session.draft.headerTextStyle,
            defaultSize: isNotes ? 26 : 14, defaultWeight: .semibold,
            identifierPrefix: "clue-map-header-font-" + session.draft.id.uuidString)
    }

    private var referencesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Label(L10n.text("References"), systemImage: "text.book.closed")
                .font(.system(size: isNotes ? 12 : 14, weight: .semibold))
                .foregroundStyle(isNotes ? Color.secondary : Color.primary)
            if isNotes {
                GrowingNoteTextEditor(text: $session.draft.references, identifier: "clue-map-note-references-" + session.draft.id.uuidString,
                    textStyle: session.draft.referencesTextStyle)
                    .frame(minHeight: 90).fixedSize(horizontal: false, vertical: true)
                    .padding(8).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.7))
            } else {
                GrowingCardTextEditor(text: $session.draft.references, identifier: "clue-map-editor-references",
                    maximumHeight: maximumBlockHeight, textStyle: session.draft.referencesTextStyle)
                    .fixedSize(horizontal: false, vertical: true).padding(6)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.7))
            }
            DisclosureGroup(L10n.text("References font")) {
                TextStyleControls(title: L10n.text("Font"), style: $session.draft.referencesTextStyle,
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
                        Text(L10n.text("Adding media…")).font(.caption).foregroundStyle(.secondary)
                    }
                    if let error = session.error { Text(error).font(.caption).foregroundStyle(.red).lineLimit(2) }
                    Spacer()
                    if presentation == .panel {
                        EditorActionButton(title: L10n.text("Cancel"), identifier: "clue-map-editor-cancel", small: false) {
                            session.cancel(); closeEditor()
                        }.fixedSize()
                        EditorActionButton(title: L10n.text("Done"), identifier: "clue-map-editor-done", small: false, isDefault: true) {
                            session.requestSave(); closeEditor()
                        }.fixedSize()
                    }
                }.padding(isNotes ? 12 : 18)
            }
    }

    private var folderPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L10n.text("Folder"), systemImage: "folder").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            Picker(L10n.text("Folder"), selection: $session.destinationBoardID) {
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

    private func contentSection(title: String, items: Binding<[ContentBlock]>, isDetails: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !isNotes {
                HStack {
                    Text(L10n.text(title)).font(.system(size: 14, weight: .semibold))
                    Spacer()
                }
            }
            insertionBar(items: items, isDetails: isDetails, anchor: .start(in: items.wrappedValue), atStart: true)
            ForEach(items) { block in
                let blockID = block.wrappedValue.id
                EditorBlockRow(block: block, assets: assets, linkPreviews: linkPreviews, presentation: presentation, maximumBlockHeight: maximumBlockHeight, focusedBlockID: $focusedBlockID,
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
            insertCode: { insert(kind: .code, at: anchor, into: items) },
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
        panel.message = L10n.text(isNotes ? "Add to this note" : "Add to this card")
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
    @ObservedObject private var localization = AppLocalization.shared
    @Binding var block: ContentBlock
    let assets: AssetRepository
    let linkPreviews: LinkPreviewStore?
    let presentation: CardEditorPresentation
    let maximumBlockHeight: CGFloat
    let focusedBlockID: FocusState<UUID?>.Binding
    let moveUp: () -> Void
    let moveDown: () -> Void
    let remove: () -> Void
    let chooseMedia: (Bool) -> Void
    @State private var hovering = false
    @State private var fontExpanded = false
    @State private var alignmentExpanded = false
    @State private var selectedTextRange = NSRange(location: 0, length: 0)
    private var isNotes: Bool { presentation == .notes }
    private var quietText: Bool { isNotes && block.kind == .text }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(.secondary)
                Picker(L10n.text("Block type"), selection: $block.kind) {
                    ForEach(ContentKind.allCases, id: \.self) { Text(L10n.text($0.displayName)).tag($0) }
                }.labelsHidden().pickerStyle(.menu).fixedSize()
                    .accessibilityIdentifier("clue-map-block-type-" + block.id.uuidString)
                Spacer()
                ToolbarActionButton(title: L10n.text("Position"),
                    symbol: alignmentExpanded ? "chevron.down" : "text.alignleft",
                    identifier: "clue-map-block-position-disclosure-" + block.id.uuidString,
                    showsTitle: false) { alignmentExpanded.toggle() }.fixedSize()
                if block.kind == .text || block.kind == .markdown || block.kind == .code || block.kind == .link {
                    ToolbarActionButton(title: L10n.text("Font"), symbol: fontExpanded ? "chevron.down" : "chevron.right",
                        identifier: "clue-map-block-font-disclosure-" + block.id.uuidString, showsTitle: true) { fontExpanded.toggle() }.fixedSize()
                }
                Button(action: moveUp) { Image(systemName: "arrow.up") }.help(L10n.text("Move up"))
                Button(action: moveDown) { Image(systemName: "arrow.down") }.help(L10n.text("Move down"))
                Button(action: remove) { Image(systemName: "trash") }.help(L10n.text("Remove block"))
            }.buttonStyle(.borderless).font(.system(size: 11))
                .opacity(quietText && !hovering && focusedBlockID.wrappedValue != block.id ? 0 : 1)
                .allowsHitTesting(!quietText || hovering || focusedBlockID.wrappedValue == block.id)
            editor
            if alignmentExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    FrameTextAlignmentControls(horizontal: $block.textHorizontalAlignment,
                        vertical: $block.textVerticalAlignment,
                        identifierPrefix: "clue-map-block-position-" + block.id.uuidString)
                    Toggle(L10n.text("Set block height"), isOn: customHeight)
                        .accessibilityIdentifier("clue-map-block-custom-height-" + block.id.uuidString)
                    if block.height != nil {
                        HStack {
                            Text(L10n.text("Height")).font(.system(size: 12, weight: .medium))
                            Spacer()
                            TextField(L10n.text("Height"), value: blockHeight, format: .number.precision(.fractionLength(0)))
                                .textFieldStyle(.roundedBorder).frame(width: 76)
                                .accessibilityLabel(L10n.text("Block height"))
                                .accessibilityIdentifier("clue-map-block-height-" + block.id.uuidString)
                            Text(L10n.text("pt")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if fontExpanded, block.kind == .text || block.kind == .markdown || block.kind == .code || block.kind == .link {
                fontControls
            }

        }.padding(quietText ? 5 : 12)
            .background(Color.primary.opacity(quietText ? 0 : 0.025), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(quietText ? 0 : 0.075), lineWidth: 0.7))
            .onHover { hovering = $0 }
    }

    private var customHeight: Binding<Bool> {
        Binding(get: { block.height != nil }, set: { enabled in
            block.height = enabled ? (block.height ?? 120) : nil
        })
    }

    private var blockHeight: Binding<Double> {
        Binding(get: { block.height ?? 120 }, set: { value in
            guard value.isFinite else { return }
            block.height = min(ContentBlock.heightRange.upperBound, max(ContentBlock.heightRange.lowerBound, value))
        })
    }

    private var title: String {
        switch block.kind { case .text: return "Text"; case .markdown: return "Markdown"; case .code: return "Code"; case .link: return "Link"; case .image: return "Image"; case .video: return "Video" }
    }
    private var fontControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextStyleControls(title: L10n.text("Typography"), style: $block.textStyle,
            defaultSize: isNotes ? 15 : (block.kind == .link ? 12 : 13),
            defaultWeight: block.kind == .link ? .medium : .regular,
            identifierPrefix: "clue-map-block-font-" + block.id.uuidString)
            if block.kind == .text || block.kind == .code {
                ColorPresetPicker(title: L10n.text("Selected text color"), selection: selectedTextColor,
                    identifierPrefix: "clue-map-block-selection-color-" + block.id.uuidString)
                Button(L10n.text("Reset selected text color")) {
                    block.textColorRanges = TextColorRange.replacing(block.textColorRanges,
                        selection: selectedTextRange, with: nil, utf16Length: block.text.utf16.count)
                }.disabled(selectedTextRange.length == 0)
                    .accessibilityIdentifier("clue-map-block-selection-color-reset-" + block.id.uuidString)
            }
        }
    }
    private var symbol: String {
        switch block.kind { case .text: return "text.alignleft"; case .markdown: return "textformat"; case .code: return "chevron.left.forwardslash.chevron.right"; case .link: return "link"; case .image: return "photo"; case .video: return "video" }
    }

    @ViewBuilder private var editor: some View {
        switch block.kind {
        case .text, .markdown, .code:
            GrowingCardTextEditor(text: $block.text,
                identifier: (isNotes ? "clue-map-note-" : "clue-map-editor-") + block.kind.rawValue + "-" + block.id.uuidString,
                maximumHeight: maximumBlockHeight, requestsFocus: focusedBlockID.wrappedValue == block.id,
                didFocus: { focusedBlockID.wrappedValue = block.id }, textStyle: block.textStyle,
                monospaced: block.kind == .markdown || block.kind == .code, defaultFontSize: isNotes ? 15 : 13,
                colorRanges: $block.textColorRanges, selectedRange: $selectedTextRange)
                .fixedSize(horizontal: false, vertical: true)
                .padding(5).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        case .link:
            TextField(L10n.text("Display name (optional)"), text: $block.text).textFieldStyle(.roundedBorder)
                .font(TextStyleResolver.swiftUIFont(block.textStyle, size: 13))
                .foregroundStyle(TextStyleResolver.color(block.textStyle?.color) ?? .primary)
                .accessibilityIdentifier("clue-map-link-name-\(block.id.uuidString)")
            TextField(L10n.text("https://…"), text: $block.url).textFieldStyle(.roundedBorder)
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
            else { Button(L10n.text("Choose an image")) { chooseMedia(false) }.accessibilityIdentifier("clue-map-choose-image-" + block.id.uuidString) }
        case .video:
            if let id = block.assetID { VideoPreview(assetID: id, assets: assets).frame(height: isNotes ? 240 : 180) }
            else { Button(L10n.text("Choose a video")) { chooseMedia(true) }.accessibilityIdentifier("clue-map-choose-video-" + block.id.uuidString) }
        }
    }

    private var selectedTextColor: Binding<Color> {
        Binding(get: {
            let end = selectedTextRange.location + selectedTextRange.length
            return block.textColorRanges.first(where: {
                $0.location <= selectedTextRange.location && $0.location + $0.length >= end
            }).flatMap { TextStyleResolver.color($0.color) } ?? Color(nsColor: .labelColor)
        }, set: { value in
            guard let color = TextStyleResolver.connectionColor(NSColor(value)) else { return }
            block.textColorRanges = TextColorRange.replacing(block.textColorRanges,
                selection: selectedTextRange, with: color, utf16Length: block.text.utf16.count)
        })
    }

    private var linkModePicker: some View {
        Picker(L10n.text("Link display"), selection: $block.linkDisplayMode) {
            Text(L10n.text("Link")).tag(LinkDisplayMode.link)
            Text(L10n.text("Preview")).tag(LinkDisplayMode.preview)
        }.pickerStyle(.segmented).labelsHidden()
            .accessibilityLabel(L10n.text("Link display mode"))
            .accessibilityIdentifier("clue-map-link-mode-\(block.id.uuidString)")
    }
}

private struct LinkPreviewRefreshButton: View {
    @ObservedObject private var localization = AppLocalization.shared
    let block: ContentBlock
    @ObservedObject var linkPreviews: LinkPreviewStore

    var body: some View {
        let state = linkPreviews.state(for: block.url)
        EditorActionButton(title: L10n.text("Refresh"), symbol: "arrow.clockwise",
            identifier: "clue-map-link-refresh-\(block.id.uuidString)", label: L10n.text("Refresh link preview"),
            enabled: !state.isLoading && LinkPreviewURL.normalized(block.url) != nil) {
                let rawURL = block.url
                Task { await linkPreviews.load(rawURL, refresh: true) }
            }.fixedSize()
    }
}

private struct LinkPreviewEditorStatus: View {
    @ObservedObject private var localization = AppLocalization.shared
    let block: ContentBlock
    @ObservedObject var linkPreviews: LinkPreviewStore

    var body: some View {
        let state = linkPreviews.state(for: block.url)
        Group {
            if state.error != nil {
                Text(state.snapshot == nil ? L10n.text("Preview unavailable. Open the link or try Refresh.")
                     : L10n.text("Could not refresh. The saved preview is still available."))
            } else if state.isLoading, state.snapshot != nil {
                Text(L10n.text("Loading preview…"))
            } else if let snapshot = state.snapshot {
                Text(L10n.text("Saved preview")).help(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened))
            }
        }.font(.system(size: 11)).foregroundStyle(.secondary)
            .accessibilityIdentifier("clue-map-link-preview-status-\(block.id.uuidString)")
    }
}

private struct BlockInsertionBar: View {
    @ObservedObject private var localization = AppLocalization.shared
    let atStart: Bool
    let importing: Bool
    var compact = false
    let insertText: () -> Void
    let insertMarkdown: () -> Void
    let insertCode: () -> Void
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
                        HStack(spacing: 7) { textButton; markdownButton; codeButton; linkButton; Spacer(minLength: 0) }
                        HStack(spacing: 7) { imageButton; videoButton; pasteButton; Spacer(minLength: 0) }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 7) { textButton; markdownButton; Spacer(minLength: 0) }
                        HStack(spacing: 7) { linkButton; imageButton; Spacer(minLength: 0) }
                        HStack(spacing: 7) { videoButton; pasteButton; Spacer(minLength: 0) }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        textButton; markdownButton; codeButton; linkButton; imageButton; videoButton; pasteButton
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
                Text(atStart ? L10n.text("Start") : L10n.text("Insert here"))
                    .font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 54, alignment: .leading)
            }
            textButton; markdownButton; codeButton; linkButton; imageButton; videoButton; pasteButton
            Spacer(minLength: 0)
        }
    }
    private var textButton: some View {
        EditorActionButton(title: L10n.text("Text"), symbol: "plus", identifier: "clue-map-insert-text",
                           label: L10n.text("Insert text here"), action: insertText).fixedSize()
    }
    private var markdownButton: some View {
        EditorActionButton(title: L10n.text("Markdown"), symbol: "plus", identifier: "clue-map-insert-markdown",
                           label: L10n.text("Insert Markdown here"), action: insertMarkdown).fixedSize()
    }
    private var codeButton: some View {
        EditorActionButton(title: L10n.text("Code"), symbol: "plus", identifier: "clue-map-insert-code",
            label: L10n.text("Insert code here"), action: insertCode).fixedSize()
    }
    private var linkButton: some View {
        EditorActionButton(title: L10n.text("Link"), symbol: "plus", identifier: "clue-map-insert-link",
                           label: L10n.text("Insert a link here"), action: insertLink).fixedSize()
    }
    private var imageButton: some View {
        EditorActionButton(title: L10n.text("Image"), symbol: "plus", identifier: "clue-map-insert-image",
                           label: L10n.text("Insert an image here"), enabled: !importing, action: insertImage).fixedSize()
    }
    private var videoButton: some View {
        EditorActionButton(title: L10n.text("Video"), symbol: "plus", identifier: "clue-map-insert-video",
                           label: L10n.text("Insert a video here"), enabled: !importing, action: insertVideo).fixedSize()
    }
    private var pasteButton: some View {
        EditorActionButton(title: "", symbol: "doc.on.clipboard", identifier: "clue-map-insert-paste-image",
                           label: L10n.text("Paste an image here"), enabled: !importing, action: pasteImage).fixedSize()
    }
}

struct EditorActionButton: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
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
        button.title = L10n.text(title)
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
        button.setAccessibilityLabel(L10n.text(label ?? title))
        button.toolTip = label.map { L10n.text($0) }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSButton, context: Context) -> CGSize? { nsView.intrinsicContentSize }
    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func pressed() { action() }
    }
}
