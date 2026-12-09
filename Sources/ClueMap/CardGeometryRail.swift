import ClueMapCore
import SwiftUI

/// Explicit metadata edits stay in the same draft as text until it is saved.
struct CardGeometryRail: View {
    @ObservedObject private var localization = AppLocalization.shared
    @ObservedObject var session: CardDraftSession
    var compact = false

    var body: some View {
        Group {
            if compact {
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow {
                        field(.width, title: L10n.text("Width"), value: session.draft.width)
                        field(.height, title: L10n.text("Height"), value: session.draft.height, automatic: true)
                    }
                    GridRow {
                        field(.x, title: L10n.text("X"), value: session.draft.position.x)
                        field(.y, title: L10n.text("Y"), value: session.draft.position.y)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 22) {
                    Label(L10n.text("Layout"), systemImage: "ruler").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 14) {
                        field(.width, title: L10n.text("Width"), value: session.draft.width)
                        field(.height, title: L10n.text("Height"), value: session.draft.height, automatic: true)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 14) {
                        field(.x, title: L10n.text("X"), value: session.draft.position.x)
                        field(.y, title: L10n.text("Y"), value: session.draft.position.y)
                    }
                    Spacer(minLength: 12)
                }.padding(.horizontal, 14).padding(.vertical, 20)
                    .background(Color.primary.opacity(0.025))
            }
        }.accessibilityIdentifier("clue-map-editor-layout")
    }

    private func field(_ field: CardGeometryField, title: String, value: Double?, automatic: Bool = false) -> some View {
        GeometryNumberField(title: title, value: value, automatic: automatic,
                            identifier: "clue-map-editor-" + field.rawValue) {
            session.updateGeometry(field, value: $0)
        }
    }
}

private struct GeometryNumberField: View {
    @ObservedObject private var localization = AppLocalization.shared
    let title: String
    let value: Double?
    let automatic: Bool
    let identifier: String
    let apply: (Double?) -> Bool
    @State private var text = ""
    @State private var synchronizedText = ""
    @State private var lastAcceptedValue: Double?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField(automatic ? L10n.text("Auto") : title, text: $text)
                    .font(.system(size: 11)).monospacedDigit().textFieldStyle(.roundedBorder)
                    .focused($focused).accessibilityIdentifier(identifier)
                    .accessibilityLabel(title).onSubmit { finishEditing() }
                if automatic, value != nil {
                    Button { if apply(nil) { synchronize(nil) } } label: {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: 9))
                    }.buttonStyle(.borderless).help(L10n.text("Use automatic height"))
                        .accessibilityLabel(L10n.text("Use automatic height"))
                }
            }
        }
        .onAppear { synchronize(value) }
        .onChange(of: value) { _, value in
            if !focused || value != lastAcceptedValue { synchronize(value) }
        }
        .onChange(of: text) { _, text in
            guard focused, text != synchronizedText else { return }
            if isAutomaticText(text), apply(nil) { lastAcceptedValue = nil }
            else if let number = parsed(text), apply(number) { lastAcceptedValue = number }
        }
        .onChange(of: focused) { _, focused in if !focused { finishEditing() } }
    }

    private func finishEditing() {
        guard text != synchronizedText else { return }
        if isAutomaticText(text), apply(nil) {
            synchronize(nil)
        } else if let number = parsed(text), apply(number) {
            synchronize(number)
        } else {
            synchronize(value)
        }
    }

    private func synchronize(_ value: Double?) {
        lastAcceptedValue = value
        let display = formatted(value)
        synchronizedText = display
        text = display
    }

    private func isAutomaticText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return automatic && (trimmed.isEmpty || trimmed.caseInsensitiveCompare("Auto") == .orderedSame)
    }

    private func parsed(_ text: String) -> Double? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
        return Double(normalized).flatMap { $0.isFinite ? $0 : nil }
    }

    private func formatted(_ value: Double?) -> String {
        guard let value else { return "" }
        return value.formatted(.number.precision(.significantDigits(1...12)).grouping(.never))
    }
}
