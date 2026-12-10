import Foundation

public struct MapPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double = 0, y: Double = 0) {
        self.x = x
        self.y = y
    }
}

/// Captured canvas bounds used by a multi-element resize gesture.
public struct CanvasElementGeometry: Equatable, Sendable {
    public var position: MapPoint
    public var width: Double
    public var height: Double

    public init(position: MapPoint, width: Double, height: Double) {
        self.position = position
        self.width = width
        self.height = height
    }

    public var isValid: Bool {
        position.x.isFinite && position.y.isFinite && width.isFinite && width > 0
            && height.isFinite && height > 0
    }
}

public enum ContentKind: String, Codable, CaseIterable, Sendable {
    case text, markdown, code, link, image, video

    public var displayName: String {
        switch self {
        case .text: "Text"
        case .markdown: "Markdown"
        case .code: "Code"
        case .link: "Link"
        case .image: "Image"
        case .video: "Video"
        }
    }
}

public enum LinkDisplayMode: String, Codable, CaseIterable, Sendable {
    case link, preview
}

public enum TextFontWeight: String, Codable, CaseIterable, Sendable {
    case ultraLight, thin, light, regular, medium, semibold, bold, heavy, black

    public var displayName: String {
        switch self {
        case .ultraLight: "Ultra Light"
        case .thin: "Thin"
        case .light: "Light"
        case .regular: "Regular"
        case .medium: "Medium"
        case .semibold: "Semibold"
        case .bold: "Bold"
        case .heavy: "Heavy"
        case .black: "Black"
        }
    }
}

/// An absent attribute inherits the text role's existing presentation defaults.
public struct TextStyle: Codable, Equatable, Sendable {
    public static let sizeRange: ClosedRange<Double> = 6...144
    public var family: String?
    public var size: Double?
    public var weight: TextFontWeight?
    public var color: ConnectionColor?

    public init(family: String? = nil, size: Double? = nil, weight: TextFontWeight? = nil, color: ConnectionColor? = nil) {
        self.family = family; self.size = size; self.weight = weight; self.color = color
    }

    public var isValid: Bool {
        (family.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? true)
            && (size.map { $0.isFinite && (1...512).contains($0) } ?? true)
            && (color?.isValid ?? true)
    }

    private enum CodingKeys: String, CodingKey { case family, size, weight, color }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        family = try values.decodeIfPresent(String.self, forKey: .family)
        size = try values.decodeIfPresent(Double.self, forKey: .size)
        weight = try values.decodeIfPresent(TextFontWeight.self, forKey: .weight)
        color = try values.decodeIfPresent(ConnectionColor.self, forKey: .color)
        guard isValid else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid text style"))
        }
    }
    public func encode(to encoder: Encoder) throws {
        guard isValid else {
            throw EncodingError.invalidValue(self, .init(codingPath: encoder.codingPath, debugDescription: "Invalid text style"))
        }
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(family, forKey: .family)
        try values.encodeIfPresent(size, forKey: .size)
        try values.encodeIfPresent(weight, forKey: .weight)
        try values.encodeIfPresent(color, forKey: .color)
    }
}

public struct TextColorRange: Codable, Equatable, Sendable {
    public var location: Int
    public var length: Int
    public var color: ConnectionColor

    public init(location: Int, length: Int, color: ConnectionColor) {
        self.location = location; self.length = length; self.color = color
    }

    public var isValid: Bool { location >= 0 && length > 0 && color.isValid }
    public func fits(utf16Length: Int) -> Bool {
        isValid && location <= utf16Length && length <= utf16Length - location
    }

