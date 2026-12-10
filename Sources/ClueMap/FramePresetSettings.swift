import ClueMapCore
import Foundation

struct FramePresetSettings: Codable, Equatable {
    static let preferenceKey = "filledFramePreset"
    var width: Double = 140
    var height: Double = 64
    var appearance = ConnectionAppearance(width: 1.5,
        color: ConnectionColor(red: 0.333, green: 0.333, blue: 0.333),
        opacity: 1, pattern: .solid)
    var filled = true
    var fillColor = ConnectionColor(red: 1, green: 1, blue: 1)
    var fillOpacity: Double = 1
    var cornerRadius: Double = 10

    init() {}

    private enum CodingKeys: String, CodingKey {
        case width, height, appearance, filled, fillColor, fillOpacity, cornerRadius
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        width = try values.decode(Double.self, forKey: .width)
        height = try values.decode(Double.self, forKey: .height)
        appearance = try values.decode(ConnectionAppearance.self, forKey: .appearance)
        filled = try values.decode(Bool.self, forKey: .filled)
        fillColor = try values.decode(ConnectionColor.self, forKey: .fillColor)
        fillOpacity = try values.decode(Double.self, forKey: .fillOpacity)
        cornerRadius = try values.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 18
    }

    var isValid: Bool {
        width.isFinite && width > 0 && height.isFinite && height > 0
            && appearance.isValid && fillColor.isValid
            && fillOpacity.isFinite && (0...1).contains(fillOpacity)
            && cornerRadius.isFinite && cornerRadius >= 0
    }
}
