import AppKit
import ClueMapCore
import SwiftUI

struct FrameToolbar: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    enum Item: CaseIterable {
        case filledRoundedRectangle, roundedRectangle, ellipse, text
        var shape: FrameShape {
            switch self {
            case .filledRoundedRectangle, .roundedRectangle: .roundedRectangle
            case .ellipse: .ellipse
            case .text: .text
            }
        }
        var identifier: String {
            self == .filledRoundedRectangle ? "clue-map-shape-filledRoundedRectangle" : "clue-map-shape-" + shape.rawValue
        }
        var displayName: String { self == .filledRoundedRectangle ? "Filled rounded rectangle" : shape.displayName }
        var image: NSImage {
            if self == .filledRoundedRectangle {
                let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
                    NSColor.labelColor.setFill()
                    NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 3), xRadius: 3, yRadius: 3).fill()
                    return true
                }
                image.isTemplate = true
                return image
            }
            return shape.toolbarImage
        }
    }
    let compact: Bool
    let create: (Item) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(create: create) }
    func makeNSView(context: Context) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .equalSpacing
        stack.identifier = NSUserInterfaceItemIdentifier("clue-map-shape-toolbar")
        stack.setAccessibilityIdentifier("clue-map-shape-toolbar")
        for (index, item) in Item.allCases.enumerated() {
            let button = NSButton(image: item.image, target: context.coordinator, action: #selector(Coordinator.choose(_:)))
            button.title = ""
            button.tag = index
            button.bezelStyle = .texturedRounded
            button.showsBorderOnlyWhileMouseInside = true
            button.imagePosition = .imageOnly
            button.contentTintColor = .labelColor
            button.toolTip = item.displayName
            button.identifier = NSUserInterfaceItemIdentifier(item.identifier)
            button.setAccessibilityIdentifier(item.identifier)
            button.setAccessibilityLabel("Add " + item.displayName)
            stack.addArrangedSubview(button)
            context.coordinator.buttons.append(button)
            let width = button.widthAnchor.constraint(equalToConstant: 28)
            let height = button.heightAnchor.constraint(equalToConstant: 28)
            NSLayoutConstraint.activate([width, height])
            context.coordinator.sizes.append(contentsOf: [width, height])
        }
        updateNSView(stack, context: context)
        return stack
    }
    func updateNSView(_ stack: NSStackView, context: Context) {
        context.coordinator.create = create
        stack.spacing = compact ? 2 : 6
        for size in context.coordinator.sizes { size.constant = compact ? 24 : 28 }
        for (button, item) in zip(context.coordinator.buttons, Item.allCases) {
            button.toolTip = L10n.text(item.displayName)
            button.setAccessibilityLabel(L10n.format("Add %@", L10n.text(item.displayName)))
        }
    }
    @MainActor final class Coordinator: NSObject {
        var create: (Item) -> Void
        var buttons: [NSButton] = []
        var sizes: [NSLayoutConstraint] = []
        init(create: @escaping (Item) -> Void) { self.create = create }
        @objc func choose(_ button: NSButton) {
            guard Item.allCases.indices.contains(button.tag) else { return }
            create(Item.allCases[button.tag])
        }
    }
}

extension FrameShape {
    var toolbarImage: NSImage {
        if self == .text {
            return NSImage(systemSymbolName: "textformat", accessibilityDescription: displayName) ?? NSImage()
        }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            let rectangle = bounds.insetBy(dx: 2, dy: 3)
            let path: NSBezierPath
            switch self {
            case .rectangle: path = NSBezierPath(rect: rectangle)
            case .roundedRectangle: path = NSBezierPath(roundedRect: rectangle, xRadius: 3, yRadius: 3)
            case .ellipse: path = NSBezierPath(ovalIn: rectangle)
            case .diamond:
                path = NSBezierPath()
                path.move(to: NSPoint(x: bounds.midX, y: bounds.maxY - 1))
                path.line(to: NSPoint(x: bounds.maxX - 1, y: bounds.midY))
                path.line(to: NSPoint(x: bounds.midX, y: bounds.minY + 1))
                path.line(to: NSPoint(x: bounds.minX + 1, y: bounds.midY))
                path.close()
            case .text: return true
            }
            NSColor.labelColor.setStroke()
            path.lineWidth = 1.4
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
