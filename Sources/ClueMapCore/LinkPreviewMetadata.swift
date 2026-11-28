import Foundation

public struct LinkPreviewMetadata: Codable, Equatable, Sendable {
    public var originalURL: URL
    public var resolvedURL: URL
    public var title: String?
    public var summary: String?
    public var siteName: String?
    public var imageURL: URL?

    public init(originalURL: URL, resolvedURL: URL, title: String? = nil, summary: String? = nil,
                siteName: String? = nil, imageURL: URL? = nil) {
        self.originalURL = originalURL
        self.resolvedURL = resolvedURL
        self.title = title
        self.summary = summary
        self.siteName = siteName
        self.imageURL = imageURL
    }
}

public enum LinkPreviewURL {
    /// Cache keys omit page fragments while retaining query/path distinctions.
    public static func normalized(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
              !trimmed.contains("\\") else { return nil }
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(), !host.isEmpty, host != ".", host != "..",
              components.user == nil, components.password == nil,
              components.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        components.scheme = scheme
        components.host = host
        components.fragment = nil
        if components.path.isEmpty { components.path = "/" }
        if (scheme == "https" && components.port == 443) || (scheme == "http" && components.port == 80) {
            components.port = nil
        }
        return components.url
    }
}

/// A small head-only HTML tokenizer. It does not execute scripts or extract a
/// page body; comments and raw-text script/style content cannot forge metadata.
public enum LinkPreviewMetadataParser {
    public static func parse(html: String, originalURL: URL, resolvedURL: URL) -> LinkPreviewMetadata {
        var scanner = MetadataHeadScanner(html: html)
        let head = scanner.scan()
        let title = clean(head.metadata["og:title"] ?? head.metadata["twitter:title"] ?? head.title, limit: 320)
        let summary = clean(head.metadata["og:description"] ?? head.metadata["description"]
            ?? head.metadata["twitter:description"], limit: 1_500)
        let site = clean(head.metadata["og:site_name"] ?? head.metadata["application-name"], limit: 160)
        let base = head.baseURL.flatMap { relativeURL($0, base: resolvedURL) } ?? resolvedURL
        let image = ["og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src"]
            .compactMap { head.metadata[$0] }.compactMap { relativeURL($0, base: base) }.first
        return LinkPreviewMetadata(originalURL: originalURL, resolvedURL: resolvedURL,
            title: title, summary: summary, siteName: site, imageURL: image)
    }

    static func clean(_ value: String?, limit: Int) -> String? {
        guard let value else { return nil }
        let decoded = HTMLEntities.decode(value)
        let words = decoded.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        let result = words.joined(separator: " ").filter { !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }
        guard !result.isEmpty else { return nil }
        return String(result.prefix(limit))
    }

    private static func relativeURL(_ raw: String, base: URL) -> URL? {
        let value = HTMLEntities.decode(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let url = URL(string: value, relativeTo: base)?.absoluteURL else { return nil }
        return LinkPreviewURL.normalized(url.absoluteString)
    }
}

private struct MetadataHeadScanner {
    struct Head {
        var metadata: [String: String] = [:]
        var title: String?
        var baseURL: String?
    }
    let bytes: [UInt8]
    var position = 0

    init(html: String) { bytes = Array(html.utf8) }

    mutating func scan() -> Head {
        var head = Head()
        while position < bytes.count {
            guard bytes[position] == 60 else { position += 1; continue }
            if matches("<!--", at: position) {
                position = find("-->", from: position + 4).map { $0 + 3 } ?? bytes.count
                continue
            }
            guard let tag = readTag() else { continue }
            if (tag.name == "head" && tag.closing) || (tag.name == "body" && !tag.closing) { break }
            guard !tag.closing else { continue }
            switch tag.name {
            case "script", "style", "noscript":
                position = findClosing(tag.name, from: position) ?? bytes.count
            case "title":
                if let end = findClosing("title", from: position) {
                    if head.title == nil { head.title = String(decoding: bytes[position..<end], as: UTF8.self) }
                    position = end
                } else { position = bytes.count }
            case "base":
                if head.baseURL == nil { head.baseURL = tag.attributes["href"] }
            case "meta":
                let key = (tag.attributes["property"] ?? tag.attributes["name"])?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if let key, let content = tag.attributes["content"],
                   LinkPreviewMetadataParser.clean(content, limit: 1_500) != nil,
                   head.metadata[key] == nil {
                    head.metadata[key] = content
                }
            default: break
            }
        }
        return head
    }

    private struct Tag { let name: String; let closing: Bool; let attributes: [String: String] }

