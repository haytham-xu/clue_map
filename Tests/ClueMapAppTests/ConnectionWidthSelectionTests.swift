import Testing
@testable import ClueMap

struct ConnectionWidthSelectionTests {
    @Test func nearbyRecommendationsAttractButOptionKeepsFineValues() {
        for width in ConnectionWidthSelection.recommendations {
            let fraction = ConnectionWidthSelection.fraction(for: width) + 0.01
            #expect(ConnectionWidthSelection.width(at: fraction) == width)
            #expect(abs(ConnectionWidthSelection.width(at: fraction, bypassSnapping: true) - width) > 0.01)
        }
    }
    @Test func logSliderRoundTripsPreciseWidthsAcrossTheWholeRange() {
        for width in [0.5, 0.83, 1.65, 2.37, 4.25, 8.9, 12] {
            let value = ConnectionWidthSelection.width(at: ConnectionWidthSelection.fraction(for: width), bypassSnapping: true)
            #expect(abs(value - width) < 0.000_001)
        }
    }
}