    public static func replacing(_ ranges: [Self], selection: NSRange, with color: ConnectionColor?,
                                 utf16Length: Int) -> [Self] {
        guard selection.location != NSNotFound, selection.location >= 0, selection.length > 0,
              selection.location <= utf16Length, selection.length <= utf16Length - selection.location else { return ranges }
        let selectionEnd = selection.location + selection.length
        var result: [Self] = []
        for range in ranges where range.fits(utf16Length: utf16Length) {
            let end = range.location + range.length
            if end <= selection.location || range.location >= selectionEnd { result.append(range); continue }
            if range.location < selection.location {
                result.append(Self(location: range.location, length: selection.location - range.location, color: range.color))
            }
            if end > selectionEnd {
                result.append(Self(location: selectionEnd, length: end - selectionEnd, color: range.color))
            }
        }
        if let color { result.append(Self(location: selection.location, length: selection.length, color: color)) }
        result.sort { $0.location < $1.location }
        var merged: [Self] = []
        for range in result {
            if let last = merged.last, last.location + last.length == range.location, last.color == range.color {
                merged[merged.count - 1].length += range.length
            } else { merged.append(range) }
        }
        return merged
    }
}

public struct ContentBlock: Identifiable, Codable, Equatable, Sendable {
    public static let heightRange: ClosedRange<Double> = 24...10_000

    public var id: UUID
    public var kind: ContentKind
    public var text: String
    public var url: String
    public var assetID: String?
    public var linkDisplayMode: LinkDisplayMode
    public var textStyle: TextStyle?
    public var textColorRanges: [TextColorRange]
    public var textHorizontalAlignment: FrameTextHorizontalAlignment
    public var textVerticalAlignment: FrameTextVerticalAlignment
    public var height: Double?

    public init(
        id: UUID = UUID(), kind: ContentKind, text: String = "",
        url: String = "", assetID: String? = nil, linkDisplayMode: LinkDisplayMode = .link,
        textStyle: TextStyle? = nil, textColorRanges: [TextColorRange] = [],
        textHorizontalAlignment: FrameTextHorizontalAlignment = .left,
        textVerticalAlignment: FrameTextVerticalAlignment = .top, height: Double? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.url = url
        self.assetID = assetID
        self.linkDisplayMode = linkDisplayMode
        self.textStyle = textStyle
        self.textColorRanges = textColorRanges
        self.textHorizontalAlignment = textHorizontalAlignment
        self.textVerticalAlignment = textVerticalAlignment
        self.height = height
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, text, url, assetID, linkDisplayMode, textStyle, textColorRanges
        case textHorizontalAlignment, textVerticalAlignment, height
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(ContentKind.self, forKey: .kind)
        text = try values.decode(String.self, forKey: .text)
        url = try values.decode(String.self, forKey: .url)
        assetID = try values.decodeIfPresent(String.self, forKey: .assetID)
        linkDisplayMode = try values.decodeIfPresent(LinkDisplayMode.self, forKey: .linkDisplayMode) ?? .link
        textStyle = try values.decodeIfPresent(TextStyle.self, forKey: .textStyle)
        textColorRanges = try values.decodeIfPresent([TextColorRange].self, forKey: .textColorRanges) ?? []
        textHorizontalAlignment = try values.decodeIfPresent(FrameTextHorizontalAlignment.self, forKey: .textHorizontalAlignment) ?? .left
        textVerticalAlignment = try values.decodeIfPresent(FrameTextVerticalAlignment.self, forKey: .textVerticalAlignment) ?? .top
        height = try values.decodeIfPresent(Double.self, forKey: .height)
        guard isValid else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid content block presentation"))
        }
    }

    public var isValid: Bool {
        (textStyle?.isValid ?? true) && ClueCard.validColorRanges(textColorRanges, for: text)
            && (height.map { $0.isFinite && Self.heightRange.contains($0) } ?? true)
    }
}

public struct ClueCard: Identifiable, Codable, Equatable, Sendable {
    public static let defaultWidth: Double = 320
    public static let widthRange: ClosedRange<Double> = Double.leastNormalMagnitude...1200
    // Natural full-content shells can exceed the former manual-size limit.
    // Linked Cards must be able to persist that exact rendered height.
    public static let heightRange: ClosedRange<Double> = 44...1_000_000

    public var id: UUID
    public var header: String
    public var content: [ContentBlock]
    public var details: [ContentBlock]
    public var position: MapPoint
    public var isDetailsExpanded: Bool
    public var width: Double
    /// Nil preserves natural content sizing; a drag sets an explicit shell size.
    public var height: Double?
    /// Source notes are edited separately and never appear on the canvas shell.
    public var references: String
    /// Only explicitly marked Cards participate in the Notes collection.
    public var isNote: Bool
    /// New Cards may grow to a readable width; explicit resizing opts out.
    public var automaticallySizesWidth: Bool
    public var headerTextStyle: TextStyle?
    public var referencesTextStyle: TextStyle?

