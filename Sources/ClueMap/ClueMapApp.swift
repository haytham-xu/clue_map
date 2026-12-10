import AppKit
import ClueMapCore
import Darwin
import SwiftUI

struct LaunchOptions {
    var directoryURL: URL
    var demo: Bool
    var smokeTest: Bool
    var reportURL: URL?

    @MainActor static func current() -> LaunchOptions {
        let arguments = ProcessInfo.processInfo.arguments
        func value(_ key: String) -> String? {
            guard let index = arguments.firstIndex(of: key), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }
        let directory = value("--data-dir") ?? ProcessInfo.processInfo.environment["CLUE_MAP_DATA_DIR"]
        if arguments.contains("--smoke-test"), directory == nil || value("--report-dir") == nil {
            FileHandle.standardError.write(Data("Smoke testing requires --data-dir and --report-dir for isolated test data.\n".utf8))
            Darwin.exit(64)
        }
        return LaunchOptions(
            directoryURL: directory.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? AppStore.defaultDirectory(),
            demo: arguments.contains("--demo") || arguments.contains("--smoke-test"),
            smokeTest: arguments.contains("--smoke-test"),
            reportURL: value("--report-dir").map { URL(fileURLWithPath: $0, isDirectory: true) })
    }
}

@main
struct ClueMapApp: App {
    @NSApplicationDelegateAdaptor(ClueMapDelegate.self) private var delegate
    @StateObject private var store: AppStore
    private let options: LaunchOptions

    init() {
        let options = LaunchOptions.current()
        self.options = options
        let previewFetcher: any LinkPreviewFetching = options.smokeTest ? PreviewSmokeFetcher() : LinkPreviewFetcher()
        _store = StateObject(wrappedValue: AppStore(directoryURL: options.directoryURL, previewFetcher: previewFetcher,
                                                  preferences: options.smokeTest ? nil : UserDefaults.standard))
    }

    var body: some Scene {
        Window("Clue Map", id: "main") {
            MainView(store: store)
                .environment(\.locale, store.language.locale)
                .tint(MapTheme.accent)
                .onAppear { delegate.store = store }
                .task {
                    guard !store.isReady else { return }
                    await store.load(demo: options.demo)
                    if options.smokeTest, let reportURL = options.reportURL {
                        await AppSmokeTest.run(store: store, reportURL: reportURL)
                    }
                }
        }
        .defaultSize(width: 1340, height: 880)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(L10n.text("Settings…")) { store.showSettings() }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button(store.mode == .notes ? L10n.text("New Note") : L10n.text("New Card")) { store.createAndEditCard() }
                    .keyboardShortcut("n").disabled(!store.isReady)
                Button(store.mode == .notes ? L10n.text("New Folder") : L10n.text("New Board")) { store.createBoard(name: L10n.text(store.mode == .notes ? "New Folder" : "New Board")) }
                    .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(!store.isReady)
            }
            CommandGroup(replacing: .undoRedo) {
                Button(L10n.text("Undo")) { store.undo() }.keyboardShortcut("z")
                Button(L10n.text("Redo")) { store.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(after: .pasteboard) {
                Button(store.mode == .notes ? L10n.text("Paste as new note") : L10n.text("Paste as new card")) { store.paste(at: store.visibleCenter) }
                    .keyboardShortcut("v", modifiers: [.command, .shift]).disabled(!store.isReady)
            }
            CommandGroup(after: .toolbar) {
                Button(L10n.text("Canvas")) { store.setMode(.whiteboard) }.keyboardShortcut("1")
                Button(L10n.text("Notes")) { store.setMode(.notes) }.keyboardShortcut("2")
            }
            CommandMenu(L10n.text("Board")) {
                if store.mode == .whiteboard {
                    Button(L10n.text("Import AI Board…")) { store.beginBoardImport() }
                        .disabled(!store.isReady || store.isClosing || store.boardImportRequest != nil)
                    Divider()
                    Button(L10n.text("Edit selected card")) { if let id = store.selectedCardID { store.editCard(id) } }
                        .disabled(store.selectedCardID == nil || store.editor != nil)
                } else {
                    Button(L10n.text("Show note in Canvas")) { if let ref = store.selectedNote { store.showNoteInWhiteboard(ref) } }
                        .disabled(store.selectedNote == nil)
                }
                Button(store.mode == .notes ? L10n.text("Delete selected note") : L10n.text("Delete selected")) { store.deleteSelection() }
                    .disabled(store.mode == .notes ? store.selectedNote == nil :
                        (store.selectedCardID == nil && store.selectedFrameID == nil && store.selectedConnectionID == nil))
            }
        }
    }
}

@MainActor
final class ClueMapDelegate: NSObject, NSApplicationDelegate {
    weak var store: AppStore?
    private var preparingToTerminate = false
    private var readyToTerminate = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if readyToTerminate { return .terminateNow }
        guard let store, store.isReady else { return .terminateNow }
        guard !preparingToTerminate else { return .terminateCancel }
        preparingToTerminate = true
        CanvasInlineTextEditor.commitAll()
        store.prepareForTermination()
        // A picker counts as an in-flight import until its completion runs.
        // Close owned sheets so the regular event loop can release that count.
        for case let picker as NSOpenPanel in sender.windows where picker.sheetParent != nil {
            picker.cancel(nil)
        }
        // Keep the regular event loop running while async persistence drains.
        // terminateLater can enter a modal loop that stalls MainActor resumes.
        Task {
            await CardDraftSession.saveOpenSessionsAndWait()
            await store.flush()
            preparingToTerminate = false
            if store.saveStatus == .failed {
                store.cancelTermination()
                sender.windows.first?.makeKeyAndOrderFront(nil)
            } else {
                readyToTerminate = true
                sender.terminate(nil)
            }
        }
        return .terminateCancel
    }
}
