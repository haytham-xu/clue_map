import Foundation
import AppKit
import ClueMapCore
import SwiftUI

/// Markdown source remains a ContentBlock string. The native renderer groups
/// block structure first, then lets Foundation handle inline formatting/links.
struct MarkdownDocument: Equatable, Sendable {
    struct Block: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case paragraph, heading(Int), list(String, Int), quote, code(String), rule
        }
        let id: Int
        let kind: Kind
        let text: String
    }

    let blocks: [Block]

    init(source: String) {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var output: [Block] = []
        var index = 0
        var paragraph: [String] = []
        var paragraphStart = 0
        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            output.append(Block(id: paragraphStart, kind: .paragraph, text: paragraph.joined(separator: "\n")))
            paragraph.removeAll(keepingCapacity: true)
        }
        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flushParagraph(); index += 1; continue }
            if let fence = Self.fence(in: line) {
                flushParagraph()
                let start = index
                let language = String(line.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                index += 1
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(fence), candidate.dropFirst(fence.count).allSatisfy({ $0 == fence.first! || $0.isWhitespace }) {
                        index += 1; break
                    }
                    body.append(lines[index]); index += 1
                }
                output.append(Block(id: start, kind: .code(language), text: body.joined(separator: "\n")))
                continue
            }
            if let heading = Self.heading(in: line) {
                flushParagraph()
                output.append(Block(id: index, kind: .heading(heading.level), text: heading.text))
            } else if index + 1 < lines.count, let level = Self.underlineHeading(lines[index + 1]) {
                flushParagraph()
                output.append(Block(id: index, kind: .heading(level), text: line)); index += 1
            } else if Self.isRule(line) {
                flushParagraph(); output.append(Block(id: index, kind: .rule, text: ""))
            } else if let list = Self.list(in: raw) {
                flushParagraph(); output.append(Block(id: index, kind: .list(list.marker, list.indent), text: list.text))
            } else if line.hasPrefix(">") {
                flushParagraph()
                let start = index
                var quote: [String] = []
                while index < lines.count {
                    let value = lines[index].trimmingCharacters(in: .whitespaces)
                    guard value.hasPrefix(">") else { break }
                    quote.append(String(value.dropFirst()).trimmingCharacters(in: .whitespaces)); index += 1
                }
                output.append(Block(id: start, kind: .quote, text: quote.joined(separator: "\n")))
                continue
            } else {
                if paragraph.isEmpty { paragraphStart = index }
                paragraph.append(raw)
            }
            index += 1
        }
        flushParagraph()
        blocks = output
    }

    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    private static func fence(in line: String) -> String? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let run = line.prefix { $0 == first }
        return run.count >= 3 ? String(run) : nil
    }

    private static func heading(in line: String) -> (level: Int, text: String)? {
        let prefix = line.prefix { $0 == "#" }
        guard (1...6).contains(prefix.count), line.dropFirst(prefix.count).first?.isWhitespace == true else { return nil }
        let body = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        let suffixCount = body.reversed().prefix { $0 == "#" }.count
        let text = suffixCount > 0 && body.dropLast(suffixCount).last?.isWhitespace == true
            ? body.dropLast(suffixCount).trimmingCharacters(in: .whitespaces) : body
        return (prefix.count, String(text))
    }

    private static func underlineHeading(_ line: String) -> Int? {
        let value = line.trimmingCharacters(in: .whitespaces)
        guard value.count >= 3 else { return nil }
        if value.allSatisfy({ $0 == "=" }) { return 1 }
        if value.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    private static func isRule(_ line: String) -> Bool {
        let value = line.filter { !$0.isWhitespace }
        guard value.count >= 3, let first = value.first, first == "-" || first == "*" || first == "_" else { return false }
        return value.allSatisfy { $0 == first }
    }

    private static func list(in raw: String) -> (marker: String, indent: Int, text: String)? {
        let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 2
        let value = raw.trimmingCharacters(in: .whitespaces)
        let parts = value.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard parts.count == 2 else { return nil }
        let first = String(parts[0])
        let unordered = ["-", "*", "+"].contains(first)
        let ordered = first.last == "." || first.last == ")"
        guard unordered || (ordered && !first.dropLast().isEmpty && first.dropLast().allSatisfy(\.isNumber)) else { return nil }
        var body = String(parts[1])
        var marker = unordered ? "•" : first
        if unordered, body.hasPrefix("[ ] ") || body.hasPrefix("[x] ") || body.hasPrefix("[X] ") {
            marker = body.hasPrefix("[ ] ") ? "☐" : "☑"
            body = String(body.dropFirst(4))
        }
        return (marker, min(8, indent), body)
    }
}

