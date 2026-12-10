import AppKit
import ClueMapCore
import SwiftUI

struct FrameInspector: View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store: AppStore
    @State private var selectedTextRange = NSRange(location: 0, length: 0)
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.text("Shape")).font(.system(size: 15, weight: .semibold)); Spacer()
                if !store.isInspectorPinned {
                    PanelIconButton(symbol: "xmark", label: L10n.text("Close frame inspector"), identifier: "clue-map-frame-close", action: store.closeFrameInspector)
                        .frame(width: 24, height: 24)
                }
            }.padding(18)
            Divider()
            if let frame = store.currentFrame {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if frame.fillColor == nil { nameSection(frame) }
                        Picker(L10n.text("Shape"), selection: binding(\.shape, fallback: frame.shape)) {
                            ForEach(FrameShape.allCases.filter { $0 != .text }, id: \.self) { Text(L10n.text($0.displayName)).tag($0) }
                        }.accessibilityIdentifier("clue-map-frame-shape")
                        if frame.shape == .roundedRectangle {
                            number("Corner radius", keyPath: \.cornerRadius, fallback: frame.cornerRadius)
                                .accessibilityIdentifier("clue-map-frame-corner-radius")
                            Slider(value: binding(\.cornerRadius, fallback: frame.cornerRadius),
                                   in: 0...max(frame.cornerRadius, min(frame.width, frame.height) / 2),
                                   onEditingChanged: store.setFrameEditingGesture)
                                .accessibilityLabel(L10n.text("Frame corner radius"))
                        }
                        Grid(horizontalSpacing: 12, verticalSpacing: 10) {
                            GridRow { number("X", keyPath: \.position.x, fallback: frame.position.x); number("Y", keyPath: \.position.y, fallback: frame.position.y) }
                            GridRow { number("Width", keyPath: \.width, fallback: frame.width); number("Height", keyPath: \.height, fallback: frame.height) }
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text(frame.shape == .text ? L10n.text("Text") : L10n.text("Center text")).font(.system(size: 12, weight: .medium))
                            GrowingCardTextEditor(text: binding(\.text, fallback: frame.text),
                                identifier: "clue-map-frame-text", maximumHeight: store.maximumEditorBlockHeight,
                                textStyle: frame.textStyle, colorRanges: binding(\.textColorRanges, fallback: frame.textColorRanges),
                                selectedRange: $selectedTextRange)
                                .fixedSize(horizontal: false, vertical: true).id(frame.id)
                                .padding(6).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                            TextStyleControls(title: L10n.text("Text font"), style: binding(\.textStyle, fallback: frame.textStyle),
                                defaultSize: 16, identifierPrefix: "clue-map-frame-text-font").id(frame.id)
                            if frame.shape == .roundedRectangle, frame.fillColor != nil {
                                ColorPresetPicker(title: L10n.text("Selected text color"), selection: selectedTextColor(frame),
                                    identifierPrefix: "clue-map-frame-selection-color-" + frame.id.uuidString)
                                Button(L10n.text("Reset selected text color")) {
                                    store.updateFrame(frame.id) {
                                        $0.textColorRanges = TextColorRange.replacing($0.textColorRanges,
                                            selection: selectedTextRange, with: nil, utf16Length: $0.text.utf16.count)
                                    }
                                }.disabled(selectedTextRange.length == 0)
                                    .accessibilityIdentifier("clue-map-frame-selection-color-reset-" + frame.id.uuidString)
                            }
                            FrameTextAlignmentControls(horizontal: binding(\.textHorizontalAlignment, fallback: frame.textHorizontalAlignment),
                                vertical: binding(\.textVerticalAlignment, fallback: frame.textVerticalAlignment))
                        }
                        if frame.shape != .text {
                        Toggle(L10n.text("Fill"), isOn: filled).accessibilityIdentifier("clue-map-frame-fill")
                        if frame.fillColor != nil {
                            ColorPresetPicker(title: L10n.text("Fill color"), selection: fillColor,
                                identifierPrefix: "clue-map-frame-fill-color").id(frame.id)
                            VStack(alignment: .leading, spacing: 8) {
                                Text(L10n.text("Fill opacity")).font(.system(size: 12, weight: .medium))
                                Slider(value: binding(\.fillOpacity, fallback: frame.fillOpacity), in: 0...1, onEditingChanged: store.setFrameEditingGesture)
                                    .accessibilityLabel(L10n.text("Shape fill opacity"))
                            }
                        }
                        HStack { Text(L10n.text("Border width")).font(.system(size: 12, weight: .medium)); Spacer()
                            TextField(L10n.text("Width"), value: binding(\.appearance.width, fallback: frame.appearance.width), format: .number.precision(.fractionLength(0...2)))
                                .textFieldStyle(.roundedBorder).frame(width: 60).accessibilityLabel(L10n.text("Frame border width"))
                        }
                        Slider(value: binding(\.appearance.width, fallback: frame.appearance.width), in: ConnectionAppearance.widthRange, onEditingChanged: store.setFrameEditingGesture)
                            .accessibilityLabel(L10n.text("Frame border thickness"))
                        Text(L10n.text("Pattern")).font(.system(size: 12, weight: .medium))
                        HStack(spacing: 6) {
                            ForEach(ConnectionPattern.allCases, id: \.self) { pattern in
                                Button { store.updateFrame(frame.id) { $0.appearance.pattern = pattern } } label: {
                                    Path { path in path.move(to: CGPoint(x: 5, y: 14)); path.addLine(to: CGPoint(x: 48, y: 14)) }
                                        .stroke(MapTheme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: pattern.dashLengths.map { CGFloat($0) }))
                                        .frame(width: 53, height: 28)
                                        .background(frame.appearance.pattern == pattern ? MapTheme.accent.opacity(0.12) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 5))
                                }.buttonStyle(.plain).help(pattern.displayName).accessibilityLabel(L10n.text("Frame pattern ") + pattern.displayName)
                            }
                        }
                        ColorPresetPicker(title: L10n.text("Border color"), selection: color,
                            identifierPrefix: "clue-map-frame-border-color").id(frame.id)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L10n.text("Opacity")).font(.system(size: 12, weight: .medium))
                            Slider(value: binding(\.appearance.opacity, fallback: frame.appearance.opacity), in: 0...1, onEditingChanged: store.setFrameEditingGesture).accessibilityLabel(L10n.text("Frame opacity"))
                        }
                        }
                        Divider()
                        Menu(L10n.text("Arrange")) {
                            ForEach(CanvasLayerAction.allCases, id: \.self) { action in
                                Button(action.displayName) { store.changeLayer(action) }
                            }
                        }.accessibilityIdentifier("clue-map-frame-arrange")
                        Divider()
                        Button(role: .destructive) { store.deleteSelection() } label: { Label(L10n.text("Delete shape"), systemImage: "trash") }
                            .buttonStyle(.borderless)
                    }.padding(18)
                }
            }
        }.background(Color(nsColor: .windowBackgroundColor)).accessibilityIdentifier("clue-map-frame-inspector")
            .onDisappear { store.endFrameEdit() }
    }

    private func nameSection(_ frame: ClueFrame) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("Name")).font(.system(size: 12, weight: .medium))
            NativeNameField(text: binding(\.title, fallback: frame.title), identifier: "clue-map-frame-title",
                            placeholder: L10n.text("Frame name (optional)")).frame(height: 24)
            TextStyleControls(title: L10n.text("Name font"), style: binding(\.titleTextStyle, fallback: frame.titleTextStyle),
                defaultSize: 12, defaultWeight: .medium, identifierPrefix: "clue-map-frame-name-font").id(frame.id)
            Text(L10n.text("Name position")).font(.system(size: 12, weight: .medium))
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    titlePositionButton(.topLeft, frame: frame)
                    titlePositionButton(.topCenter, frame: frame)
                    titlePositionButton(.topRight, frame: frame)
                }
                GridRow {
                    titlePositionButton(.bottomLeft, frame: frame)
                    titlePositionButton(.bottomCenter, frame: frame)
                    titlePositionButton(.bottomRight, frame: frame)
                }
            }
            Text(L10n.text("Name placement")).font(.system(size: 12, weight: .medium))
            Picker(L10n.text("Name placement"), selection: binding(\.titlePlacement, fallback: frame.titlePlacement)) {
                ForEach(FrameTitlePlacement.allCases, id: \.self) { placement in
                    Text(L10n.text(placement.displayName)).tag(placement)
                }
            }.pickerStyle(.segmented).labelsHidden()
                .accessibilityIdentifier("clue-map-frame-title-placement")
        }
    }

    private func titlePositionButton(_ position: FrameTitlePosition, frame: ClueFrame) -> some View {
        let selected = frame.titlePosition == position
        return VStack(spacing: 4) {
                FrameNamePositionIcon(position: position, placement: frame.titlePlacement)
                    .frame(width: 40, height: 32).accessibilityHidden(true)
                Text(L10n.text(position.displayName)).font(.system(size: 10)).lineLimit(1)
            }.padding(.vertical, 6).frame(maxWidth: .infinity)
                .foregroundStyle(selected ? MapTheme.accent : Color.secondary)
                .background(selected ? MapTheme.accent.opacity(0.12) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? MapTheme.accent.opacity(0.4) : Color.clear, lineWidth: 1))
                .contentShape(Rectangle())
                .accessibilityHidden(true)
                .overlay(NativePropertyButton(identifier: "clue-map-frame-title-position-" + position.rawValue,
                    label: L10n.format("Frame name %@", L10n.text(position.displayName)), selected: selected) {
                        store.updateFrame(frame.id) { $0.titlePosition = position }
                    })
            .help(L10n.text(position.displayName)).accessibilityLabel(L10n.format("Frame name %@", L10n.text(position.displayName)))
            .accessibilityValue(selected ? L10n.text("Selected") : L10n.text("Not selected"))
            .accessibilityIdentifier("clue-map-frame-title-position-" + position.rawValue)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<ClueFrame, Value>, fallback: Value) -> Binding<Value> {
        let boardID = store.currentBoard?.id
        let frameID = store.selectedFrameID
        return Binding(get: {
            guard store.currentBoard?.id == boardID, store.selectedFrameID == frameID else { return fallback }
            return store.currentFrame?[keyPath: keyPath] ?? fallback
        }, set: { value in
            guard store.currentBoard?.id == boardID, store.selectedFrameID == frameID, let id = frameID else { return }
            store.updateFrame(id, coalescing: true) { $0[keyPath: keyPath] = value }
        })
    }
    private func selectedTextColor(_ frame: ClueFrame) -> Binding<Color> {
        Binding(get: {
            let end = selectedTextRange.location + selectedTextRange.length
            return frame.textColorRanges.first(where: {
                $0.location <= selectedTextRange.location && $0.location + $0.length >= end
            }).flatMap { TextStyleResolver.color($0.color) } ?? Color(nsColor: .labelColor)
        }, set: { value in
            guard let color = TextStyleResolver.connectionColor(NSColor(value)) else { return }
            store.updateFrame(frame.id) {
                $0.textColorRanges = TextColorRange.replacing($0.textColorRanges,
                    selection: selectedTextRange, with: color, utf16Length: $0.text.utf16.count)
            }
        })
    }
    private func number(_ title: String, keyPath: WritableKeyPath<ClueFrame, Double>, fallback: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.text(title)).font(.system(size: 10)).foregroundStyle(.secondary)
            TextField(title, value: binding(keyPath, fallback: fallback), format: .number.precision(.fractionLength(0...2)))
                .textFieldStyle(.roundedBorder).accessibilityLabel(L10n.text("Frame ") + title)
        }
    }
    private var color: Binding<Color> {
        Binding(get: {
            let value = store.currentFrame?.appearance.color ?? .accent
            return Color(red: value.red, green: value.green, blue: value.blue)
        }, set: { value in
            guard let id = store.selectedFrameID, let rgb = NSColor(value).usingColorSpace(.sRGB) else { return }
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
            guard let id = store.selectedFrameID, let rgb = NSColor(value).usingColorSpace(.sRGB) else { return }
            store.updateFrame(id, coalescing: true) { $0.fillColor = ConnectionColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent) }
        })
    }
}

