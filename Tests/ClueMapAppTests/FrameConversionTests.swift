import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct FrameConversionTests {
    @Test func globalDetailsPreferenceDefaultsOffAndPersistsWhenPreferencesAreInjected() throws {
        let suite = "ClueMapTests." + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let first = AppStore(directoryURL: directory, preferences: preferences)
        #expect(first.detailsVisibilityEnabled)
        first.detailsVisibilityEnabled = false
        let restored = AppStore(directoryURL: directory, preferences: preferences)
        #expect(!restored.detailsVisibilityEnabled)
    }

    @Test func convertingFilledRoundedFramePreservesContentRelationshipsAndUndo() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let color = ConnectionColor(red: 0.2, green: 0.4, blue: 0.8)
        let peer = ClueCard(header: "Peer", position: MapPoint(x: 500, y: 80))
        let frame = ClueFrame(title: "A clue", position: MapPoint(x: -30, y: 45), width: 240, height: 110,
            shape: .roundedRectangle, text: "Body 😀", fillColor: ConnectionColor(red: 0.8, green: 0.7, blue: 0.6),
            titleTextStyle: TextStyle(size: 19), textStyle: TextStyle(size: 16),
            textColorRanges: [TextColorRange(location: 5, length: 2, color: color)])
        let connection = Connection(a: peer.id, b: frame.id, bPort: .left, type: .anchored)
        let group = ClueGroup(memberIDs: [peer.id, frame.id])
        let board = ClueBoard(name: "Conversion", cards: [peer], connections: [connection], frames: [frame],
            groups: [group], layerOrder: [peer.id, frame.id])
        try await WorkspaceRepository(directoryURL: directory).save(
            WorkspaceDocument(selectedBoardID: board.id, boards: [board]))
        let store = AppStore(directoryURL: directory, preferences: nil)
        await store.load()

        store.convertFrameToCard(frame.id, in: board.id)

        let convertedBoard = try #require(store.currentBoard)
        let converted = try #require(convertedBoard.cards.first { $0.id != peer.id })
        #expect(converted.header == frame.title)
        #expect(converted.headerTextStyle == frame.titleTextStyle)
        #expect(converted.position == frame.position && converted.width == frame.width && converted.height == frame.height)
        let convertedText = try #require(converted.content.first)
        #expect(convertedText.kind == .text && convertedText.text == frame.text)
        #expect(convertedText.textStyle == frame.textStyle && convertedText.textColorRanges == frame.textColorRanges)
        #expect(converted.content.count == 1)
        #expect(convertedBoard.frames.isEmpty)
        #expect(convertedBoard.connections[0].b == converted.id && convertedBoard.connections[0].bPort == .left)
        #expect(convertedBoard.groups[0].memberIDs == [peer.id, converted.id])
        #expect(convertedBoard.orderedElementIDs == [peer.id, converted.id])
        #expect(store.selectedCardID == converted.id)

        store.undo()
        #expect(store.currentBoard == board)
        store.redo()
        #expect(store.currentBoard == convertedBoard)
    }
}
