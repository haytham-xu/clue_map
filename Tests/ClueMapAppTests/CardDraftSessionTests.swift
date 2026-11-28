import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

@Suite(.serialized) struct CardDraftSessionTests {
    @Test @MainActor func quittingSavesOpenDraftsAndWaitsForDismissedImports() async {
        var saved: [ClueCard] = []
        let namespace = UUID().uuidString
        let pending = CardDraftSession.reusable(card: ClueCard(header: "Pending"), namespace: namespace,
            reportError: { _ in }, save: { saved.append($0) })
        #expect(pending.beginImport())
        pending.draft.header = "Keep edited pending draft"
        pending.requestSave()
        let open = CardDraftSession.reusable(card: ClueCard(header: "Open"), namespace: namespace,
            reportError: { _ in }, save: { saved.append($0) })
        open.draft.header = "Keep open draft"
        let completion = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(35))
            pending.completeImport([ContentBlock(kind: .video, assetID: UUID().uuidString.lowercased() + ".mov")],
                isDetails: false, anchor: .start(in: []))
        }
        await CardDraftSession.saveOpenSessionsAndWait()
        await completion.value
        #expect(saved.count == 2)
        #expect(saved.contains { $0.header == "Keep open draft" })
        #expect(saved.contains { $0.header == "Keep edited pending draft" && $0.content.first?.kind == .video })
        pending.requestSave(); open.requestSave()
        #expect(saved.count == 2)
    }

    @Test @MainActor func reopeningPendingEditorRetainsDraftAndCancelIsExcludedFromQuitSave() async {
        var saved: [ClueCard] = []
        let card = ClueCard(header: "Original")
        let namespace = UUID().uuidString
        let session = CardDraftSession.reusable(card: card, namespace: namespace, reportError: { _ in }, save: { saved.append($0) })
        #expect(session.beginImport())
        session.draft.header = "Before closing"
        session.requestSave()
        let reopened = CardDraftSession.reusable(card: card, namespace: namespace, reportError: { _ in }, save: { saved.append($0) })
        #expect(reopened === session && reopened.draft.header == "Before closing")
        reopened.draft.header = "After reopening"
        reopened.completeImport([ContentBlock(kind: .image, assetID: UUID().uuidString.lowercased() + ".png")],
            isDetails: false, anchor: .start(in: []))
        #expect(saved.isEmpty)
        reopened.requestSave()
        #expect(saved.count == 1 && saved.first?.header == "After reopening")
        let cancelled = CardDraftSession.reusable(card: ClueCard(header: "Discard"), namespace: namespace,
            reportError: { _ in }, save: { saved.append($0) })
        cancelled.cancel()
        await CardDraftSession.saveOpenSessionsAndWait()
        #expect(saved.count == 1)
    }

    @Test @MainActor func outsideDismissAndDoneCommitOnlyOnce() {
        var saved: [ClueCard] = []
        let card = ClueCard(header: "Original")
        let session = CardDraftSession(card: card) { saved.append($0) }
        session.draft.header = "  Edited  "
        session.draft.content = [ContentBlock(kind: .text, text: "A note"), ContentBlock(kind: .text, text: " ")]
        session.requestSave()
        session.requestSave()
        #expect(saved.count == 1)
        #expect(saved.first?.id == card.id)
        #expect(saved.first?.header == "Edited")
        #expect(saved.first?.content.count == 1)
    }

    @Test @MainActor func dismissWaitsForImportsAndPreservesInsertionOrder() {
        var saved: [ClueCard] = []
        let first = ContentBlock(kind: .text, text: "Before")
        let second = ContentBlock(kind: .text, text: "After")
        let session = CardDraftSession(card: ClueCard(header: "", content: [first, second])) { saved.append($0) }
        let anchor = ContentInsertionAnchor.after(first.id, in: session.draft.content)
        #expect(session.beginImport())
        session.draft.header = "Edited during import"
        session.requestSave()
        #expect(saved.isEmpty)
        #expect(!session.beginImport())
        let video = ContentBlock(kind: .video, assetID: UUID().uuidString.lowercased() + ".mov")
        session.completeImport([video], isDetails: false, anchor: anchor)
        session.requestSave()
        #expect(saved.count == 1)
        #expect(saved.first?.header == "Edited during import")
        #expect(saved.first?.content.map { $0.id } == [first.id, video.id, second.id])
    }

    @Test @MainActor func explicitCancelDiscardsDraftAndPendingImport() {
        var saved: [ClueCard] = []
        let session = CardDraftSession(card: ClueCard(header: "Original")) { saved.append($0) }
        #expect(session.beginImport())
        session.draft.header = "Discard this"
        session.cancel()
        session.requestSave()
        session.completeImport([ContentBlock(kind: .image, assetID: UUID().uuidString.lowercased() + ".png")],
                               isDetails: true, anchor: .start(in: []))
        #expect(saved.isEmpty)
        #expect(session.importsInFlight == 0)
    }

    @Test @MainActor func failedPendingImportStillSavesOtherEditsAfterDismiss() {
        var saved: [ClueCard] = []
        var reported: [String] = []
        let session = CardDraftSession(card: ClueCard(header: "Original"), reportError: { reported.append($0) }) { saved.append($0) }
        #expect(session.beginImport())
        session.draft.header = "Keep this edit"
        session.requestSave()
        session.completeImport([], error: "Unreadable media", isDetails: false, anchor: .start(in: []))
        #expect(saved.count == 1 && saved.first?.header == "Keep this edit")
        #expect(session.error == "Unreadable media")
        #expect(reported == ["Unreadable media"])
    }
}