    public init(
        id: UUID = UUID(), header: String, content: [ContentBlock] = [],
        details: [ContentBlock] = [], position: MapPoint = MapPoint(),
        isDetailsExpanded: Bool = false, width: Double = ClueCard.defaultWidth,
        height: Double? = nil, references: String = "", isNote: Bool = false,
        automaticallySizesWidth: Bool = true, headerTextStyle: TextStyle? = nil,
        referencesTextStyle: TextStyle? = nil
    ) {
        self.id = id
        self.header = header
        self.content = content
        self.details = details
        self.position = position
        self.isDetailsExpanded = isDetailsExpanded
        self.width = width
        self.height = height
        self.references = references
        self.isNote = isNote
        self.automaticallySizesWidth = automaticallySizesWidth
        self.headerTextStyle = headerTextStyle
        self.referencesTextStyle = referencesTextStyle
    }

    private enum CodingKeys: String, CodingKey {
        case id, header, content, details, position, isDetailsExpanded, width, height, references, isNote, automaticallySizesWidth
        case headerTextStyle, referencesTextStyle
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        header = try values.decode(String.self, forKey: .header)
        content = try values.decode([ContentBlock].self, forKey: .content)
        details = try values.decode([ContentBlock].self, forKey: .details)
        position = try values.decode(MapPoint.self, forKey: .position)
        isDetailsExpanded = try values.decode(Bool.self, forKey: .isDetailsExpanded)
        width = try values.decode(Double.self, forKey: .width)
        height = try values.decodeIfPresent(Double.self, forKey: .height)
        references = try values.decodeIfPresent(String.self, forKey: .references) ?? ""
        isNote = try values.decodeIfPresent(Bool.self, forKey: .isNote) ?? false
        // Existing widths stay exactly as saved until the user opts into growth.
        automaticallySizesWidth = try values.decodeIfPresent(Bool.self, forKey: .automaticallySizesWidth) ?? false
        headerTextStyle = try values.decodeIfPresent(TextStyle.self, forKey: .headerTextStyle)
        referencesTextStyle = try values.decodeIfPresent(TextStyle.self, forKey: .referencesTextStyle)
    }

    public var hasValidTextStyles: Bool {
        (headerTextStyle?.isValid ?? true) && (referencesTextStyle?.isValid ?? true)
            && (content + details).allSatisfy {
                $0.isValid
            }
    }

    public static func validColorRanges(_ ranges: [TextColorRange], for text: String) -> Bool {
        var end = 0
        for range in ranges.sorted(by: { $0.location < $1.location }) {
            guard range.fits(utf16Length: text.utf16.count), range.location >= end else { return false }
            end = range.location + range.length
        }
        return true
    }
}

/// Fields explicitly changed by an editor. This patch state is never persisted
/// on a Card and prevents a closing draft from replacing newer canvas geometry.
public enum CardGeometryField: String, Hashable, Sendable {
    case width, height, x, y
}

public enum ConnectionStyle: String, Codable, CaseIterable, Sendable {
    case straight, curve, polyline
}

/// Endpoint behavior is independent of the visible shape of an anchored line.
public enum ConnectionType: String, Codable, CaseIterable, Sendable {
    case free, anchored
}

public struct ConnectionColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public static let accent = ConnectionColor(red: 0.72, green: 0.31, blue: 0.29)

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public var isValid: Bool {
        [red, green, blue].allSatisfy { $0.isFinite && (0...1).contains($0) }
    }
}

/// Patterns supported directly by native stroked paths. Rounded caps render
/// the short segments in the dotted pattern as circular dots.
public enum ConnectionPattern: String, Codable, CaseIterable, Sendable {
    case solid, dashed, longDashed, dotted

