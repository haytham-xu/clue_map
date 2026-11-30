import AppKit
import ClueMapCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        Form {
            Section("Filled rounded rectangle defaults") {
                Text("Used by the filled Frame toolbar button. Existing elements are not changed.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    TextField("Width", value: preset(\.width), format: .number)
                    TextField("Height", value: preset(\.height), format: .number)
                }.textFieldStyle(.roundedBorder)
                TextField("Corner radius", value: preset(\.cornerRadius), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("clue-map-settings-frame-corner-radius")
                Toggle("Fill", isOn: preset(\.filled))
                ColorPresetPicker(title: "Fill color", selection: color(\.fillColor),
                    identifierPrefix: "clue-map-settings-frame-fill-color")
                opacity("Fill opacity", keyPath: \.fillOpacity)
                TextField("Border width", value: preset(\.appearance.width), format: .number)
                    .textFieldStyle(.roundedBorder)
                Picker("Border pattern", selection: preset(\.appearance.pattern)) {
                    ForEach(ConnectionPattern.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                ColorPresetPicker(title: "Border color", selection: color(\.appearance.color),
                    identifierPrefix: "clue-map-settings-frame-border-color")
                opacity("Border opacity", keyPath: \.appearance.opacity)
                Button("Reset Frame defaults") { store.updateFramePreset { $0 = FramePresetSettings() } }
            }
        }.formStyle(.grouped).padding(16).frame(width: 480, height: 740)
            .navigationTitle("Settings")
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
            Text(title)
            Slider(value: preset(keyPath), in: 0...1).accessibilityLabel(title)
            Text(store.framePreset[keyPath: keyPath], format: .percent.precision(.fractionLength(0)))
                .monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
}
