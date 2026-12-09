import Foundation
import Testing
@testable import ClueMapCore

struct CanvasSelectionCopyTests {
    @Test func pasteKeepsCompleteCardAndFramePresentationWithFreshIdentities() throws {
        let card = ClueCard(header: "Exact copy", content: [ContentBlock(kind: .markdown, text: "**Literal source**", textStyle: TextStyle(size: 22))],
            details: [ContentBlock(kind: .link, text: "Source", url: "https://example.com/#section")],
            position: MapPoint(x: -80, y: 45), isDetailsExpanded: true, width: 237, height: 413,
            references: "Separate references", isNote: true, automaticallySizesWidth: false,
            headerTextStyle: TextStyle(size: 31, weight: .bold), referencesTextStyle: TextStyle(size: 17))
        let frame = ClueFrame(title: "Named shape", position: MapPoint(x: 300, y: 70), width: 80, height: 90,
            shape: .diamond, text: "Center", fillColor: .accent, fillOpacity: 0.6)
        let edge = Connection(a: card.id, b: frame.id, aPort: .right, bPort: .left,
            type: .anchored, waypoints: [MapPoint(x: 280, y: 95)])
        let board = ClueBoard(name: "Copy", cards: [card], connections: [edge], frames: [frame],
            groups: [ClueGroup(memberIDs: [card.id, frame.id])], layerOrder: [frame.id, card.id])
        let snapshot = CanvasSelectionCopy(board: board, selection: [card.id, frame.id])
        let decoded = try JSONDecoder().decode(CanvasSelectionCopy.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded.isValid)
        let copy = try decoded.materialized(at: MapPoint(x: 20, y: 100))
        var restored = copy.cards[0]
        #expect(restored.id != card.id && restored.content[0].id != card.content[0].id && restored.details[0].id != card.details[0].id)
        restored.id = card.id; restored.position = card.position
        restored.content[0].id = card.content[0].id; restored.details[0].id = card.details[0].id
        #expect(restored == card)
        var restoredFrame = copy.frames[0]; restoredFrame.id = frame.id; restoredFrame.position = frame.position
        #expect(restoredFrame == frame)
        #expect(copy.cards[0].position == MapPoint(x: 20, y: 100))
        #expect(copy.frames[0].position == MapPoint(x: 400, y: 125))
        #expect(copy.connections[0].a == copy.cards[0].id && copy.connections[0].b == copy.frames[0].id)
        #expect(copy.connections[0].waypoints == [MapPoint(x: 380, y: 150)])
        #expect(copy.groups[0].memberIDs == [copy.cards[0].id, copy.frames[0].id])
        #expect(copy.order == [copy.frames[0].id, copy.cards[0].id])
        #expect(try decoded.materialized(at: MapPoint()).cards[0].id != copy.cards[0].id)
    }

    @Test func singleCardCopyRetainsNaturalHeightPolicyAndOmitsExternalEdges() throws {
        let card = ClueCard(header: "Natural", width: 460, automaticallySizesWidth: true)
        let peer = ClueCard(header: "Other")
        let board = ClueBoard(name: "Natural", cards: [card, peer], connections: [Connection(a: card.id, b: peer.id)])
        let copy = try CanvasSelectionCopy(board: board, selection: [card.id]).materialized(at: MapPoint())
        #expect(copy.cards[0].height == nil && copy.cards[0].automaticallySizesWidth && copy.cards[0].width == 460)
        #expect(copy.connections.isEmpty && copy.groups.isEmpty)
    }
}
