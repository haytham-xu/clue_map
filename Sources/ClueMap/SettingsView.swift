import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        Form {
            Section("Cards") {
                Picker("Open card editor", selection: $store.cardEditTrigger) {
                    ForEach(CardEditTrigger.allCases) { trigger in
                        Text(trigger.displayName).tag(trigger)
                    }
                }.pickerStyle(.radioGroup)
                    .accessibilityIdentifier("clue-map-settings-edit-trigger")
                Text("Right click also works with a two-finger tap on a trackpad. Hold Option while right-clicking for card actions. Dragging selects or moves cards with any editing option.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).padding(16).frame(width: 440, height: 235)
            .navigationTitle("Settings")
            .accessibilityIdentifier("clue-map-settings")
    }
}
