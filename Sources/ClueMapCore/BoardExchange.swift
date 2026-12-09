import CoreGraphics
import Foundation

public struct BoardExchangeError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// A public interchange contract, deliberately independent of workspace storage.
public struct BoardExchange: Decodable, Sendable {
    public static let maximumBytes = 2_000_000
    public let format: String
    public let version: Int
    public let board: Board?
    public let nodes: [Node]
    public let edges: [Edge]?

    public struct Board: Decodable, Sendable {
        public let title: String?
        public let references: String?
    }

    public struct Block: Decodable, Sendable {
        public let type: ContentKind
        public let text: String
        public let url: String?

        var contentBlock: ContentBlock {
            ContentBlock(kind: type, text: text, url: url ?? "")
        }
    }

    public struct Node: Decodable, Sendable {
        public enum Kind: String, Decodable, Sendable { case card, shape, text }
        public let id: String
        public let type: Kind
        public let title: String?
        public let content: [Block]?
        public let details: [Block]?
        public let references: String?
        public let showInNotes: Bool?
        public let text: String?
        public let shape: FrameShape?
        public let width: Double?
        public let height: Double?
        public let x: Double?
        public let y: Double?
    }

    public struct Edge: Decodable, Sendable {
        public let id: String?
        public let from: String
        public let to: String
        public let type: ConnectionType?
        public let fromSide: ConnectionPort?
        public let toSide: ConnectionPort?
    }

