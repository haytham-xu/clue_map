import AppKit
import ClueMapCore
import SwiftUI

struct FrameInspector: View {
    @ObservedObject var store: AppStore
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Shape").font(.system(size: 15, weight: .semibold)); Spacer()
                PanelIconButton(symbol: "xmark", label: "Close frame inspector", identifier: "clue-map-frame-close", action: store.closeFrameInspector)
                    .frame(width: 24, height: 24)
            }.padding(18)
            Divider()
            if let frame = store.currentFrame {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        TextField("Frame name", text: binding(\.title, fallback: frame.title))
                            .textFieldStyle(.roundedBorder).accessibilityIdentifier("clue-map-frame-title")
                        Picker("Shape", selection: binding(\.shape, fallback: frame.shape)) {
                            ForEach(FrameShape.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }.accessibilityIdentifier("clue-map-frame-shape")
                        Grid(horizontalSpacing: 12, verticalSpacing: 10) {
                            GridRow { number("X", keyPath: \.position.x, fallback: frame.position.x); number("Y", keyPath: \.position.y, fallback: frame.position.y) }
                            GridRow { number("Width", keyPath: \.width, fallback: frame.width); number("Height", keyPath: \.height, fallback: frame.height) }
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text(frame.shape == .text ? "Text" : "Center text").font(.system(size: 12, weight: .medium))
                            TextEditor(text: binding(\.text, fallback: frame.text))
                                .font(.system(size: 13)).frame(minHeight: 80, maxHeight: 140)
                                .padding(6).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                                .accessibilityIdentifier("clue-map-frame-text")
                        }
                        if frame.shape != .text {
                        Toggle("Fill", isOn: filled).accessibilityIdentifier("clue-map-frame-fill")
                        if frame.fillColor != nil {
                            ColorPicker("Fill color", selection: fillColor, supportsOpacity: false).font(.system(size: 12))
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Fill opacity").font(.system(size: 12, weight: .medium))
                                Slider(value: binding(\.fillOpacity, fallback: frame.fillOpacity), in: 0...1, onEditingChanged: store.setFrameEditingGesture)
                                    .accessibilityLabel("Shape fill opacity")
                            }
                        }
                        HStack { Text("Border width").font(.system(size: 12, weight: .medium)); Spacer()
                            TextField("Width", value: binding(\.appearance.width, fallback: frame.appearance.width), format: .number.precision(.fractionLength(0...2)))
                                .textFieldStyle(.roundedBorder).frame(width: 60).accessibilityLabel("Frame border width")
                        }
                        Slider(value: binding(\.appearance.width, fallback: frame.appearance.width), in: ConnectionAppearance.widthRange, onEditingChanged: store.setFrameEditingGesture)
                            .accessibilityLabel("Frame border thickness")
                        Text("Pattern").font(.system(size: 12, weight: .medium))
                        HStack(spacing: 6) {
                            ForEach(ConnectionPattern.allCases, id: \.self) { pattern in
                                Button { store.updateFrame(frame.id) { $0.appearance.pattern = pattern } } label: {
                                    Path { path in path.move(to: CGPoint(x: 5, y: 14)); path.addLine(to: CGPoint(x: 48, y: 14)) }
                                        .stroke(MapTheme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: pattern.dashLengths.map { CGFloat($0) }))
                                        .frame(width: 53, height: 28)
                                        .background(frame.appearance.pattern == pattern ? MapTheme.accent.opacity(0.12) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 5))
                                }.buttonStyle(.plain).help(pattern.displayName).accessibilityLabel("Frame pattern " + pattern.displayName)
                            }
                        }
                        ColorPicker("Border color", selection: color, supportsOpacity: false).font(.system(size: 12))
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Opacity").font(.system(size: 12, weight: .medium))
                            Slider(value: binding(\.appearance.opacity, fallback: frame.appearance.opacity), in: 0...1, onEditingChanged: store.setFrameEditingGesture).accessibilityLabel("Frame opacity")
                        }
                        }
                        Divider()
                        Menu("Arrange") {
                            ForEach(CanvasLayerAction.allCases, id: \.self) { action in
                                Button(action.displayName) { store.changeLayer(action) }
                            }
                        }.accessibilityIdentifier("clue-map-frame-arrange")
                        Divider()
                        Button(role: .destructive) { store.deleteSelection() } label: { Label("Delete shape", systemImage: "trash") }
                            .buttonStyle(.borderless)
                    }.padding(18)
                }
            }
        }.background(Color(nsColor: .windowBackgroundColor)).accessibilityIdentifier("clue-map-frame-inspector")
            .onDisappear { store.endFrameEdit() }
    }
    private func binding<Value>(_ keyPath: WritableKeyPath<ClueFrame, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { store.currentFrame?[keyPath: keyPath] ?? fallback }, set: { value in
            if let id = store.selectedFrameID { store.updateFrame(id, coalescing: true) { $0[keyPath: keyPath] = value } }
        })
    }
    private func number(_ title: String, keyPath: WritableKeyPath<ClueFrame, Double>, fallback: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            TextField(title, value: binding(keyPath, fallback: fallback), format: .number.precision(.fractionLength(0...2)))
                .textFieldStyle(.roundedBorder).accessibilityLabel("Frame " + title)
        }
    }
    private var color: Binding<Color> {
        Binding(get: {
            let value = store.currentFrame?.appearance.color ?? .accent
            return Color(red: value.red, green: value.green, blue: value.blue)
        }, set: { value in
            guard let id = store.selectedFrameID, let rgb = NSColor(value).usingColorSpace(.deviceRGB) else { return }
            store.updateFrame(id, coalescing: true) { $0.appearance.color = ConnectionColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent) }
        })
    }
    private var filled: Binding<Bool> {
        Binding(get: { store.currentFrame?.fillColor != nil }, set: { filled in
            guard let id = store.selectedFrameID else { return }
            store.updateFrame(id) { $0.fillColor = filled ? .accent : nil }
        })
    }
    private var fillColor: Binding<Color> {
        Binding(get: {
            let value = store.currentFrame?.fillColor ?? .accent
            return Color(red: value.red, green: value.green, blue: value.blue)
        }, set: { value in
            guard let id = store.selectedFrameID, let rgb = NSColor(value).usingColorSpace(.deviceRGB) else { return }
            store.updateFrame(id, coalescing: true) { $0.fillColor = ConnectionColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent) }
        })
    }
}

extension FrameShape {
    var displayName: String {
        switch self {
        case .rectangle: "Rectangle"
        case .roundedRectangle: "Rounded Rectangle"
        case .ellipse: "Ellipse"
        case .diamond: "Diamond"
        case .text: "Text"
        }
    }
}
