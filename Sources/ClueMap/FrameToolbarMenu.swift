import AppKit
import ClueMapCore
import SwiftUI

struct FrameToolbarMenu: NSViewRepresentable {
    let compact: Bool
    let create: (FrameShape) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(create: create) }
    func makeNSView(context: Context) -> NSButton {
        let image = NSImage(systemSymbolName: "square.on.circle", accessibilityDescription: "Frame") ?? NSImage()
        let button = NSButton(title: "Frame", image: image, target: context.coordinator, action: #selector(Coordinator.openMenu(_:)))
        button.isBordered = false
        button.contentTintColor = MapTheme.accentNS
        let menu = NSMenu()
        for shape in FrameShape.allCases {
            let item = NSMenuItem(title: shape.displayName, action: #selector(Coordinator.choose(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: shape.toolbarSymbol, accessibilityDescription: shape.displayName)
            item.representedObject = shape.rawValue
            item.target = context.coordinator; menu.addItem(item)
        }
        button.menu = menu
        updateNSView(button, context: context)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.create = create
        button.title = compact ? "" : "Frame"
        button.imagePosition = compact ? .imageOnly : .imageLeading
        button.identifier = NSUserInterfaceItemIdentifier("clue-map-shape-menu")
        button.setAccessibilityIdentifier("clue-map-shape-menu")
        button.setAccessibilityLabel("Frame")
        button.toolTip = "Add a frame, shape or text"
    }
    @MainActor final class Coordinator: NSObject {
        var create: (FrameShape) -> Void
        init(create: @escaping (FrameShape) -> Void) { self.create = create }
        @objc func openMenu(_ button: NSButton) { button.menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button) }
        @objc func choose(_ item: NSMenuItem) {
            guard let value = item.representedObject as? String, let shape = FrameShape(rawValue: value) else { return }
            create(shape)
        }
    }
}

extension FrameShape {
    var toolbarSymbol: String {
        switch self {
        case .rectangle: "rectangle"
        case .roundedRectangle: "capsule"
        case .ellipse: "oval"
        case .diamond: "diamond"
        case .text: "textformat"
        }
    }
}
