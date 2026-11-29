import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

// Keep registry lifecycle checks in the existing serialized session suite.
extension CardDraftSessionTests {
    @Test @MainActor func closingNoteSynchronizesUndoWithinItsNamespaceBeforeImportFinishes() {
        var aSaved: [ClueCard] = []
        var bSaved: [ClueCard] = []
        var aCheckpoints = 0
        var bCheckpoints = 0
        let block = ContentBlock(kind: .text, text: "Before Undo")
        let card = ClueCard(header: "Same card ID", content: [block], isNote: true)
        let aNamespace = UUID().uuidString + "#A"
        let bNamespace = UUID().uuidString + "#B"
        let a = CardDraftSession.reusable(card: card, namespace: aNamespace, reportError: { _ in },
            checkpoint: { _ in aCheckpoints += 1 }, save: { aSaved.append($0) })
        let b = CardDraftSession.reusable(card: card, namespace: bNamespace, reportError: { _ in },
            checkpoint: { _ in bCheckpoints += 1 }, save: { bSaved.append($0) })
        #expect(a.beginImport() && b.beginImport())
        a.requestSave()
        CardDraftSession.checkpointAllOpenSessions(namespacePrefix: aNamespace)
        #expect(aCheckpoints == 1 && bCheckpoints == 0)
        var restored = card
        restored.content[0].text = "Restored by Undo"
        CardDraftSession.synchronize(card: restored, namespace: aNamespace)
        #expect(a.draft.content[0].text == "Restored by Undo" && a.importsInFlight == 1)
        #expect(b.draft.content[0].text == "Before Undo" && b.importsInFlight == 1)
        let image = ContentBlock(kind: .image, assetID: UUID().uuidString.lowercased() + ".png")
        a.completeImport([image], isDetails: false, anchor: .after(block.id, in: card.content))
        b.requestSave()
        b.completeImport([], isDetails: false, anchor: .start(in: []))
        #expect(aSaved.count == 1 && aSaved[0].content[0].text == "Restored by Undo")
        #expect(aSaved[0].content.last?.id == image.id)
        #expect(bSaved.count == 1 && bSaved[0].content[0].text == "Before Undo")
    }

    @Test @MainActor func noteCheckpointsKeepDraftAliveAndBlankBlocksUntilFinalSave() {
        var checkpoints: [ClueCard] = []
        var final: [ClueCard] = []
        let text = ContentBlock(kind: .text, text: "Useful content")
        let blank = ContentBlock(kind: .text, text: " ")
        let session = CardDraftSession(card: ClueCard(header: "  Visible title  ", content: [text, blank], isNote: true),
            checkpoint: { checkpoints.append($0) }, save: { final.append($0) })
        session.checkpoint()
        #expect(checkpoints.count == 1 && checkpoints[0].header == "Visible title")
        #expect(checkpoints[0].content.count == 2)
        #expect(session.draft.header == "  Visible title  " && session.draft.content.count == 2)
        #expect(session.beginImport())
        session.draft.content[0].text = "Edited while importing"
        session.checkpoint()
        #expect(checkpoints.count == 2 && final.isEmpty && session.importsInFlight == 1)
        session.requestSave()
        #expect(final.isEmpty)
        let image = ContentBlock(kind: .image, assetID: UUID().uuidString.lowercased() + ".png")
        session.completeImport([image], isDetails: false, anchor: .after(text.id, in: session.draft.content))
        session.requestSave(); session.checkpoint()
        #expect(final.count == 1 && final[0].content.map { $0.id } == [text.id, image.id])
        #expect(final[0].content[0].text == "Edited while importing")
        #expect(checkpoints.count == 2)
    }

    @Test @MainActor func noteSessionNamespacesAndUpdatedCheckpointSurviveReopening() {
        var originalCheckpoints = 0
        var updatedCheckpoints: [ClueCard] = []
        var savedA: [ClueCard] = []
        var savedB: [ClueCard] = []
        let card = ClueCard(header: "Shared ID", isNote: true)
        let aNamespace = UUID().uuidString
        let bNamespace = UUID().uuidString
        let a = CardDraftSession.reusable(card: card, namespace: aNamespace, reportError: { _ in },
            checkpoint: { _ in originalCheckpoints += 1 }, save: { savedA.append($0) })
        #expect(a.beginImport())
        a.draft.header = "Board A draft"
        a.checkpoint(); a.requestSave()
        let reopened = CardDraftSession.reusable(card: card, namespace: aNamespace, reportError: { _ in },
            checkpoint: { updatedCheckpoints.append($0) }, save: { savedA.append($0) })
        let b = CardDraftSession.reusable(card: card, namespace: bNamespace, reportError: { _ in },
            checkpoint: { updatedCheckpoints.append($0) }, save: { savedB.append($0) })
        #expect(reopened === a && b !== a && reopened.importsInFlight == 1)
        reopened.checkpoint()
        #expect(originalCheckpoints == 1 && updatedCheckpoints.first?.header == "Board A draft")
        b.draft.header = "Board B draft"
        CardDraftSession.checkpointAllOpenSessions()
        #expect(updatedCheckpoints.contains { $0.header == "Board B draft" })
        CardDraftSession.cancel(cardID: card.id, namespace: aNamespace)
        a.completeImport([ContentBlock(kind: .image, assetID: UUID().uuidString.lowercased() + ".png")],
            isDetails: false, anchor: .start(in: []))
        b.requestSave()
        #expect(savedA.isEmpty && savedB.count == 1 && savedB[0].header == "Board B draft")
    }

    @Test @MainActor func noteUndoReloadPreservesPendingImportAndFinalDestination() {
        var final: [ClueCard] = []
        let block = ContentBlock(kind: .text, text: "Before")
        let card = ClueCard(header: "Original", content: [block], isNote: true)
        let session = CardDraftSession(card: card, checkpoint: { _ in }, save: { final.append($0) })
        let anchor = ContentInsertionAnchor.after(block.id, in: session.draft.content)
        #expect(session.beginImport())
        session.draft.content[0].text = "Edited"
        var undo = card
        undo.content[0].text = "Restored content"
        session.reloadFromExternal(undo)
        #expect(session.importsInFlight == 1 && session.draft.content[0].text == "Restored content")
        session.requestSave()
        let video = ContentBlock(kind: .video, assetID: UUID().uuidString.lowercased() + ".mov")
        session.completeImport([video], isDetails: false, anchor: anchor)
        #expect(final.count == 1 && final[0].id == card.id)
        #expect(final[0].content.map { $0.id } == [block.id, video.id])
        #expect(final[0].content[0].text == "Restored content")
    }
}
