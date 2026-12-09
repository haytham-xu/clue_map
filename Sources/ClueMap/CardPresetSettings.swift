import ClueMapCore
import Foundation

struct CardPresetSettings: Codable, Equatable {
    static let preferenceKey = "cardSizePreset"
    static let manualHeight = 180.0
    var width = ClueCard.defaultWidth
    var height: Double? = nil
    var automaticallySizesWidth = true

    var isValid: Bool {
        width.isFinite && ClueCard.widthRange.contains(width)
            && (height.map { $0.isFinite && ClueCard.heightRange.contains($0) } ?? true)
    }
}