struct MarkdownBlockView: View {
    @ObservedObject private var localization = AppLocalization.shared
    let source: String
    var fontSize: CGFloat = 13
    var scale: CGFloat = 1
    var textStyle: TextStyle? = nil
    var horizontalAlignment: FrameTextHorizontalAlignment = .left

    var body: some View {
        VStack(alignment: stackAlignment, spacing: 10 * scale) {
            ForEach(MarkdownDocument(source: source).blocks) { block in
                blockView(block).accessibilityIdentifier("clue-map-markdown-block-" + String(block.id))
            }
        }.frame(maxWidth: .infinity, alignment: swiftAlignment)
    }

    @ViewBuilder private func blockView(_ block: MarkdownDocument.Block) -> some View {
        switch block.kind {
        case .paragraph:
            inline(block.text)
        case let .heading(level):
            inline(block.text, size: headingSize(level), weight: .semibold)
                .padding(.top, level <= 2 ? 5 * scale : 0)
        case let .list(marker, indent):
            HStack(alignment: .top, spacing: 7 * scale) {
                Text(verbatim: marker).font(TextStyleResolver.swiftUIFont(textStyle, size: fontSize, scale: scale)).frame(minWidth: 15 * scale, alignment: .trailing)
                inline(block.text)
            }.padding(.leading, CGFloat(indent) * 15 * scale)
        case .quote:
            HStack(spacing: 10 * scale) {
                Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 3 * scale)
                inline(block.text).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
        case let .code(language):
            VStack(alignment: .leading, spacing: 6 * scale) {
                if !language.isEmpty {
                    Text(verbatim: language).font(TextStyleResolver.swiftUIFont(textStyle, size: 10, scale: scale,
                        sizeMultiplier: 10 / fontSize)).foregroundStyle(.secondary)
                }
                Text(verbatim: block.text).font(TextStyleResolver.swiftUIFont(codeStyle, size: max(11, fontSize - 1), scale: scale,
                    monospaced: true, sizeMultiplier: max(11, fontSize - 1) / fontSize))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: swiftAlignment)
            }.padding(10 * scale).frame(maxWidth: .infinity, alignment: swiftAlignment)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6 * scale))
        case .rule:
            Divider().padding(.vertical, 4 * scale)
        }
    }

    private func inline(_ value: String, size: CGFloat? = nil, weight: NSFont.Weight = .regular) -> some View {
        Text(MarkdownDocument.inline(value)).font(TextStyleResolver.swiftUIFont(textStyle, size: size ?? fontSize, weight: weight,
            scale: scale, sizeMultiplier: (size ?? fontSize) / fontSize)).lineSpacing(4 * scale)
            .multilineTextAlignment(textAlignment)
            .foregroundStyle(TextStyleResolver.color(textStyle?.color) ?? .primary)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: swiftAlignment)
    }

    private var stackAlignment: HorizontalAlignment {
        switch horizontalAlignment { case .left: .leading; case .center: .center; case .right: .trailing }
    }

    private var swiftAlignment: Alignment {
        switch horizontalAlignment { case .left: .leading; case .center: .center; case .right: .trailing }
    }

    private var textAlignment: TextAlignment {
        switch horizontalAlignment { case .left: .leading; case .center: .center; case .right: .trailing }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level { case 1: fontSize + 9; case 2: fontSize + 6; case 3: fontSize + 3; default: fontSize + 1 }
    }

    private var codeStyle: TextStyle? {
        textStyle
    }
}

/// Code is literal Markdown code content: preserve whitespace and delimiters.
struct CodeBlockView: View {
    let source: String
    var fontSize: CGFloat = 13
    var scale: CGFloat = 1
    var textStyle: TextStyle?
    var colorRanges: [TextColorRange] = []
    var horizontalAlignment: FrameTextHorizontalAlignment = .left
    var body: some View {
        if !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(TextStyleResolver.attributedText(source, ranges: colorRanges, base: textStyle?.color.map {
                NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1)
            } ?? NSColor.labelColor))
                .font(TextStyleResolver.swiftUIFont(textStyle, size: fontSize, scale: scale, monospaced: true))
                .multilineTextAlignment(textAlignment)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: swiftAlignment).padding(8 * scale)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 5 * scale))
        }
    }
    private var swiftAlignment: Alignment {
        switch horizontalAlignment { case .left: .leading; case .center: .center; case .right: .trailing }
    }
    private var textAlignment: TextAlignment {
        switch horizontalAlignment { case .left: .leading; case .center: .center; case .right: .trailing }
    }
}
