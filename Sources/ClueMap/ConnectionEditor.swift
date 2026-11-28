import AppKit
import ClueMapCore
import SwiftUI

struct ConnectionInspector: View {
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Connection").font(.system(size: 15, weight: .semibold))
                Spacer()
                PanelIconButton(symbol: "xmark", label: "Close connection inspector", identifier: "clue-map-inspector-close",
                                action: store.closeConnectionInspector).frame(width: 24, height: 24)
            }.padding(18)
            Divider()
            if let connection = store.currentConnection {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 10) {
                            Text(cardTitle(connection.a)).frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            Text(cardTitle(connection.b)).frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .font(.system(size: 12, weight: .medium)).lineLimit(2)
                        .padding(12).frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("clue-map-connection-endpoints")
                        if connection.type == .anchored {
                            RouteResetButton { store.resetConnectionRoute(connection.id) }
                                .frame(maxWidth: .infinity).frame(height: 30)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            label("Type")
                            Picker("Type", selection: binding(\.type, fallback: connection.type)) {
                                ForEach(ConnectionType.allCases, id: \.self) { type in Text(type.displayName).tag(type) }
                            }.pickerStyle(.segmented).labelsHidden()
                            if connection.type == .free {
                                Text("Straight when clear; smooth curves around obstacles.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if connection.type == .anchored {
                            endpointRow("End A", selection: portBinding(first: true))
                            endpointRow("End B", selection: portBinding(first: false))
                        } else if !connection.freeWaypoints.isEmpty {
                            RouteResetButton { store.resetConnectionRoute(connection.id) }
                                .frame(maxWidth: .infinity).frame(height: 30)
                        }
                        if connection.type == .anchored {
                            VStack(alignment: .leading, spacing: 8) {
                                label("Shape")
                                Picker("Shape", selection: shapeBinding) {
                                    ForEach(ConnectionStyle.allCases, id: \.self) { style in Text(style.displayName).tag(style) }
                                }.pickerStyle(.segmented).labelsHidden()
                            }
                            Text("Drag the handles on the line to adjust its path.").font(.caption).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                label("Width")
                                Spacer()
                                TextField("Width", value: binding(\.appearance.width, fallback: connection.appearance.width, field: .width),
                                          format: .number.precision(.fractionLength(0...2)))
                                    .textFieldStyle(.roundedBorder).monospacedDigit().multilineTextAlignment(.trailing).frame(width: 60)
                                    .onSubmit { store.endConnectionEdit() }.accessibilityLabel("Exact connection width")
                                Stepper("Adjust width", value: binding(\.appearance.width, fallback: connection.appearance.width),
                                        in: ConnectionAppearance.widthRange, step: 0.1).labelsHidden().fixedSize()
                            }
                            Slider(value: widthFraction, in: 0...1, onEditingChanged: { editing in
                                if editing, let id = store.currentConnection?.id { store.beginConnectionEdit(id, field: .width) }
                                else { store.endConnectionEdit() }
                            }).accessibilityLabel("Connection width")
                            HStack(spacing: 4) {
                                ForEach(ConnectionWidthSelection.recommendations, id: \.self) { width in
                                    Button { _ = store.updateConnection(connection.id) { $0.appearance.width = width } } label: {
                                        Text(width, format: .number.precision(.fractionLength(0...1)))
                                            .font(.caption).frame(maxWidth: .infinity).padding(.vertical, 4)
                                            .background(abs(connection.appearance.width - width) < 0.001 ? MapTheme.accent.opacity(0.12) : Color.primary.opacity(0.035),
                                                        in: RoundedRectangle(cornerRadius: 4))
                                    }.buttonStyle(.plain).help("Set width to \(width)")
                                }
                            }
                            Text("Option-drag for fine adjustment, or enter an exact value.").font(.caption).foregroundStyle(.secondary)
                        }
                        ColorPicker("Color", selection: colorBinding, supportsOpacity: false).font(.callout.weight(.medium))
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                label("Opacity")
                                Spacer()
                                Text(connection.appearance.opacity, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary)
                            }
                            Slider(value: binding(\.appearance.opacity, fallback: connection.appearance.opacity, field: .opacity), in: 0...1,
                                   onEditingChanged: { editing in
                                if editing, let id = store.currentConnection?.id { store.beginConnectionEdit(id, field: .opacity) }
                                else { store.endConnectionEdit() }
                            }).accessibilityLabel("Connection opacity")
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            label("Pattern")
                            HStack(spacing: 6) {
                                ForEach(ConnectionPattern.allCases, id: \.self) { pattern in
                                    Button { _ = store.updateConnection(connection.id) { $0.appearance.pattern = pattern } } label: {
                                        StrokeSample(pattern: pattern, marker: .none, atStart: false)
                                            .background(connection.appearance.pattern == pattern ? MapTheme.accent.opacity(0.13) : Color.primary.opacity(0.035),
                                                        in: RoundedRectangle(cornerRadius: 5))
                                    }.buttonStyle(.plain).help(pattern.displayName).accessibilityLabel(pattern.displayName)
                                }
                            }
                        }
                        markerRow("Start", first: true, selected: connection.appearance.startMarker, id: connection.id)
                        markerRow("End", first: false, selected: connection.appearance.endMarker, id: connection.id)
                    }.padding(18)
                }
            }
            Divider()
            Text("Changes save automatically").font(.caption).foregroundStyle(.secondary).padding(18)
        }.background(Color(nsColor: .windowBackgroundColor))
            .accessibilityIdentifier("clue-map-connection-inspector")
    }

    private func label(_ value: String) -> some View { Text(value).font(.callout.weight(.medium)) }
    private func cardTitle(_ id: UUID) -> String {
        guard let card = store.currentBoard?.cards.first(where: { $0.id == id }) else { return "Card" }
        return ClueCardGeometry.hasHeader(card) ? card.header : ClueCardGeometry.isImageOnly(card) ? "Image card" : "Card"
    }
    private func binding<Value>(_ path: WritableKeyPath<Connection, Value>, fallback: Value,
                                field: ConnectionEditField? = nil) -> Binding<Value> {
        Binding(get: { store.currentConnection.map { $0[keyPath: path] } ?? fallback }, set: { value in
            guard let id = store.currentConnection?.id else { return }
            _ = store.updateConnection(id, field: field) { $0[keyPath: path] = value }
        })
    }
    private var colorBinding: Binding<Color> {
        Binding(get: { Color(nsColor: (store.currentConnection?.appearance.color ?? .accent).nativeColor) }, set: { value in
            guard let rgb = NSColor(value).usingColorSpace(.sRGB), let id = store.currentConnection?.id else { return }
            _ = store.updateConnection(id, field: .color) {
                $0.appearance.color = ConnectionColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
            }
        })
    }
    private var widthFraction: Binding<Double> {
        Binding(get: { ConnectionWidthSelection.fraction(for: store.currentConnection?.appearance.width ?? 1.65) }, set: { fraction in
            guard let id = store.currentConnection?.id else { return }
            let width = ConnectionWidthSelection.width(at: fraction, bypassSnapping: NSEvent.modifierFlags.contains(.option))
            _ = store.updateConnection(id, field: .width) { $0.appearance.width = width }
        })
    }
    private var shapeBinding: Binding<ConnectionStyle> {
        Binding(get: {
            guard let connection = store.currentConnection else { return .straight }
            return connection.type == .free && connection.style == .polyline ? .straight : connection.style
        }, set: { style in
            guard let id = store.currentConnection?.id else { return }
            _ = store.updateConnection(id) { $0.style = style }
        })
    }
    private func markerRow(_ title: String, first: Bool, selected: ConnectionMarker, id: UUID) -> some View {
        HStack(spacing: 8) {
            label(title).frame(width: 40, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(ConnectionMarker.allCases, id: \.self) { marker in
                    Button { _ = store.updateConnection(id) { if first { $0.appearance.startMarker = marker } else { $0.appearance.endMarker = marker } } } label: {
                        StrokeSample(pattern: .solid, marker: marker, atStart: first)
                            .background(selected == marker ? MapTheme.accent.opacity(0.13) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 5))
                    }.buttonStyle(.plain).help(marker.displayName).accessibilityLabel(title + " " + marker.displayName)
                }
            }
        }
    }
    private func portBinding(first: Bool) -> Binding<ConnectionPort> {
        Binding(get: {
            first ? store.currentConnection?.aPort ?? .right : store.currentConnection?.bPort ?? .left
        }, set: { value in
            guard let id = store.currentConnection?.id else { return }
            _ = store.updateConnection(id) { if first { $0.aPort = value } else { $0.bPort = value } }
        })
    }
    private func endpointRow(_ title: String, selection: Binding<ConnectionPort>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            label(title)
            Picker(title, selection: selection) {
                ForEach(ConnectionPort.allCases, id: \.self) { port in Text(port.displayName).tag(port) }
            }.pickerStyle(.segmented).labelsHidden()
        }
    }
}

