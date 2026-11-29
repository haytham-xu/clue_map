import AppKit
import ClueMapCore
import SwiftUI

struct FrameToolbar: NSViewRepresentable {
    let compact: Bool
    let create: (FrameShape) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(create: create) }
    func makeNSView(context: Context) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .equalSpacing
        stack.identifier = NSUserInterfaceItemIdentifier("clue-map-shape-toolbar")
        stack.setAccessibilityIdentifier("clue-map-shape-toolbar")
        for (index, shape) in FrameShape.allCases.enumerated() {
            let button = NSButton(image: shape.toolbarImage, target: context.coordinator, action: #selector(Coordinator.choose(_:)))
            button.title = ""
            button.tag = index
            button.bezelStyle = .texturedRounded
            button.showsBorderOnlyWhileMouseInside = true
            button.imagePosition = .imageOnly
            button.contentTintColor = .labelColor
            button.toolTip = shape.displayName
            button.identifier = NSUserInterfaceItemIdentifier("clue-map-shape-" + shape.rawValue)
            button.setAccessibilityIdentifier("clue-map-shape-" + shape.rawValue)
            button.setAccessibilityLabel("Add " + shape.displayName)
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
    }
    @MainActor final class Coordinator: NSObject {
        var create: (FrameShape) -> Void
        var buttons: [NSButton] = []
        var sizes: [NSLayoutConstraint] = []
        init(create: @escaping (FrameShape) -> Void) { self.create = create }
        @objc func choose(_ button: NSButton) {
            guard FrameShape.allCases.indices.contains(button.tag) else { return }
            create(FrameShape.allCases[button.tag])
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
