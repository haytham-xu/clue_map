import Foundation
import ClueMapCore

enum ConnectionWidthSelection {
    static let recommendations: [Double] = [1, 1.5, 2, 3, 4, 6]
    static let snapRadius = 0.022

    static func fraction(for width: Double) -> Double {
        let range = ConnectionAppearance.widthRange
        return log(min(range.upperBound, max(range.lowerBound, width)) / range.lowerBound) / log(range.upperBound / range.lowerBound)
    }

    static func width(at fraction: Double, bypassSnapping: Bool = false) -> Double {
        let value = min(1, max(0, fraction))
        if !bypassSnapping, let nearest = recommendations.min(by: { abs(Self.fraction(for: $0) - value) < abs(Self.fraction(for: $1) - value) }),
           abs(Self.fraction(for: nearest) - value) <= snapRadius { return nearest }
        let range = ConnectionAppearance.widthRange
        return range.lowerBound * pow(range.upperBound / range.lowerBound, value)
    }
}
