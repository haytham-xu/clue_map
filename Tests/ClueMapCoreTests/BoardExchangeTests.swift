import CoreGraphics
import Foundation
import Testing
@testable import ClueMapCore

struct BoardExchangeTests {
    let valid = """
    {"format":"clue-map","version":1,"nodes":[
      {"id":"a","type":"card","title":"Question","content":[{"type":"markdown","text":"## Evidence\\nA finding"}]},
      {"id":"b","type":"shape","text":"Next step"},
      {"id":"c","type":"text","text":"Context"}
    ],"edges":[{"from":"a","to":"b","type":"anchored","fromSide":"bottom","toSide":"top"}]}
    """

    @Test func parsesCodeFencesAndCreatesFreshNativeIdentities() throws {
        let value = try BoardExchange.decode(" \n```json\n" + valid + "\n```\n ")
        let first = try value.materialize(), second = try value.materialize()
        #expect(first.cards.count == 1 && first.frames.count == 2 && first.connections.count == 1)
        #expect(Set(first.order).isDisjoint(with: second.order))
        #expect(first.cards[0].content[0].kind == .markdown && !first.cards[0].isNote)
        #expect(first.frames[0].shape == .roundedRectangle && first.frames[1].shape == .text)
        #expect(first.connections[0].a == first.cards[0].id && first.connections[0].b == first.frames[0].id)
        #expect(first.connections[0].aPort == .bottom && first.connections[0].bPort == .top)
        #expect(first.order == [first.cards[0].id, first.frames[0].id, first.frames[1].id])
    }

    @Test func ignoresExternalCoordinatesAndPreservesLiteralTextAndFragments() throws {
        let input = """
        {"format":"clue-map","version":1,"board":{"title":"Research","references":"Sources"},
        "nodes":[{"id":"a","type":"card","x":-9999,"y":5000,"width":200,"showInNotes":true,
          "content":[{"type":"text","text":"# Literal **text**"},{"type":"link","text":"Source","url":"https://example.com/page#section"}]}]}
        """
        let result = try BoardExchange.decode(input).materialize()
        #expect(result.cards[0].position == MapPoint())
        #expect(result.cards[0].content[0].text == "# Literal **text**")
        #expect(result.cards[0].content[1].url == "https://example.com/page#section")
        #expect(result.cards[0].isNote && !result.cards[0].automaticallySizesWidth && result.cards[0].width == 200)
        #expect(result.title == "Research" && result.references == "Sources")
    }

    @Test(arguments: [
        #"{"format":"clue-map","version":2,"nodes":[{"id":"a","type":"card","title":"A"}]}"#,
        #"{"format":"clue-map","version":true,"nodes":[{"id":"a","type":"card","title":"A"}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card"}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"text","text":""}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"shape","showInNotes":true}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"shape","shape":"text"}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A","width":0}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A","x":1e300}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A","showInNotes":"yes"}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A","content":null}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A","content":{}}]}"#,
        #"{"format":"clue-map","version":1,"nodes":{}}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":" ","type":"shape"}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A","extra":true}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A","content":[{"type":"image","text":"image","assetID":"private.png"}]}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","content":[{"type":"link","text":"Source","url":"file:///tmp/private"}]}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","content":[{"type":"link","text":"Source","url":"https://user:password@example.com"}]}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","content":[{"type":"text","text":"text","url":"https://example.com"}]}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A"},{"id":"a","type":"shape"}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A"}],"edges":[{"from":"a","to":"missing"}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A"}],"edges":[{"from":"a","to":"a"}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","title":"A"},{"id":"b","type":"shape"}],"edges":[{"from":"a","to":"b","fromSide":"right"}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"shape"},{"id":"b","type":"shape"}],"edges":[{"id":" ","from":"a","to":"b"}]}"#,
        #"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"shape"},{"id":"b","type":"shape"}],"edges":[{"id":"e","from":"a","to":"b"},{"id":"e","from":"b","to":"a"}]}"#,
        "```json\n{}\n```\nExtra explanation",
        "not json"
    ])
    func rejectsInvalidInputWithoutPartialResults(input: String) {
        #expect(throws: BoardExchangeError.self) { try BoardExchange.decode(input) }
    }