    public var dashLengths: [Double] {
        switch self {
        case .solid: []
        case .dashed: [4, 5]
        case .longDashed: [12, 6]
        case .dotted: [0.01, 5]
        }
    }
}

public enum ConnectionMarker: String, Codable, CaseIterable, Sendable {
    case none, arrow, dot, diamond
}

public struct ConnectionAppearance: Codable, Equatable, Sendable {
    public var width: Double
    public var color: ConnectionColor
    public var opacity: Double
    public var pattern: ConnectionPattern
    public var startMarker: ConnectionMarker
    public var endMarker: ConnectionMarker

    public static let widthRange: ClosedRange<Double> = 0.5...12
    public static let standard = ConnectionAppearance()
    public static let freeDefault = ConnectionAppearance(opacity: 0.30, pattern: .dashed)

    public init(
        width: Double = 1.65, color: ConnectionColor = .accent,
        opacity: Double = 0.67, pattern: ConnectionPattern = .solid,
        startMarker: ConnectionMarker = .none, endMarker: ConnectionMarker = .none
    ) {
        self.width = width
        self.color = color
        self.opacity = opacity
        self.pattern = pattern
        self.startMarker = startMarker
        self.endMarker = endMarker
    }

    private enum CodingKeys: String, CodingKey { case width, color, opacity, pattern, startMarker, endMarker }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        width = try values.decode(Double.self, forKey: .width)
        color = try values.decode(ConnectionColor.self, forKey: .color)
        opacity = try values.decode(Double.self, forKey: .opacity)
        pattern = try values.decode(ConnectionPattern.self, forKey: .pattern)
        startMarker = try values.decodeIfPresent(ConnectionMarker.self, forKey: .startMarker) ?? .none
        endMarker = try values.decodeIfPresent(ConnectionMarker.self, forKey: .endMarker) ?? .none
    }

    public var isValid: Bool {
        width.isFinite && Self.widthRange.contains(width)
            && opacity.isFinite && (0...1).contains(opacity) && color.isValid
    }

    /// Keep rounded dash caps from merging when the user increases thickness.
    public var dashLengths: [Double] {
        let scale = max(1, width / Self.standard.width)
        return pattern.dashLengths.map { $0 * scale }
    }
}

public enum FrameShape: String, Codable, CaseIterable, Sendable {
    case rectangle, roundedRectangle, ellipse, diamond, text

    public var displayName: String {
        switch self {
        case .rectangle: "Rectangle"
        case .roundedRectangle: "Rounded rectangle"
        case .ellipse: "Ellipse"
        case .diamond: "Diamond"
        case .text: "Text"
        }
    }
}

public enum FrameTitlePosition: String, Codable, CaseIterable, Sendable {
    case topLeft, topCenter, topRight, bottomLeft, bottomCenter, bottomRight

    public var displayName: String {
        switch self {
        case .topLeft: "Top left"
        case .topCenter: "Top center"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomCenter: "Bottom center"
        case .bottomRight: "Bottom right"
        }
    }
}

public enum FrameTitlePlacement: String, Codable, CaseIterable, Sendable {
    case inside, outside

    public var displayName: String {
        switch self { case .inside: "Inside"; case .outside: "Outside" }
    }
}

/// A connectable classification shape, optionally filled or text-only.
public enum FrameTextHorizontalAlignment: String, Codable, CaseIterable, Sendable {
    case left, center, right
    public var displayName: String {
        switch self { case .left: "Left"; case .center: "Center"; case .right: "Right" }
    }
}

public enum FrameTextVerticalAlignment: String, Codable, CaseIterable, Sendable {
    case top, center, bottom
    public var displayName: String {
        switch self { case .top: "Top"; case .center: "Center"; case .bottom: "Bottom" }
    }
}

public struct ClueFrame: Identifiable, Codable, Equatable, Sendable {
    public static let defaultWidth: Double = 640
    public static let defaultHeight: Double = 400
    public static let defaultAppearance = ConnectionAppearance(width: 1.5, opacity: 0.65, pattern: .dashed)

