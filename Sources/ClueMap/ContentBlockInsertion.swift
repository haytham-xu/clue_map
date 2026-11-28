import ClueMapCore
import Foundation

/// Keeps an insertion attached to the chosen gap while image work is asynchronous.
struct ContentInsertionAnchor: Equatable, Sendable {
    let previousID: UUID?
    let nextID: UUID?

    static func start(in blocks: [ContentBlock]) -> Self {
        Self(previousID: nil, nextID: blocks.first?.id)
    }

    static func after(_ id: UUID, in blocks: [ContentBlock]) -> Self {
        guard let index = blocks.firstIndex(where: { $0.id == id }) else {
            return Self(previousID: id, nextID: nil)
        }
        let next = blocks.indices.contains(index + 1) ? blocks[index + 1].id : nil
        return Self(previousID: id, nextID: next)
    }

    func insert(_ additions: [ContentBlock], into blocks: inout [ContentBlock]) {
        guard !additions.isEmpty else { return }
        let index: Int
        if previousID == nil {
            index = 0
        } else if let previousID, let previous = blocks.firstIndex(where: { $0.id == previousID }) {
            index = previous + 1
        } else if let nextID, let next = blocks.firstIndex(where: { $0.id == nextID }) {
            index = next
        } else {
            index = blocks.endIndex
        }
        blocks.insert(contentsOf: additions, at: index)
    }
}
