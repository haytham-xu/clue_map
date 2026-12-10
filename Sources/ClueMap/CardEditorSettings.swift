import Foundation

enum CardEditorSettings {
    static let maximumHeightKey = "cardEditorMaximumBlockHeight"
    static let defaultMaximumHeight = 400.0
    static let maximumHeightRange = 120.0...2000.0
}

struct CardEditorWindowSettings: Codable, Equatable {
    enum Unit: String, Codable, CaseIterable {
        case points, percent
        var title: String { self == .points ? "Points" : "Percent" }
    }

    struct Dimension: Codable, Equatable {
        var value: Double
        var unit: Unit
        var isValid: Bool {
            value.isFinite && (unit == .percent ? (1...100).contains(value) : (1...10000).contains(value))
        }
        func resolve(relativeTo available: Double, minimum: Double) -> Double {
            max(minimum, unit == .percent ? available * value / 100 : value)
        }
    }

    static let preferenceKey = "devCardEditorWindowSize"
    var width = Dimension(value: 1000, unit: .points)
    var height = Dimension(value: 730, unit: .points)
    var isValid: Bool { width.isValid && height.isValid }

    func size(relativeTo available: CGSize) -> CGSize {
        CGSize(width: width.resolve(relativeTo: available.width, minimum: 720),
            height: height.resolve(relativeTo: available.height, minimum: 500))
    }
}