    public var id: UUID
    public var title: String
    public var position: MapPoint
    public var width: Double
    public var height: Double
    public var appearance: ConnectionAppearance
    public var shape: FrameShape
    public var text: String
    public var fillColor: ConnectionColor?
    public var fillOpacity: Double
    public var cornerRadius: Double
    public var titlePosition: FrameTitlePosition
    public var titlePlacement: FrameTitlePlacement
    public var titleTextStyle: TextStyle?
    public var textStyle: TextStyle?
    public var textColorRanges: [TextColorRange]
    public var textHorizontalAlignment: FrameTextHorizontalAlignment
    public var textVerticalAlignment: FrameTextVerticalAlignment

    public init(id: UUID = UUID(), title: String = "", position: MapPoint = MapPoint(),
                width: Double = ClueFrame.defaultWidth, height: Double = ClueFrame.defaultHeight,
                appearance: ConnectionAppearance = ClueFrame.defaultAppearance,
                shape: FrameShape = .rectangle, text: String = "",
                fillColor: ConnectionColor? = nil, fillOpacity: Double = 0.15,
                titlePosition: FrameTitlePosition = .topLeft, titlePlacement: FrameTitlePlacement = .outside,
                titleTextStyle: TextStyle? = nil, textStyle: TextStyle? = nil, cornerRadius: Double = 18,
                textColorRanges: [TextColorRange] = [],
                textHorizontalAlignment: FrameTextHorizontalAlignment = .center,
                textVerticalAlignment: FrameTextVerticalAlignment = .center) {
        self.id = id
        self.title = title
        self.position = position
        self.width = width
        self.height = height
        self.appearance = appearance
        self.shape = shape
        self.text = text
        self.fillColor = fillColor
        self.fillOpacity = fillOpacity
        self.cornerRadius = cornerRadius
        self.titlePosition = titlePosition
        self.titlePlacement = titlePlacement
        self.titleTextStyle = titleTextStyle
        self.textStyle = textStyle
        self.textColorRanges = textColorRanges
        self.textHorizontalAlignment = textHorizontalAlignment
        self.textVerticalAlignment = textVerticalAlignment
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, position, width, height, appearance, shape, text, fillColor, fillOpacity, titlePosition, titlePlacement
        case titleTextStyle, textStyle
        case textColorRanges
        case textHorizontalAlignment, textVerticalAlignment
        case cornerRadius
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        position = try values.decode(MapPoint.self, forKey: .position)
        width = try values.decode(Double.self, forKey: .width)
        height = try values.decode(Double.self, forKey: .height)
        appearance = try values.decode(ConnectionAppearance.self, forKey: .appearance)
        shape = try values.decodeIfPresent(FrameShape.self, forKey: .shape) ?? .rectangle
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        fillColor = try values.decodeIfPresent(ConnectionColor.self, forKey: .fillColor)
        fillOpacity = try values.decodeIfPresent(Double.self, forKey: .fillOpacity) ?? 0.15
        cornerRadius = try values.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 18
        titlePosition = try values.decodeIfPresent(FrameTitlePosition.self, forKey: .titlePosition) ?? .topLeft
        titlePlacement = try values.decodeIfPresent(FrameTitlePlacement.self, forKey: .titlePlacement) ?? .outside
        titleTextStyle = try values.decodeIfPresent(TextStyle.self, forKey: .titleTextStyle)
        textStyle = try values.decodeIfPresent(TextStyle.self, forKey: .textStyle)
        textColorRanges = try values.decodeIfPresent([TextColorRange].self, forKey: .textColorRanges) ?? []
        guard ClueCard.validColorRanges(textColorRanges, for: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid Frame text color ranges"))
        }
        textHorizontalAlignment = try values.decodeIfPresent(FrameTextHorizontalAlignment.self, forKey: .textHorizontalAlignment) ?? .center
        textVerticalAlignment = try values.decodeIfPresent(FrameTextVerticalAlignment.self, forKey: .textVerticalAlignment) ?? .center
    }

    public var isValid: Bool {
        position.x.isFinite && position.y.isFinite && width.isFinite && width > 0
            && height.isFinite && height > 0 && appearance.isValid
            && (fillColor?.isValid ?? true) && fillOpacity.isFinite && (0...1).contains(fillOpacity)
            && cornerRadius.isFinite && cornerRadius >= 0
            && (titleTextStyle?.isValid ?? true) && (textStyle?.isValid ?? true)
            && ClueCard.validColorRanges(textColorRanges, for: text)
    }
}

