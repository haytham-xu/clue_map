import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

extension CardDraftSessionTests {
    @Test @MainActor func editorCheckpointsApplyOnlyExplicitGeometryAndKeepReferencesVerbatim() {
        let card = ClueCard(header: "Original", position: MapPoint(x: 10, y: 20))
        let reference = NoteID(boardID: UUID(), cardID: card.id)
        var legacyCalls = 0
        var applied: [(ClueCard, Set<CardGeometryField>, Bool)] = []
        let session = CardDraftSession(card: card, location: reference,
            folderSave: { _, _, _, _ in legacyCalls += 1; return reference },
            editorSave: { _, draft, _, final, fields in
                applied.append((draft, fields, final)); return reference
            }, save: { _ in legacyCalls += 1 })
        session.draft.header = "Edited body"
        session.draft.references = "  Citation one\nCitation two  "
        #expect(session.updateGeometry(.width, value: 24))
        #expect(session.updateGeometry(.x, value: -55))
        #expect(!session.updateGeometry(.width, value: 0))
        #expect(!session.updateGeometry(.y, value: .infinity))
        session.checkpoint()
        #expect(applied.count == 1 && applied[0].1 == [.width, .x] && !applied[0].2)
        #expect(applied[0].0.width == 24 && applied[0].0.position == MapPoint(x: -55, y: 20))
        #expect(applied[0].0.references == "  Citation one\nCitation two  ")
        #expect(session.geometryEdits.isEmpty && legacyCalls == 0)
        session.checkpoint()
        #expect(applied.count == 2 && applied[1].1.isEmpty)
        session.requestSave()
        #expect(applied.count == 3 && applied[2].2 && applied[2].0.references == applied[0].0.references)
        #expect(legacyCalls == 0)
    }

    @Test @MainActor func pendingDraftReuseKeepsDirtyLayoutAndRefreshesOtherGeometry() {
        var card = ClueCard(header: "Original", position: MapPoint(x: 10, y: 20), height: 200)
        card.references = "Original source"
        let reference = NoteID(boardID: UUID(), cardID: card.id)
        let destination = UUID()
        let namespace = UUID().uuidString + "#" + reference.boardID.uuidString
        var applied: [(ClueCard, Set<CardGeometryField>)] = []
        let callback: (NoteID, ClueCard, UUID, Bool, Set<CardGeometryField>) -> NoteID? = { location, draft, folder, _, fields in
            applied.append((draft, fields)); return NoteID(boardID: folder, cardID: location.cardID)
        }
        let session = CardDraftSession.reusable(card: card, namespace: namespace, reportError: { _ in },
            location: reference, editorSave: callback, save: { _ in })
        defer { session.cancel() }
        #expect(session.beginImport())
        session.draft.header = "Keep typed header"
        session.draft.references = "Keep pending references"
        #expect(session.updateGeometry(.width, value: 12))
        #expect(session.updateGeometry(.height, value: nil))
        #expect(session.updateGeometry(.x, value: -100))
        session.destinationBoardID = destination
        session.requestSave()
        #expect(applied.isEmpty)
        var current = card
        current.width = 700; current.height = 300; current.position = MapPoint(x: 999, y: 888)
        let reopened = CardDraftSession.reusable(card: current, namespace: namespace, reportError: { _ in },
            location: reference, editorSave: callback, save: { _ in })
        #expect(reopened === session && reopened.importsInFlight == 1)
        #expect(reopened.draft.width == 12 && reopened.draft.height == nil)
        #expect(reopened.draft.position == MapPoint(x: -100, y: 888))
        #expect(reopened.draft.header == "Keep typed header" && reopened.draft.references == "Keep pending references")
        #expect(reopened.destinationBoardID == destination && reopened.geometryEdits == [.width, .height, .x])
        reopened.requestSave()
        reopened.completeImport([ContentBlock(kind: .text, text: "Imported content")],
                                isDetails: false, anchor: .start(in: reopened.draft.content))
        #expect(applied.count == 1 && applied[0].1 == [.width, .height, .x])
        #expect(applied[0].0.references == "Keep pending references")
        #expect(reopened.location?.boardID == destination && reopened.geometryEdits.isEmpty)
    }