    @Test func rejectsOversizeInputsAndUnboundedText() throws {
        #expect(throws: BoardExchangeError.self) { try BoardExchange.decode(String(repeating: " ", count: BoardExchange.maximumBytes + 1)) }
        let huge = valid.replacingOccurrences(of: "Question", with: String(repeating: "x", count: 20_001))
        #expect(throws: BoardExchangeError.self) { try BoardExchange.decode(huge) }
        let nodes = (0..<101).map { #"{"id":"\#($0)","type":"shape"}"# }.joined(separator: ",")
        #expect(throws: BoardExchangeError.self) {
            try BoardExchange.decode(#"{"format":"clue-map","version":1,"nodes":[\#(nodes)]}"#)
        }
        let blocks = Array(repeating: #"{"type":"text","text":"Block"}"#, count: 101).joined(separator: ",")
        #expect(throws: BoardExchangeError.self) {
            try BoardExchange.decode(#"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"card","content":[\#(blocks)]}]}"#)
        }
        let edges = Array(repeating: #"{"from":"a","to":"b"}"#, count: 301).joined(separator: ",")
        #expect(throws: BoardExchangeError.self) {
            try BoardExchange.decode(#"{"format":"clue-map","version":1,"nodes":[{"id":"a","type":"shape"},{"id":"b","type":"shape"}],"edges":[\#(edges)]}"#)
        }
        let content = (0..<11).map { #"{"id":"n\#($0)","type":"text","text":"\#(String(repeating: "x", count: 20_000))"}"# }.joined(separator: ",")
        #expect(throws: BoardExchangeError.self) {
            try BoardExchange.decode(#"{"format":"clue-map","version":1,"nodes":[\#(content)]}"#)
        }
    }

    @Test func shippedExampleAndReadmeExampleRemainImportable() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let input = try String(contentsOf: root.appendingPathComponent("examples/ai-research.clue-map.json"), encoding: .utf8)
        let imported = try BoardExchange.decode(input).materialize()
        #expect(imported.cards.count == 3 && imported.frames.count == 2 && imported.connections.count == 4)
        #expect(imported.cards.first?.isDetailsExpanded == false)
        #expect(imported.cards.last?.content.first?.url.hasSuffix("#the-swift-programming-language") == true)
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        let prompt = try #require(readme.components(separatedBy: "```text\n").dropFirst().first?.components(separatedBy: "\n```").first)
        let start = try #require(prompt.range(of: "{\n  \"id\": \"finding-1\""))
        let end = try #require(prompt.range(of: "\n}\nOnly id", range: start.lowerBound..<prompt.endIndex))
        let card = String(prompt[start.lowerBound...end.lowerBound]) + "}"
        #expect(try BoardExchange.decode(#"{"format":"clue-map","version":1,"nodes":[\#(card)]}"#).nodes.count == 1)
    }

    @Test func shelfLayoutAvoidsEveryExistingElementAndEachOther() {
        let sizes = (0..<100).map { CGSize(width: 120 + ($0 % 4) * 150, height: 44 + $0 * 20) }
        let occupied = [CGRect(x: -200, y: -300, width: 900, height: 1200),
                        CGRect(x: 1200, y: 80, width: 300, height: 400)]
        let positions = BoardImportLayout.positions(sizes: sizes, occupied: occupied, preferredOrigin: CGPoint(x: -100, y: 0))
        let rectangles = zip(positions, sizes).map { CGRect(origin: $0, size: $1) }
        #expect(rectangles.count == 100)
        for (index, rect) in rectangles.enumerated() {
            #expect(occupied.allSatisfy { !rect.intersects($0) })
            #expect(rectangles.dropFirst(index + 1).allSatisfy { !rect.intersects($0) })
        }
        #expect(positions[0].x == 1580 && positions[0].y == 0)
    }
}
