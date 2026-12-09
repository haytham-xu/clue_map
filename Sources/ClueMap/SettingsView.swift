import AppKit
import ClueMapCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var store: AppStore

    var body: some View {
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
            Section(L10n.text("Card editor")) {
                TextField(L10n.text("Maximum block editor height"), value: $store.maximumEditorBlockHeight, format: .number)
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("clue-map-settings-editor-maximum-height")
                Text(L10n.text("Content and Details grow to this height, then scroll inside the block."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section(L10n.text("Filled rounded rectangle defaults")) {
                Text(L10n.text("Used by the filled Frame toolbar button. Existing elements are not changed."))
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    TextField(L10n.text("Width"), value: preset(\.width), format: .number)
                    TextField(L10n.text("Height"), value: preset(\.height), format: .number)
                }.textFieldStyle(.roundedBorder)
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
        }.formStyle(.grouped).padding(16).frame(width: 480, height: 740)
            .navigationTitle(L10n.text("Settings"))
            .accessibilityIdentifier("clue-map-settings")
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
