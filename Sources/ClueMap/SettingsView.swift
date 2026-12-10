import AppKit
import ClueMapCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { store.closeSettings() } label: { Label(L10n.text("Back"), systemImage: "chevron.left") }
                    .accessibilityIdentifier("clue-map-settings-back")
                Text(L10n.text("Settings")).font(.system(size: 22, weight: .semibold))
                Spacer()
            }.padding(24)
            Divider()
            Form {
            Section(L10n.text("Language")) {
                Picker(L10n.text("Interface language"), selection: $store.language) {
                    ForEach(AppLanguage.allCases) { Text(L10n.text($0.displayName)).tag($0) }
                }.pickerStyle(.segmented).accessibilityIdentifier("clue-map-settings-language")
            }
            Section(L10n.text("Canvas")) {
                Picker(L10n.text("Double-click empty space creates"), selection: $store.canvasCreationKind) {
                    ForEach(CanvasCreationKind.allCases) { Text(L10n.text($0.displayName)).tag($0) }
                }.accessibilityIdentifier("clue-map-settings-double-click-creation")
            }
            Section(L10n.text("Card defaults")) {
                Text(L10n.text("Used when creating Cards. Existing Cards keep their size."))
                    .font(.callout).foregroundStyle(.secondary)
                TextField(L10n.text("Width"), value: Binding(get: { store.cardPreset.width }, set: { value in
                    guard value != store.cardPreset.width else { return }
                    store.updateCardPreset { $0.width = value; $0.automaticallySizesWidth = false }
                }), format: .number).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("clue-map-settings-card-width")
                Toggle(L10n.text("Automatically grow width"), isOn: Binding(get: { store.cardPreset.automaticallySizesWidth },
                    set: { value in store.updateCardPreset { $0.automaticallySizesWidth = value } }))
                Toggle(L10n.text("Automatic height"), isOn: Binding(get: { store.cardPreset.height == nil }, set: { automatic in
                    store.updateCardPreset { $0.height = automatic ? nil : CardPresetSettings.manualHeight }
                })).accessibilityIdentifier("clue-map-settings-card-auto-height")
                TextField(L10n.text("Height"), value: Binding(get: { store.cardPreset.height ?? CardPresetSettings.manualHeight },
                    set: { value in store.updateCardPreset { $0.height = value } }), format: .number)
                    .textFieldStyle(.roundedBorder).disabled(store.cardPreset.height == nil)
                    .accessibilityIdentifier("clue-map-settings-card-height")
                Button(L10n.text("Reset Card defaults")) { store.updateCardPreset { $0 = CardPresetSettings() } }
            }
            Section(L10n.text("Dev Settings")) {
                Text(L10n.text("Development-only controls. Hidden in the product version."))
                    .font(.callout).foregroundStyle(.secondary)
                TextField(L10n.text("Filled input width"), value: preset(\.width), format: .number)
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("clue-map-dev-filled-width")
                TextField(L10n.text("Filled input height"), value: preset(\.height), format: .number)
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("clue-map-dev-filled-height")
                editorDimension("Editor window width", keyPath: \.width)
                editorDimension("Editor window height", keyPath: \.height)
                Text(L10n.text("Percentages use the main window content area. Minimum size: 720 × 500 points."))
                    .font(.callout).foregroundStyle(.secondary)
                TextField(L10n.text("Maximum block editor height"), value: $store.maximumEditorBlockHeight, format: .number)
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("clue-map-settings-editor-maximum-height")
                Text(L10n.text("Content and Details grow to this height, then scroll inside the block."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section(L10n.text("Filled rounded rectangle defaults")) {
                Text(L10n.text("Used by the filled Frame toolbar button. Existing elements are not changed."))
                    .font(.callout).foregroundStyle(.secondary)
                TextField(L10n.text("Corner radius"), value: preset(\.cornerRadius), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("clue-map-settings-frame-corner-radius")
                Toggle(L10n.text("Fill"), isOn: preset(\.filled))
                ColorPresetPicker(title: L10n.text("Fill color"), selection: color(\.fillColor),
                    identifierPrefix: "clue-map-settings-frame-fill-color")
                opacity("Fill opacity", keyPath: \.fillOpacity)
                TextField(L10n.text("Border width"), value: preset(\.appearance.width), format: .number)
                    .textFieldStyle(.roundedBorder)
                Picker(L10n.text("Border pattern"), selection: preset(\.appearance.pattern)) {
                    ForEach(ConnectionPattern.allCases, id: \.self) { Text(L10n.text($0.displayName)).tag($0) }
                }
                ColorPresetPicker(title: L10n.text("Border color"), selection: color(\.appearance.color),
                    identifierPrefix: "clue-map-settings-frame-border-color")
                opacity("Border opacity", keyPath: \.appearance.opacity)
                Button(L10n.text("Reset Frame defaults")) { store.updateFramePreset { $0 = FramePresetSettings() } }
            }
            }.formStyle(.grouped).frame(maxWidth: 850).frame(maxWidth: .infinity)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(L10n.text("Settings"))
            .accessibilityIdentifier("clue-map-settings")
            .onAppear { NSApp.keyWindow?.makeFirstResponder(nil) }
    }

    private func editorDimension(_ title: String, keyPath: WritableKeyPath<CardEditorWindowSettings, CardEditorWindowSettings.Dimension>) -> some View {
        HStack {
            TextField(L10n.text(title), value: Binding(get: { store.cardEditorWindowSettings[keyPath: keyPath].value },
                set: { value in store.updateCardEditorWindowSettings { $0[keyPath: keyPath].value = value } }), format: .number)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier(keyPath == \.width ? "clue-map-dev-editor-width" : "clue-map-dev-editor-height")
            Picker(L10n.text("Unit"), selection: Binding(get: { store.cardEditorWindowSettings[keyPath: keyPath].unit },
                set: { unit in store.updateCardEditorWindowSettings {
                    $0[keyPath: keyPath].unit = unit
                    $0[keyPath: keyPath].value = unit == .percent ? 80 : (keyPath == \.width ? 1000 : 730)
                } })) {
                ForEach(CardEditorWindowSettings.Unit.allCases, id: \.self) { Text(L10n.text($0.title)).tag($0) }
            }.frame(width: 150)
        }
    }

    private func preset<Value>(_ keyPath: WritableKeyPath<FramePresetSettings, Value>) -> Binding<Value> {
        Binding(get: { store.framePreset[keyPath: keyPath] },
                set: { value in store.updateFramePreset { $0[keyPath: keyPath] = value } })
    }

    private func color(_ keyPath: WritableKeyPath<FramePresetSettings, ConnectionColor>) -> Binding<Color> {
        Binding(get: {
            let value = store.framePreset[keyPath: keyPath]
            return Color(.sRGB, red: value.red, green: value.green, blue: value.blue)
        }, set: { value in
            guard let rgb = NSColor(value).usingColorSpace(.sRGB) else {
                store.errorMessage = "Could not convert the selected color to sRGB."
                return
            }
            store.updateFramePreset {
                $0[keyPath: keyPath] = ConnectionColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
            }
        })
    }

    private func opacity(_ title: String, keyPath: WritableKeyPath<FramePresetSettings, Double>) -> some View {
        HStack {
            Text(L10n.text(title))
            Slider(value: preset(keyPath), in: 0...1).accessibilityLabel(title)
            Text(store.framePreset[keyPath: keyPath], format: .percent.precision(.fractionLength(0)))
                .monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
}