    @Test @MainActor func externalReferencesSynchronizeOnlyTheirClosingDraftWithoutResettingEdits() {
        let card = ClueCard(header: "Original")
        let aReference = NoteID(boardID: UUID(), cardID: card.id)
        let bReference = NoteID(boardID: UUID(), cardID: card.id)
        let aNamespace = UUID().uuidString + "#" + aReference.boardID.uuidString
        let bNamespace = UUID().uuidString + "#" + bReference.boardID.uuidString
        var saved: [ClueCard] = []
        var fields: [Set<CardGeometryField>] = []
        let a = CardDraftSession.reusable(card: card, namespace: aNamespace, reportError: { _ in },
            location: aReference, editorSave: { location, draft, _, _, dirty in
                saved.append(draft); fields.append(dirty); return location
            }, save: { _ in })
        let b = CardDraftSession.reusable(card: card, namespace: bNamespace, reportError: { _ in },
            location: bReference, save: { _ in })
        defer { a.cancel(); b.cancel() }
        #expect(a.beginImport())
        a.draft.header = "Typed while importing"
        a.draft.references = "Old source"
        b.draft.references = "Other Board's source"
        #expect(a.updateGeometry(.width, value: 16))
        a.requestSave()
        CardDraftSession.synchronizeReferences(cardID: card.id, references: "Edited from References panel", namespace: aNamespace)
        #expect(a.draft.header == "Typed while importing" && a.importsInFlight == 1)
        #expect(a.geometryEdits == [.width] && a.draft.width == 16)
        #expect(a.draft.references == "Edited from References panel")
        #expect(b.draft.references == "Other Board's source")
        a.completeImport([ContentBlock(kind: .text, text: "Late material")], isDetails: true, anchor: .start(in: []))
        #expect(saved.count == 1 && fields == [[.width]])
        #expect(saved[0].references == "Edited from References panel" && saved[0].details.first?.text == "Late material")
    }

    @Test @MainActor func undoReloadDropsGeometryIntentButKeepsImportsAndRestoredReferences() {
        var card = ClueCard(header: "Original")
        card.references = "Original references"
        let reference = NoteID(boardID: UUID(), cardID: card.id)
        var saved: [ClueCard] = []
        var fields: [Set<CardGeometryField>] = []
        let session = CardDraftSession(card: card, location: reference,
            editorSave: { location, draft, _, _, dirty in saved.append(draft); fields.append(dirty); return location },
            save: { _ in })
        #expect(session.beginImport())
        #expect(session.updateGeometry(.width, value: 8))
        session.draft.references = "Discarded references"
        var restored = card
        restored.width = 500; restored.references = "Restored references"
        session.reloadFromExternal(restored)
        #expect(session.geometryEdits.isEmpty && session.importsInFlight == 1)
        session.requestSave()
        session.completeImport([ContentBlock(kind: .text, text: "Kept import")], isDetails: false, anchor: .start(in: []))
        #expect(saved.count == 1 && fields[0].isEmpty)
        #expect(saved[0].width == 500 && saved[0].references == "Restored references")
        #expect(saved[0].content.first?.text == "Kept import")
    }

    @Test @MainActor func metadataSaveFailureKeepsIntentAndDoesNotFallBackToOlderFolderCallback() {
        let card = ClueCard(header: "Original")
        let reference = NoteID(boardID: UUID(), cardID: card.id)
        var fail = true
        var legacyCalls = 0
        var applied: [Set<CardGeometryField>] = []
        let session = CardDraftSession(card: card, location: reference,
            folderSave: { _, _, _, _ in legacyCalls += 1; return reference },
            editorSave: { location, _, _, _, fields in
                if fail { return nil }; applied.append(fields); return location
            }, save: { _ in legacyCalls += 1 })
        #expect(session.updateGeometry(.y, value: -300))
        session.draft.references = "Typed sources"
        session.checkpoint()
        #expect(session.geometryEdits == [.y] && session.error != nil && legacyCalls == 0)
        fail = false
        session.checkpoint()
        #expect(applied == [[.y]] && session.geometryEdits.isEmpty && session.error == nil)
        #expect(session.draft.references == "Typed sources")
        session.cancel()
    }

    @Test @MainActor func explicitCancelDiscardsReferencesAndGeometryWithPendingMedia() {
        let card = ClueCard(header: "Original", height: 200)
        let reference = NoteID(boardID: UUID(), cardID: card.id)
        var saves = 0
        let session = CardDraftSession(card: card, location: reference,
            editorSave: { location, _, _, _, _ in saves += 1; return location }, save: { _ in saves += 1 })
        #expect(session.beginImport())
        #expect(session.updateGeometry(.height, value: nil))
        #expect(session.updateGeometry(.width, value: 20))
        session.draft.references = "Cancel these sources"
        session.cancel()
        session.requestSave()
        session.completeImport([], isDetails: false, anchor: .start(in: []))
        #expect(saves == 0 && session.importsInFlight == 0)
    }
}