private struct FrameNamePositionIcon: View {
    @ObservedObject private var localization = AppLocalization.shared
    let position: FrameTitlePosition
    let placement: FrameTitlePlacement

    var body: some View {
        GeometryReader { proxy in
            let rectangle = CGRect(x: proxy.size.width * 0.1, y: proxy.size.height * 0.2,
                                   width: proxy.size.width * 0.8, height: proxy.size.height * 0.6)
            RoundedRectangle(cornerRadius: 3).stroke(Color.secondary.opacity(0.55), lineWidth: 1)
                .frame(width: rectangle.width, height: rectangle.height)
                .position(x: rectangle.midX, y: rectangle.midY)
            Capsule().fill(MapTheme.accent)
                .frame(width: rectangle.width * 0.28, height: 3)
                .position(x: horizontalPosition(in: rectangle), y: verticalPosition(in: rectangle, inset: proxy.size.height * 0.13))
        }
    }

    private func horizontalPosition(in rectangle: CGRect) -> CGFloat {
        switch position {
        case .topLeft, .bottomLeft: rectangle.minX + rectangle.width * 0.18
        case .topCenter, .bottomCenter: rectangle.midX
        case .topRight, .bottomRight: rectangle.maxX - rectangle.width * 0.18
        }
    }
    private func verticalPosition(in rectangle: CGRect, inset: CGFloat) -> CGFloat {
        let isTop = position == .topLeft || position == .topCenter || position == .topRight
        let direction: CGFloat = placement == .inside ? 1 : -1
        return isTop ? rectangle.minY + direction * inset : rectangle.maxY - direction * inset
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
