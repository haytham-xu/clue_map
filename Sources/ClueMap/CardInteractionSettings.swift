import Foundation

enum CanvasCreationKind: String, CaseIterable, Identifiable {
    case card, filledRoundedRectangle, rectangle, roundedRectangle, ellipse, diamond, text
    static let preferenceKey = "canvasDoubleClickCreationKind"
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .card: "Card"
        case .filledRoundedRectangle: "Filled Rounded Rectangle"
        case .rectangle: "Rectangle"
        case .roundedRectangle: "Rounded Rectangle"
        case .ellipse: "Ellipse"
        case .diamond: "Diamond"
        case .text: "Text"
        }
    }
}

enum CardEditTrigger: String, CaseIterable, Identifiable {
    case singleClick, doubleClick, rightClick
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .singleClick: "Single click"
        case .doubleClick: "Double click"
        case .rightClick: "Right click"
        }
    }
    var canvasHint: String {
        switch self {
        case .singleClick: "Click to edit · Drag to select or move"
        case .doubleClick: "Double-click to edit · Drag to select or move"
        case .rightClick: "Right-click to edit · Drag to select or move"
        }
    }
    func opensInspector(clickCount: Int) -> Bool {
        self == .singleClick || (self == .doubleClick && clickCount >= 2)
    }
    // Retain the original preference key so existing choices apply globally.
    static let preferenceKey = "cardEditTrigger"
}

enum CanvasLayerAction: String, CaseIterable {
    case bringToFront, sendToBack, bringForward, sendBackward
    var displayName: String {
        switch self {
        case .bringToFront: "Bring to Front"
        case .sendToBack: "Send to Back"
        case .bringForward: "Bring Forward"
        case .sendBackward: "Send Backward"
        }
    }
}
