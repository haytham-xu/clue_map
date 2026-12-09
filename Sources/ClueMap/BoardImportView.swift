import AppKit
import ClueMapCore
import SwiftUI
import UniformTypeIdentifiers

struct BoardImportRequest: Identifiable {
    let id = UUID()
    let boardID: UUID
    let boardName: String
}

struct BoardImportView: View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store: AppStore
    let request: BoardImportRequest
    @State private var text = ""
    @State private var error: String?
    @State private var busy = false
    @State private var filePanel: NSOpenPanel?
    @State private var operation: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("Import AI Board")).font(.title2.bold())
            Text("Add to “\(request.boardName)” in an empty area. Existing elements stay in place.")
                .foregroundStyle(.secondary)
            HStack {
                EditorActionButton(title: L10n.text("Paste Clipboard"), identifier: "clue-map-import-paste",
                    enabled: !busy, small: false, action: pasteClipboard).fixedSize()
                EditorActionButton(title: L10n.text("Choose JSON File…"), identifier: "clue-map-import-file",
                    enabled: !busy, small: false, action: chooseFile).fixedSize()
                Spacer()
                Text(L10n.text("Clue Map Exchange v1 · Up to 2 MB")).font(.caption).foregroundStyle(.secondary)
            }.disabled(busy)
            TextEditor(text: $text).font(.system(.body, design: .monospaced))
                .padding(8).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25)))
                .accessibilityLabel(L10n.text("Exchange JSON"))
                .accessibilityIdentifier("clue-map-import-json")
                .disabled(busy)
            Text(L10n.text("Paste one JSON object or a JSON code block. Coordinates are ignored. Cards with text, Markdown and named web links, shapes and standalone Text are supported; files and media are not fetched."))
                .font(.caption).foregroundStyle(.secondary)
            if let error {
                Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                    .accessibilityIdentifier("clue-map-import-error")
            }
            HStack {
                if busy { ProgressView().controlSize(.small); Text(L10n.text("Preparing import…")).font(.callout) }
                Spacer()
                Button(L10n.text("Cancel")) {
                    operation?.cancel()
                    store.boardImportRequest = nil
                }.keyboardShortcut(.cancelAction)
                EditorActionButton(title: L10n.text("Import into Board"), identifier: "clue-map-import-confirm",
                    enabled: !busy && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    small: false, isDefault: true, action: importText).fixedSize()
            }
        }.padding(24).frame(minWidth: 650, idealWidth: 760, minHeight: 520, idealHeight: 650)
            .onDisappear {
                filePanel?.cancel(nil)
                operation?.cancel()
            }
    }

    private func chooseFile() {
        guard filePanel == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = L10n.text("Choose a Clue Map Exchange v1 JSON file")
        filePanel = panel
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            Task { @MainActor in
                filePanel = nil
                guard store.boardImportRequest?.id == request.id, response == .OK, let url = panel.url else { return }
                loadFile(url)
            }
        }
        if let parent = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: parent, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    private func pasteClipboard() {
        guard let value = NSPasteboard.general.string(forType: .string) else {
            error = "The clipboard does not contain text. Copy Exchange JSON first."
            return
        }
        guard value.utf8.count <= BoardExchange.maximumBytes else { error = "The clipboard exceeds the 2 MB limit."; return }
        text = value
        error = nil
    }

    private func loadFile(_ url: URL) {
        busy = true
        error = nil
        operation = Task {
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    try BoardImportFile.read(url)
                }.value
                try Task.checkCancellation()
                text = value
            } catch is CancellationError {
                busy = false
                return
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func importText() {
        busy = true
        error = nil
        operation = Task {
            do {
                try await store.importBoardJSON(text, into: request.boardID)
                store.boardImportRequest = nil
            } catch is CancellationError {
                busy = false
                return
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

enum BoardImportFile {
    static func read(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw BoardExchangeError("Choose a regular UTF-8 JSON file.") }
        guard (values.fileSize ?? 0) <= BoardExchange.maximumBytes else { throw BoardExchangeError("The file exceeds the 2 MB limit.") }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: BoardExchange.maximumBytes + 1) ?? Data()
        guard data.count <= BoardExchange.maximumBytes else { throw BoardExchangeError("The file exceeds the 2 MB limit.") }
        guard let text = String(data: data, encoding: .utf8) else { throw BoardExchangeError("The file must use UTF-8 encoding.") }
        return text
    }
}