/// Flat membership keeps dragging and Undo over existing elements unambiguous.
public struct ClueGroup: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var memberIDs: [UUID]

    public init(id: UUID = UUID(), memberIDs: [UUID]) {
        self.id = id
        self.memberIDs = memberIDs
    }
}

/// The four user-selectable, fixed midpoint anchors on a container's base shell.
public enum ConnectionPort: String, Codable, CaseIterable, Sendable {
    case top, right, bottom, left
}

public struct Connection: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var a: UUID
    public var b: UUID
    public var style: ConnectionStyle
    public var type: ConnectionType
    public var aPort: ConnectionPort?
    public var bPort: ConnectionPort?
    public var appearance: ConnectionAppearance
    public var waypoints: [MapPoint]
    public var freeWaypoints: [MapPoint]

    public init(
        id: UUID = UUID(), a: UUID, b: UUID, style: ConnectionStyle = .polyline,
        aPort: ConnectionPort? = nil, bPort: ConnectionPort? = nil,
        appearance: ConnectionAppearance? = nil, type: ConnectionType? = nil,
        waypoints: [MapPoint] = [], freeWaypoints: [MapPoint] = []
    ) {
        self.id = id
        self.a = a
        self.b = b
        self.style = style
        let routingType = type ?? (aPort != nil && bPort != nil ? .anchored : .free)
        self.type = routingType
        self.aPort = routingType == .anchored ? aPort ?? .right : aPort
        self.bPort = routingType == .anchored ? bPort ?? .left : bPort
        self.appearance = appearance ?? (routingType == .free ? .freeDefault : .standard)
        self.waypoints = waypoints
        self.freeWaypoints = freeWaypoints
    }

    public var hasBoundPorts: Bool { aPort != nil && bPort != nil }

    private enum CodingKeys: String, CodingKey { case id, a, b, style, type, aPort, bPort, appearance, waypoints, freeWaypoints }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        a = try container.decode(UUID.self, forKey: .a)
        b = try container.decode(UUID.self, forKey: .b)
        let rawStyle = try container.decodeIfPresent(String.self, forKey: .style) ?? ConnectionStyle.polyline.rawValue
        if rawStyle == "free" {
            style = .straight
        } else if let decodedStyle = ConnectionStyle(rawValue: rawStyle) {
            style = decodedStyle
        } else {
            throw DecodingError.dataCorruptedError(forKey: .style, in: container, debugDescription: "Unknown connection shape")
        }
        aPort = try container.decodeIfPresent(ConnectionPort.self, forKey: .aPort)
        bPort = try container.decodeIfPresent(ConnectionPort.self, forKey: .bPort)
        type = try container.decodeIfPresent(ConnectionType.self, forKey: .type)
            ?? (rawStyle == "free" || aPort == nil || bPort == nil ? .free : .anchored)
        if type == .anchored {
            aPort = aPort ?? .right
            bPort = bPort ?? .left
        }
        appearance = try container.decodeIfPresent(ConnectionAppearance.self, forKey: .appearance)
            ?? (type == .free ? .freeDefault : .standard)
        waypoints = try container.decodeIfPresent([MapPoint].self, forKey: .waypoints) ?? []
        freeWaypoints = try container.decodeIfPresent([MapPoint].self, forKey: .freeWaypoints) ?? []
    }

    public func connects(_ first: UUID, _ second: UUID) -> Bool {
        (a == first && b == second) || (a == second && b == first)
    }
}

public struct CanvasViewport: Codable, Equatable, Sendable {
    public var origin: MapPoint
    public var magnification: Double
    /// Schema 1 recorded the top-left scroll position. New cameras record the
    /// world point at the centre of the view; old values are converted after layout.
    public var isCentered: Bool

    public init(origin: MapPoint = MapPoint(), magnification: Double = 1, isCentered: Bool = true) {
        self.origin = origin
        self.magnification = magnification
        self.isCentered = isCentered
    }