    public static func decode(_ input: String) throws -> Self {
        guard input.utf8.count <= maximumBytes else { throw BoardExchangeError("The import exceeds the 2 MB limit.") }
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            let lines = text.components(separatedBy: .newlines)
            guard ["```", "```json"].contains(lines.first), lines.last == "```" else {
                throw BoardExchangeError("Use one JSON object, optionally enclosed in a single ```json code block.")
            }
            text = lines.dropFirst().dropLast().joined(separator: "\n")
        }
        guard let data = text.data(using: .utf8) else { throw BoardExchangeError("The input must be UTF-8 JSON.") }
        do {
            let json = try JSONSerialization.jsonObject(with: data)
            try validateFields(json)
            let value = try JSONDecoder().decode(Self.self, from: data)
            try value.validate()
            return value
        } catch let error as BoardExchangeError { throw error }
        catch let error as DecodingError {
            let path: String
            switch error {
            case .keyNotFound(let key, let context):
                path = (context.codingPath + [key]).map(\.stringValue).joined(separator: ".")
            case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
                path = context.codingPath.map(\.stringValue).joined(separator: ".")
            @unknown default: path = ""
            }
            throw BoardExchangeError("Invalid or missing value at \(path.isEmpty ? "document" : path). Check the Exchange v1 specification.")
        } catch {
            throw BoardExchangeError("Invalid JSON. Paste one complete JSON object without surrounding explanation.")
        }
    }

    private static func validateFields(_ json: Any) throws {
        func object(_ value: Any, keys: Set<String>, path: String) throws -> [String: Any] {
            guard let object = value as? [String: Any] else { throw BoardExchangeError("\(path) must be a JSON object.") }
            if let key = Set(object.keys).subtracting(keys).sorted().first {
                throw BoardExchangeError("Unsupported field \(path).\(key). Nothing was imported.")
            }
            if let key = object.first(where: { $0.value is NSNull })?.key {
                throw BoardExchangeError("\(path).\(key) cannot be null. Omit optional fields instead.")
            }
            if let key = object.first(where: { ($0.value as? String).map { $0.count > 20_000 } == true })?.key {
                throw BoardExchangeError("\(path).\(key) exceeds 20000 characters.")
            }
            return object
        }
        let root = try object(json, keys: ["format", "version", "board", "nodes", "edges"], path: "document")
        if let board = root["board"] { _ = try object(board, keys: ["title", "references"], path: "board") }
        if let nodes = root["nodes"] as? [Any] {
            guard (1...100).contains(nodes.count) else { throw BoardExchangeError("Include between 1 and 100 nodes.") }
            for (index, node) in nodes.enumerated() {
                let path = "nodes[\(index)]"
                let value = try object(node, keys: ["id", "type", "title", "content", "details", "references", "showInNotes",
                    "text", "shape", "width", "height", "x", "y"], path: path)
                let type = value["type"] as? String
                let incompatible: Set<String>
                switch type {
                case "card": incompatible = ["text", "shape"]
                case "shape": incompatible = ["title", "content", "details", "references", "showInNotes"]
                case "text": incompatible = ["title", "content", "details", "references", "showInNotes", "shape"]
                default: throw BoardExchangeError("\(path).type must be card, shape or text.")
                }
                if let key = Set(value.keys).intersection(incompatible).sorted().first {
                    throw BoardExchangeError("\(path).\(key) does not apply to a \(type ?? "") node.")
                }
                for section in ["content", "details"] {
                    if let blocks = value[section] as? [Any] {
                        guard blocks.count <= 100 else { throw BoardExchangeError("\(path).\(section) exceeds 100 blocks.") }
                        for (offset, block) in blocks.enumerated() {
                            _ = try object(block, keys: ["type", "text", "url"], path: "\(path).\(section)[\(offset)]")
                        }
                    }
                }
            }
        }
        if let edges = root["edges"] as? [Any] {
            guard edges.count <= 300 else { throw BoardExchangeError("Include no more than 300 connections.") }
            for (index, edge) in edges.enumerated() {
                _ = try object(edge, keys: ["id", "from", "to", "type", "fromSide", "toSide"], path: "edges[\(index)]")
            }
        }
    }

    private func validate() throws {
        guard format == "clue-map", version == 1 else { throw BoardExchangeError("Expected format \"clue-map\" and version 1.") }
        guard (1...100).contains(nodes.count), (edges?.count ?? 0) <= 300 else {
            throw BoardExchangeError("An import supports 1–100 nodes and up to 300 connections.")
        }
        var ids = Set<String>()
        var textCount = 0
        for node in nodes {
            textCount += (node.title ?? "").count + (node.text ?? "").count + (node.references ?? "").count
                + ((node.content ?? []) + (node.details ?? [])).reduce(0) { $0 + $1.text.count + ($1.url ?? "").count }
            guard !node.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, node.id.count <= 100,
                  ids.insert(node.id).inserted else { throw BoardExchangeError("Node IDs must be unique, nonempty strings of at most 100 characters: \(node.id.prefix(100)).") }
            for (field, number) in [("x", node.x), ("y", node.y)] {
                if let number, !number.isFinite || abs(number) > 10_000_000 {
                    throw BoardExchangeError("Node \(node.id): \(field) must be finite and within ±10000000.")
                }
            }
            guard textCount <= 200_000 else { throw BoardExchangeError("The import exceeds 200000 characters of node content.") }
            if let width = node.width, !width.isFinite || !(120...800).contains(width) {
                throw BoardExchangeError("Node \(node.id): width must be between 120 and 800.")
            }
            if let height = node.height, !height.isFinite || !(44...1600).contains(height) {
                throw BoardExchangeError("Node \(node.id): height must be between 44 and 1600.")
            }
            if node.shape == .text { throw BoardExchangeError("Node \(node.id): use type \"text\" for standalone Text.") }
            for block in (node.content ?? []) + (node.details ?? []) {
                guard [.text, .markdown, .code, .link].contains(block.type) else {
                    throw BoardExchangeError("Node \(node.id): v1 supports text, markdown, code and link blocks, not file or media imports.")
                }
                guard !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw BoardExchangeError("Node \(node.id): each block needs nonempty text (the display name for links).")
                }
                if block.type == .link {
                    guard let url = block.url, let components = URLComponents(string: url),
                          ["https", "http"].contains(components.scheme?.lowercased() ?? ""),
                          let host = components.host, !host.isEmpty, components.user == nil, components.password == nil,
                          !url.contains(where: \.isWhitespace) else {
                        throw BoardExchangeError("Node \(node.id): links require an http/https URL without credentials or whitespace.")
                    }
                } else if block.url != nil { throw BoardExchangeError("Node \(node.id): only link blocks accept url.") }
            }
            if node.type == .card, (node.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               (node.content ?? []).isEmpty, (node.details ?? []).isEmpty {
                throw BoardExchangeError("Card \(node.id) needs a title, Content or Details.")
            }
            if node.type == .text, (node.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw BoardExchangeError("Text node \(node.id) needs nonempty text.")
            }
        }
        var edgeIDs = Set<String>()
        for edge in edges ?? [] {
            guard ids.contains(edge.from), ids.contains(edge.to), edge.from != edge.to else {
                throw BoardExchangeError("Connection \(edge.from) → \(edge.to) must reference two different nodes in this import.")
            }
            if let id = edge.id, id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || id.count > 100 || !edgeIDs.insert(id).inserted {
                throw BoardExchangeError("Connection IDs, when provided, must be nonblank, unique and at most 100 characters.")
            }
            if (edge.fromSide != nil || edge.toSide != nil), edge.type != .anchored {
                throw BoardExchangeError("Connection \(edge.from) → \(edge.to): fixed sides require type \"anchored\".")
            }
        }
    }

    public func materialize() throws -> ImportedBoardElements {
        try validate()
        let ids = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, UUID()) })
        var cards: [ClueCard] = []
        var frames: [ClueFrame] = []
        var order: [UUID] = []
        for node in nodes {
            guard let id = ids[node.id] else { throw BoardExchangeError("Could not create node \(node.id).") }
            order.append(id)
            switch node.type {
            case .card:
                cards.append(ClueCard(id: id, header: node.title ?? "", content: (node.content ?? []).map(\.contentBlock),
                    details: (node.details ?? []).map(\.contentBlock), width: node.width ?? 320, height: node.height,
                    references: node.references ?? "", isNote: node.showInNotes ?? false,
                    automaticallySizesWidth: node.width == nil))
            case .shape, .text:
                frames.append(ClueFrame(id: id, width: node.width ?? (node.type == .text ? 320 : 180),
                    height: node.height ?? 70, appearance: ConnectionAppearance(width: 1.5,
                        color: ConnectionColor(red: 0.33, green: 0.33, blue: 0.33), opacity: 1),
                    shape: node.type == .text ? .text : (node.shape ?? .roundedRectangle), text: node.text ?? "",
                    fillColor: node.type == .text ? nil : ConnectionColor(red: 1, green: 1, blue: 1),
                    fillOpacity: 1, cornerRadius: 10))
            }
        }
        let connections = try (edges ?? []).map { edge -> Connection in
            guard let a = ids[edge.from], let b = ids[edge.to] else {
                throw BoardExchangeError("Could not resolve connection \(edge.from) → \(edge.to).")
            }
            let anchored = edge.type == .anchored
            return Connection(a: a, b: b, aPort: anchored ? (edge.fromSide ?? .right) : nil,
                bPort: anchored ? (edge.toSide ?? .left) : nil, type: edge.type ?? .free)
        }
        return ImportedBoardElements(cards: cards, frames: frames, connections: connections, order: order,
            title: board?.title ?? "", references: board?.references ?? "")
    }
}

public struct ImportedBoardElements: Sendable {
    public var cards: [ClueCard]
    public var frames: [ClueFrame]
    public let connections: [Connection]
    public let order: [UUID]
    public let title: String
    public let references: String
}

public enum BoardImportLayout {
    /// Shelf layout preserves input order and uses measured native content sizes.
    public static func positions(sizes: [CGSize], occupied: [CGRect], preferredOrigin: CGPoint,
                                 gap: CGFloat = 80) -> [CGPoint] {
        guard !sizes.isEmpty else { return [] }
        let right = occupied.map(\.maxX).max()
        let origin = CGPoint(x: right.map { max(preferredOrigin.x, $0 + gap) } ?? preferredOrigin.x,
                             y: preferredOrigin.y)
        let columns = min(3, sizes.count)
        let columnWidth = sizes.map(\.width).max() ?? 320
        var result: [CGPoint] = []
        var y = origin.y
        for start in stride(from: 0, to: sizes.count, by: columns) {
            let row = Array(sizes[start..<min(start + columns, sizes.count)])
            for column in row.indices {
                result.append(CGPoint(x: origin.x + CGFloat(column) * (columnWidth + gap), y: y))
            }
            y += (row.map(\.height).max() ?? 0) + gap
        }
        return result
    }
}
