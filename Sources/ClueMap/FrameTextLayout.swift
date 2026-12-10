import AppKit
import ClueMapCore
import SwiftUI

enum FrameTextLayout {
    static func paragraphAlignment(_ value: FrameTextHorizontalAlignment) -> NSTextAlignment {
        switch value { case .left: .left; case .center: .center; case .right: .right }
    }

    static func verticalInset(_ value: FrameTextVerticalAlignment, availableHeight: CGFloat,
                              textHeight: CGFloat, minimum: CGFloat) -> CGFloat {
        switch value {
        case .top: minimum
        case .center: max(minimum, (availableHeight - textHeight) / 2)
        case .bottom: max(minimum, availableHeight - textHeight - minimum)
        }
    }
}

struct FrameTextAlignmentControls: View {
    @ObservedObject private var localization = AppLocalization.shared
    @Binding var horizontal: FrameTextHorizontalAlignment
    @Binding var vertical: FrameTextVerticalAlignment
    var identifierPrefix = "clue-map-text"
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("Text position")).font(.system(size: 12, weight: .medium))
            Picker(L10n.text("Horizontal"), selection: $horizontal) {
                ForEach(FrameTextHorizontalAlignment.allCases, id: \.self) { Text(L10n.text($0.displayName)).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier(identifierPrefix + "-horizontal-alignment")
            Picker(L10n.text("Vertical"), selection: $vertical) {
                ForEach(FrameTextVerticalAlignment.allCases, id: \.self) { Text(L10n.text($0.displayName)).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier(identifierPrefix + "-vertical-alignment")
        }
    }
}
