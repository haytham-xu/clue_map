import AppKit
import ClueMapCore
import SwiftUI

struct TextInspector: View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store: AppStore
    let textID: UUID
    let boardID: UUID

    private var text: ClueFrame? {
        store.workspace.boards.first { $0.id == boardID }?.frames.first { $0.id == textID && $0.shape == .text }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.text("Text")).font(.system(size: 15, weight: .semibold))
                Spacer()
                if !store.isInspectorPinned {
                    PanelIconButton(symbol: "xmark", label: L10n.text("Close text inspector"),
                    identifier: "clue-map-text-close") {
                        if ownsSelection { store.closeFrameInspector() }
                    }
                    .frame(width: 24, height: 24)
                }
            }.padding(18)
            Divider()
            if let text {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        GrowingNoteTextEditor(text: binding(\.text, fallback: text.text),
                            identifier: "clue-map-text-content-" + textID.uuidString,
                            textStyle: text.textStyle, defaultFontSize: 16, accessibilityLabel: L10n.text("Text content"))
                            .frame(minHeight: 100).fixedSize(horizontal: false, vertical: true)
                            .padding(8).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                        TextStyleControls(title: L10n.text("Text font"), style: binding(\.textStyle, fallback: text.textStyle),
                            defaultSize: 16, identifierPrefix: "clue-map-text-font")
                        FrameTextAlignmentControls(horizontal: binding(\.textHorizontalAlignment, fallback: text.textHorizontalAlignment),
                            vertical: binding(\.textVerticalAlignment, fallback: text.textVerticalAlignment))
                        Divider()
                        Text(L10n.text("Layout")).font(.system(size: 12, weight: .semibold))
                        Grid(horizontalSpacing: 12, verticalSpacing: 10) {
                            GridRow {
                                number("X", keyPath: \.position.x, fallback: text.position.x)
                                number("Y", keyPath: \.position.y, fallback: text.position.y)
                            }
                            GridRow {
                                number("Width", keyPath: \.width, fallback: text.width)
                                number("Height", keyPath: \.height, fallback: text.height)
                            }
                        }
                        Divider()
                        Menu(L10n.text("Arrange")) {
                            ForEach(CanvasLayerAction.allCases, id: \.self) { action in
                                Button(action.displayName) { if ownsSelection { store.changeLayer(action) } }
                            }
                        }.accessibilityIdentifier("clue-map-text-arrange")
                        Button(role: .destructive) { if ownsSelection { store.deleteSelection() } } label: {
                            Label(L10n.text("Delete text"), systemImage: "trash")
                        }.buttonStyle(.borderless)
                    }.padding(18)
                }
            }
        }.background(Color(nsColor: .windowBackgroundColor))
            .accessibilityIdentifier("clue-map-text-inspector")
            .onDisappear { store.endFrameEdit() }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<ClueFrame, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { text.map { $0[keyPath: keyPath] } ?? fallback }, set: { value in
            guard ownsSelection, text != nil else { return }
            store.updateFrame(textID, coalescing: true) { $0[keyPath: keyPath] = value }
        })
    }

    private func number(_ title: String, keyPath: WritableKeyPath<ClueFrame, Double>, fallback: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.text(title)).font(.system(size: 10)).foregroundStyle(.secondary)
            TextField(title, value: binding(keyPath, fallback: fallback), format: .number.precision(.fractionLength(0...2)))
                .textFieldStyle(.roundedBorder).accessibilityLabel(L10n.text("Text ") + title)
        }
    }

    private var ownsSelection: Bool { store.currentBoard?.id == boardID && store.selectedFrameID == textID }
}
