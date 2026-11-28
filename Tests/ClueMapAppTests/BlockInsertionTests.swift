import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

struct BlockInsertionTests {
    @Test func insertsDifferentKindsInTheChosenGap() {
        let first = ContentBlock(kind: .text, text: "Before")
        let last = ContentBlock(kind: .text, text: "After")
        var blocks = [first, last]
        let additions = [ContentBlock(kind: .link, url: "https://example.com"), ContentBlock(kind: .image, assetID: "test-image")]
        let anchor = ContentInsertionAnchor.after(first.id, in: blocks)
        anchor.insert(additions, into: &blocks)
        #expect(blocks.map(\.id) == [first.id] + additions.map(\.id) + [last.id])
    }

    @Test func asyncImageFollowsItsAnchorAfterReordering() {
        let first = ContentBlock(kind: .text, text: "First")
        let middle = ContentBlock(kind: .text, text: "Clicked gap")
        let last = ContentBlock(kind: .text, text: "Last")
        var blocks = [first, middle, last]
        let anchor = ContentInsertionAnchor.after(middle.id, in: blocks)
        blocks = [middle, last, first]
        let image = ContentBlock(kind: .image, assetID: "test-image")
        anchor.insert([image], into: &blocks)
        #expect(blocks.map(\.id) == [middle.id, image.id, last.id, first.id])
    }

    @Test func removedAnchorKeepsInsertionBeforeItsOriginalNeighbour() {
        let first = ContentBlock(kind: .text, text: "Removed")
        let next = ContentBlock(kind: .text, text: "Next")
        var blocks = [first, next]
        let anchor = ContentInsertionAnchor.after(first.id, in: blocks)
        blocks.removeFirst()
        let inserted = ContentBlock(kind: .link, url: "https://example.com")
        anchor.insert([inserted], into: &blocks)
        #expect(blocks.map(\.id) == [inserted.id, next.id])
    }

    @Test func removedGapDoesNotOverwriteUnrelatedNewContent() {
        let first = ContentBlock(kind: .text, text: "Old first")
        let last = ContentBlock(kind: .text, text: "Old last")
        var blocks = [first, last]
        let anchor = ContentInsertionAnchor.after(first.id, in: blocks)
        let unrelated = ContentBlock(kind: .text, text: "New content")
        blocks = [unrelated]
        let image = ContentBlock(kind: .image, assetID: "test-image")
        anchor.insert([image], into: &blocks)
        #expect(blocks.map(\.id) == [unrelated.id, image.id])
    }

    @Test func beginningInsertionStaysAtBeginningAfterOtherEdits() {
        let original = ContentBlock(kind: .text, text: "Original first block")
        var blocks = [original]
        let anchor = ContentInsertionAnchor.start(in: blocks)
        let later = ContentBlock(kind: .text, text: "Added during import")
        blocks.insert(later, at: 0)
        let image = ContentBlock(kind: .image, assetID: "test-image")
        anchor.insert([image], into: &blocks)
        #expect(blocks.map(\.id) == [image.id, later.id, original.id])
    }
}