    private mutating func readTag() -> Tag? {
        position += 1
        let closing = position < bytes.count && bytes[position] == 47
        if closing { position += 1 }
        skipWhitespace()
        let nameStart = position
        while position < bytes.count && isName(bytes[position]) { position += 1 }
        guard position > nameStart else { return nil }
        let name = String(decoding: bytes[nameStart..<position], as: UTF8.self).lowercased()
        var attributes: [String: String] = [:]
        while position < bytes.count {
            skipWhitespace()
            if position >= bytes.count { break }
            if bytes[position] == 62 { position += 1; return Tag(name: name, closing: closing, attributes: attributes) }
            if bytes[position] == 47 { position += 1; continue }
            let keyStart = position
            while position < bytes.count && !isWhitespace(bytes[position]) && ![61, 62, 47].contains(bytes[position]) {
                position += 1
            }
            guard position > keyStart else { position += 1; continue }
            let key = String(decoding: bytes[keyStart..<position], as: UTF8.self).lowercased()
            skipWhitespace()
            guard position < bytes.count, bytes[position] == 61 else { continue }
            position += 1
            skipWhitespace()
            guard position < bytes.count else { break }
            let quote = bytes[position]
            let value: String
            if quote == 34 || quote == 39 {
                position += 1
                let start = position
                while position < bytes.count && bytes[position] != quote { position += 1 }
                value = String(decoding: bytes[start..<position], as: UTF8.self)
                if position < bytes.count { position += 1 }
            } else {
                let start = position
                while position < bytes.count && !isWhitespace(bytes[position]) && bytes[position] != 62 { position += 1 }
                value = String(decoding: bytes[start..<position], as: UTF8.self)
            }
            if attributes[key] == nil { attributes[key] = value }
        }
        return nil
    }

    private mutating func skipWhitespace() {
        while position < bytes.count && isWhitespace(bytes[position]) { position += 1 }
    }
    private func isWhitespace(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
    private func isName(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 45 || byte == 58 }
    private func matches(_ value: String, at offset: Int) -> Bool {
        let candidate = Array(value.utf8)
        guard offset + candidate.count <= bytes.count else { return false }
        return candidate.enumerated().allSatisfy { index, byte in
            let actual = bytes[offset + index]
            return (65...90).contains(actual) ? actual + 32 == byte : actual == byte
        }
    }
    private func find(_ value: String, from offset: Int) -> Int? {
        let candidate = Array(value.utf8)
        guard offset < bytes.count else { return nil }
        return (offset..<bytes.count).first { index in
            guard index + candidate.count <= bytes.count else { return false }
            return candidate.enumerated().allSatisfy { step, byte in
                let actual = bytes[index + step]
                return (65...90).contains(actual) ? actual + 32 == byte : actual == byte
            }
        }
    }
    private func findClosing(_ name: String, from offset: Int) -> Int? {
        let prefix = "</" + name
        var cursor = offset
        while let index = find(prefix, from: cursor) {
            let end = index + prefix.utf8.count
            if end < bytes.count, isWhitespace(bytes[end]) || bytes[end] == 62 || bytes[end] == 47 { return index }
            cursor = end
        }
        return nil
    }
}

private enum HTMLEntities {
    private static let named: [String: String] = [
        "amp": "&", "AMP": "&", "quot": "\"", "QUOT": "\"", "apos": "'", "lt": "<", "LT": "<", "gt": ">", "GT": ">", "nbsp": " ",
        "mdash": "—", "ndash": "–", "hellip": "…", "copy": "©", "reg": "®", "trade": "™",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·",
        "laquo": "«", "raquo": "»", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢",
        "aacute": "á", "Aacute": "Á", "eacute": "é", "Eacute": "É", "iacute": "í", "Iacute": "Í",
        "oacute": "ó", "Oacute": "Ó", "uacute": "ú", "Uacute": "Ú", "agrave": "à", "egrave": "è",
        "auml": "ä", "Auml": "Ä", "ouml": "ö", "Ouml": "Ö", "uuml": "ü", "Uuml": "Ü",
        "szlig": "ß", "ntilde": "ñ", "Ntilde": "Ñ", "ccedil": "ç", "Ccedil": "Ç",
        "times": "×", "divide": "÷", "plusmn": "±", "deg": "°", "larr": "←", "rarr": "→"
    ]

    static func decode(_ value: String) -> String {
        var output = ""
        var index = value.startIndex
        while index < value.endIndex {
            guard value[index] == "&" else { output.append(value[index]); index = value.index(after: index); continue }
            let start = value.index(after: index)
            let maximum = value.index(start, offsetBy: 32, limitedBy: value.endIndex) ?? value.endIndex
            guard let end = value[start..<maximum].firstIndex(of: ";") else {
                output.append("&"); index = start; continue
            }
            let token = String(value[start..<end])
            let decoded: String?
            if token.hasPrefix("#") {
                let hexadecimal = token.hasPrefix("#x") || token.hasPrefix("#X")
                let number = token.dropFirst(hexadecimal ? 2 : 1)
                decoded = UInt32(number, radix: hexadecimal ? 16 : 10).flatMap(UnicodeScalar.init).map(String.init)
            } else { decoded = named[token] }
            if let decoded { output.append(decoded); index = value.index(after: end) }
            else { output.append("&"); index = start }
        }
        return output
    }
}