private struct RouteResetButton: NSViewRepresentable {
    let action: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "Reset route", target: context.coordinator, action: #selector(Coordinator.pressed))
        button.bezelStyle = .rounded
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.identifier = NSUserInterfaceItemIdentifier("clue-map-reset-route")
        button.setAccessibilityIdentifier("clue-map-reset-route")
        button.setAccessibilityLabel("Reset route")
        return button
    }
    func updateNSView(_ view: NSButton, context: Context) { context.coordinator.action = action }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: proposal.height ?? 30)
    }
    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func pressed() { action() }
    }
}

private struct StrokeSample: View {
    let pattern: ConnectionPattern
    let marker: ConnectionMarker
    let atStart: Bool
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            Path { path in
                path.move(to: CGPoint(x: 8, y: size.height / 2)); path.addLine(to: CGPoint(x: size.width - 8, y: size.height / 2))
            }.stroke(Color.primary.opacity(0.75), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: pattern.dashLengths.map { CGFloat($0) }))
            Path { path in
                let x: CGFloat = atStart ? 8 : size.width - 8, y = size.height / 2
                switch marker {
                case .none: break
                case .dot: path.addEllipse(in: CGRect(x: x - 3, y: y - 3, width: 6, height: 6))
                case .diamond:
                    path.move(to: CGPoint(x: x, y: y - 4)); path.addLine(to: CGPoint(x: x + 4, y: y))
                    path.addLine(to: CGPoint(x: x, y: y + 4)); path.addLine(to: CGPoint(x: x - 4, y: y)); path.closeSubpath()
                case .arrow:
                    let back: CGFloat = atStart ? x + 8 : x - 8
                    path.move(to: CGPoint(x: x, y: y)); path.addLine(to: CGPoint(x: back, y: y - 4))
                    path.addLine(to: CGPoint(x: back, y: y + 4)); path.closeSubpath()
                }
            }.fill(Color.primary.opacity(0.75))
        }.frame(height: 30)
    }
}

extension ConnectionType {
    var displayName: String { self == .free ? "Free" : "Anchored" }
}
extension ConnectionStyle {
    var displayName: String { switch self { case .straight: "Straight"; case .curve: "Curve"; case .polyline: "Polyline" } }
}
extension ConnectionPort {
    var displayName: String { switch self { case .top: "Top"; case .right: "Right"; case .bottom: "Bottom"; case .left: "Left" } }
}
extension ConnectionPattern {
    var displayName: String { switch self { case .solid: "Solid"; case .dashed: "Dashed"; case .longDashed: "Long Dash"; case .dotted: "Dotted" } }
}
extension ConnectionColor {
    var nativeColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}
extension ConnectionMarker {
    var displayName: String { switch self { case .none: "None"; case .arrow: "Arrow"; case .dot: "Dot"; case .diamond: "Diamond" } }
}