    private enum CodingKeys: String, CodingKey { case origin, magnification, isCentered }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        origin = try container.decode(MapPoint.self, forKey: .origin)
        magnification = try container.decode(Double.self, forKey: .magnification)
        isCentered = try container.decodeIfPresent(Bool.self, forKey: .isCentered) ?? false
    }
}

public struct ClueBoard: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var cards: [ClueCard]
    public var connections: [Connection]
    public var viewport: CanvasViewport
    public var references: String
    public var referencesTextStyle: TextStyle?
    public var frames: [ClueFrame]
    public var groups: [ClueGroup]
    /// Back-to-front element IDs, independent of the Cards' stored Notes order.
    public var layerOrder: [UUID]

    public init(
        id: UUID = UUID(), name: String, cards: [ClueCard] = [],
        connections: [Connection] = [], viewport: CanvasViewport = CanvasViewport(),
        references: String = "", frames: [ClueFrame] = [],
        groups: [ClueGroup] = [], layerOrder: [UUID] = [], referencesTextStyle: TextStyle? = nil
    ) {
        self.id = id
        self.name = name
        self.cards = cards
        self.connections = connections
        self.viewport = viewport
        self.references = references
        self.referencesTextStyle = referencesTextStyle
        self.frames = frames
        self.groups = groups
        self.layerOrder = layerOrder
    }

    private enum CodingKeys: String, CodingKey { case id, name, cards, connections, viewport, references, frames, groups, layerOrder, referencesTextStyle }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        cards = try values.decode([ClueCard].self, forKey: .cards)
        connections = try values.decode([Connection].self, forKey: .connections)
        viewport = try values.decode(CanvasViewport.self, forKey: .viewport)
        references = try values.decodeIfPresent(String.self, forKey: .references) ?? ""
        referencesTextStyle = try values.decodeIfPresent(TextStyle.self, forKey: .referencesTextStyle)
        frames = try values.decodeIfPresent([ClueFrame].self, forKey: .frames) ?? []
        groups = try values.decodeIfPresent([ClueGroup].self, forKey: .groups) ?? []
        layerOrder = try values.decodeIfPresent([UUID].self, forKey: .layerOrder)
            ?? frames.map(\.id) + cards.map(\.id)
    }

    /// Includes new elements without allowing stale or duplicate IDs to render.
    public var orderedElementIDs: [UUID] {
        let fallback = frames.map(\.id) + cards.map(\.id)
        let available = Set(fallback)
        var included = Set<UUID>()
        return (layerOrder + fallback).filter { available.contains($0) && included.insert($0).inserted }
    }

    public func expandedSelection(_ ids: Set<UUID>) -> Set<UUID> {
        let available = Set(cards.map(\.id) + frames.map(\.id))
        var selection = ids.intersection(available)
        for group in groups where !selection.isDisjoint(with: group.memberIDs) {
            selection.formUnion(group.memberIDs.filter { available.contains($0) })
        }
        return selection
    }
}

public enum WorkspaceMode: String, Codable, CaseIterable, Sendable {
    case whiteboard, notes

    public var displayName: String {
        switch self { case .whiteboard: "Canvas"; case .notes: "Notes" }
    }
}

public struct WorkspaceDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 19

    public var schemaVersion: Int
    public var selectedBoardID: UUID?
    public var boards: [ClueBoard]
    public var mode: WorkspaceMode

    public init(
        schemaVersion: Int = WorkspaceDocument.currentSchemaVersion,
        selectedBoardID: UUID? = nil, boards: [ClueBoard] = [], mode: WorkspaceMode = .whiteboard
    ) {
        self.schemaVersion = schemaVersion
        self.selectedBoardID = selectedBoardID
        self.boards = boards
        self.mode = mode
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, selectedBoardID, boards, mode }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        selectedBoardID = try values.decodeIfPresent(UUID.self, forKey: .selectedBoardID)
        boards = try values.decode([ClueBoard].self, forKey: .boards)
        mode = try values.decodeIfPresent(WorkspaceMode.self, forKey: .mode) ?? .whiteboard
    }
}
