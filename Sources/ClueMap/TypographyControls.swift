import AppKit
import ClueMapCore
import SwiftUI

@MainActor
enum TextStyleResolver {
    static let families = Array(Set(NSFontManager.shared.availableFontFamilies))
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

    static func nativeFont(_ style: TextStyle?, size: CGFloat, weight: NSFont.Weight = .regular,
                           scale: CGFloat = 1, monospaced: Bool = false, sizeMultiplier: CGFloat = 1) -> NSFont {
        let requestedSize = style?.size.map { CGFloat($0) * sizeMultiplier } ?? size
        let safeSize = requestedSize.isFinite && requestedSize > 0 ? requestedSize : max(1, size)
        let safeScale = scale.isFinite && scale > 0 ? scale : 1
        let fontSize = max(1, safeSize * safeScale)
        let fontWeight = style?.weight?.nativeWeight ?? weight
        if let family = style?.family,
           let installed = families.first(where: { $0.caseInsensitiveCompare(family) == .orderedSame }) {
            let descriptor = NSFontDescriptor(fontAttributes: [.family: installed,
                .traits: [NSFontDescriptor.TraitKey.weight: fontWeight.rawValue]])
            if let font = NSFont(descriptor: descriptor, size: fontSize) { return font }
        }
        return monospaced ? .monospacedSystemFont(ofSize: fontSize, weight: fontWeight)
            : .systemFont(ofSize: fontSize, weight: fontWeight)
    }

    static func swiftUIFont(_ style: TextStyle?, size: CGFloat, weight: NSFont.Weight = .regular,
                            scale: CGFloat = 1, monospaced: Bool = false, sizeMultiplier: CGFloat = 1) -> Font {
        Font(nativeFont(style, size: size, weight: weight, scale: scale,
                        monospaced: monospaced, sizeMultiplier: sizeMultiplier))
    }

    static func color(_ color: ConnectionColor?) -> Color? {
        guard let color else { return nil }
        return Color(.sRGB, red: color.red, green: color.green, blue: color.blue)
    }

    static func connectionColor(_ color: NSColor) -> ConnectionColor? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        return ConnectionColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
    }

    static func attributedText(_ text: String, ranges: [TextColorRange], base: NSColor = .labelColor) -> AttributedString {
        let value = NSMutableAttributedString(string: text, attributes: [.foregroundColor: base])
        let length = value.length
        for range in ranges where range.fits(utf16Length: length) {
            let color = NSColor(srgbRed: range.color.red, green: range.color.green, blue: range.color.blue, alpha: 1)
            value.addAttribute(.foregroundColor, value: color, range: NSRange(location: range.location, length: range.length))
        }
        return AttributedString(value)
    }
}

extension TextFontWeight {
    var nativeWeight: NSFont.Weight {
        switch self {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        }
    }
}

struct TextStyleControls: View {
    @ObservedObject private var localization = AppLocalization.shared
    let title: String
    @Binding var style: TextStyle?
    let defaultSize: Double
    var defaultWeight: TextFontWeight = .regular
    let identifierPrefix: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.text(title)).font(.system(size: 12, weight: .medium))
                Spacer()
                PanelIconButton(symbol: "arrow.counterclockwise", label: L10n.text("Reset ") + title.lowercased(),
                    identifier: identifierPrefix + "-reset", enabled: style != nil) { style = nil }
                    .frame(width: 22, height: 22)
            }
            FontFamilyControl(selection: family, identifier: identifierPrefix + "-family")
                .frame(maxWidth: .infinity).frame(height: 26)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text("Size")).font(.system(size: 10)).foregroundStyle(.secondary)
                    FontSizeControl(selection: fontSize, identifier: identifierPrefix + "-size")
                        .frame(width: 82, height: 25)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text("Weight")).font(.system(size: 10)).foregroundStyle(.secondary)
                    FontWeightControl(selection: fontWeight, identifier: identifierPrefix + "-weight")
                        .frame(maxWidth: .infinity).frame(height: 25)
                }
            }
            ColorPresetPicker(title: L10n.text("Font color"), selection: color, identifierPrefix: identifierPrefix + "-color")
        }.accessibilityIdentifier(identifierPrefix)
    }

    private var family: Binding<String?> {
        Binding(get: { style?.family }, set: { value in
            guard value != style?.family else { return }
            var updated = style ?? TextStyle(); updated.family = value; style = updated
        })
    }
    private var fontSize: Binding<Double> {
        Binding(get: { style?.size ?? defaultSize }, set: { value in
            guard value != (style?.size ?? defaultSize) else { return }
            var updated = style ?? TextStyle(); updated.size = value; style = updated
        })
    }
    private var fontWeight: Binding<TextFontWeight> {
        Binding(get: { style?.weight ?? defaultWeight }, set: { value in
            guard value != (style?.weight ?? defaultWeight) else { return }
            var updated = style ?? TextStyle(); updated.weight = value; style = updated
        })
    }
    private var color: Binding<Color> {
        Binding(get: { TextStyleResolver.color(style?.color) ?? Color(nsColor: .labelColor) },
            set: { value in
                guard let color = TextStyleResolver.connectionColor(NSColor(value)), color != style?.color else { return }
                var updated = style ?? TextStyle()
                updated.color = color
                style = updated
            })
    }
}

private struct FontFamilyControl: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    @Binding var selection: String?
    @Environment(\.isEnabled) private var enabled
    let identifier: String
    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }
    func makeNSView(context: Context) -> NSComboBox {
        let control = NSComboBox()
        control.addItems(withObjectValues: ["System"] + TextStyleResolver.families)
        control.completes = true; control.numberOfVisibleItems = 12
        control.font = .systemFont(ofSize: 12)
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.delegate = context.coordinator
        updateNSView(control, context: context)
        return control
    }
    func updateNSView(_ control: NSComboBox, context: Context) {
        context.coordinator.selection = $selection
        let system = L10n.text("System")
        if control.itemObjectValue(at: 0) as? String != system {
            control.removeItem(at: 0); control.insertItem(withObjectValue: system, at: 0)
        }
        let value = selection ?? system
        if control.currentEditor() == nil, control.stringValue != value { control.stringValue = value }
        control.isEnabled = enabled
        control.identifier = NSUserInterfaceItemIdentifier(identifier)
        control.setAccessibilityIdentifier(identifier); control.setAccessibilityLabel(L10n.text("Font family"))
    }
    @MainActor final class Coordinator: NSObject, NSComboBoxDelegate {
        var selection: Binding<String?>
        init(selection: Binding<String?>) { self.selection = selection }
        func comboBoxSelectionDidChange(_ notification: Notification) {
            guard let control = notification.object as? NSComboBox,
                  let value = control.objectValueOfSelectedItem as? String else { return }
            selection.wrappedValue = control.indexOfSelectedItem == 0 ? nil : value
        }
        func controlTextDidEndEditing(_ notification: Notification) {
            guard let control = notification.object as? NSComboBox else { return }
            let value = control.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty || AppLocalization.shared.isSystemFontLabel(value) { selection.wrappedValue = nil }
            else if let family = TextStyleResolver.families.first(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) {
                selection.wrappedValue = family
            }
            control.stringValue = selection.wrappedValue ?? L10n.text("System")
        }
    }
}

private struct FontWeightControl: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    @Binding var selection: TextFontWeight
    @Environment(\.isEnabled) private var enabled
    let identifier: String
    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let control = NSPopUpButton()
        control.addItems(withTitles: TextFontWeight.allCases.map(\.displayName))
        control.font = .systemFont(ofSize: 12)
        control.target = context.coordinator; control.action = #selector(Coordinator.changed(_:))
        updateNSView(control, context: context)
        return control
    }
    func updateNSView(_ control: NSPopUpButton, context: Context) {
        for (index, weight) in TextFontWeight.allCases.enumerated() {
            control.item(at: index)?.title = L10n.text(weight.displayName)
        }
        context.coordinator.selection = $selection
        control.selectItem(at: TextFontWeight.allCases.firstIndex(of: selection) ?? 0)
        control.isEnabled = enabled
        control.identifier = NSUserInterfaceItemIdentifier(identifier)
        control.setAccessibilityIdentifier(identifier); control.setAccessibilityLabel(L10n.text("Font weight"))
    }
    @MainActor final class Coordinator: NSObject {
        var selection: Binding<TextFontWeight>
        init(selection: Binding<TextFontWeight>) { self.selection = selection }
        @objc func changed(_ control: NSPopUpButton) {
            guard TextFontWeight.allCases.indices.contains(control.indexOfSelectedItem) else { return }
            selection.wrappedValue = TextFontWeight.allCases[control.indexOfSelectedItem]
        }
    }
}

private struct FontSizeControl: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    @Binding var selection: Double
    @Environment(\.isEnabled) private var enabled
    let identifier: String
    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }
    func makeNSView(context: Context) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal; stack.alignment = .centerY; stack.spacing = 3
        let field = NSTextField()
        field.isBezeled = true; field.bezelStyle = .roundedBezel
        field.font = .systemFont(ofSize: 12); field.alignment = .right; field.usesSingleLineMode = true
        field.delegate = context.coordinator; stack.addArrangedSubview(field)
        let stepper = NSStepper()
        stepper.minValue = TextStyle.sizeRange.lowerBound; stepper.maxValue = TextStyle.sizeRange.upperBound
        stepper.increment = 1; stepper.target = context.coordinator; stepper.action = #selector(Coordinator.stepped(_:))
        stack.addArrangedSubview(stepper)
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        context.coordinator.field = field; context.coordinator.stepper = stepper
        updateNSView(stack, context: context)
        return stack
    }
    func updateNSView(_ control: NSStackView, context: Context) {
        context.coordinator.selection = $selection
        if let field = context.coordinator.field {
            if field.currentEditor() == nil { field.stringValue = context.coordinator.format(selection) }
            field.isEnabled = enabled; field.identifier = NSUserInterfaceItemIdentifier(identifier)
            field.setAccessibilityIdentifier(identifier); field.setAccessibilityLabel(L10n.text("Font size"))
        }
        context.coordinator.stepper?.doubleValue = selection
        context.coordinator.stepper?.isEnabled = enabled
        context.coordinator.stepper?.identifier = NSUserInterfaceItemIdentifier(identifier + "-stepper")
        context.coordinator.stepper?.setAccessibilityIdentifier(identifier + "-stepper")
        context.coordinator.stepper?.setAccessibilityLabel(L10n.text("Adjust font size"))
    }
    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var selection: Binding<Double>
        weak var field: NSTextField?
        weak var stepper: NSStepper?
        private let formatter: NumberFormatter = {
            let formatter = NumberFormatter(); formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 1; formatter.minimumFractionDigits = 0
            return formatter
        }()
        init(selection: Binding<Double>) { self.selection = selection }
        func format(_ value: Double) -> String { formatter.string(from: NSNumber(value: value)) ?? String(value) }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  let value = formatter.number(from: field.stringValue)?.doubleValue,
                  value.isFinite, TextStyle.sizeRange.contains(value) else { return }
            selection.wrappedValue = value; stepper?.doubleValue = value
        }
        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if let value = formatter.number(from: field.stringValue)?.doubleValue, value.isFinite {
                selection.wrappedValue = min(TextStyle.sizeRange.upperBound, max(TextStyle.sizeRange.lowerBound, value))
            }
            field.stringValue = format(selection.wrappedValue); stepper?.doubleValue = selection.wrappedValue
        }
        @objc func stepped(_ sender: NSStepper) {
            selection.wrappedValue = sender.doubleValue
            field?.stringValue = format(sender.doubleValue)
        }
    }
}

@MainActor
struct ColorPreset: Identifiable {
    let id: String
    let name: String
    let color: NSColor
    static let common: [ColorPreset] = [
        ColorPreset(id: "graphite", name: "Graphite", color: .darkGray),
        ColorPreset(id: "gray", name: "Gray", color: .systemGray),
        ColorPreset(id: "white", name: "White", color: .white),
        ColorPreset(id: "red", name: "Red", color: .systemRed),
        ColorPreset(id: "orange", name: "Orange", color: .systemOrange),
        ColorPreset(id: "yellow", name: "Yellow", color: .systemYellow),
        ColorPreset(id: "green", name: "Green", color: .systemGreen),
        ColorPreset(id: "teal", name: "Teal", color: .systemTeal),
        ColorPreset(id: "blue", name: "Blue", color: .systemBlue),
        ColorPreset(id: "purple", name: "Purple", color: .systemPurple),
        ColorPreset(id: "pink", name: "Pink", color: .systemPink),
        ColorPreset(id: "brown", name: "Brown", color: .systemBrown)
    ]
    func matches(_ color: NSColor) -> Bool {
        guard let left = self.color.usingColorSpace(.sRGB), let right = color.usingColorSpace(.sRGB) else { return false }
        return abs(left.redComponent - right.redComponent) < 0.005
            && abs(left.greenComponent - right.greenComponent) < 0.005
            && abs(left.blueComponent - right.blueComponent) < 0.005
    }
}

struct ColorPresetPicker: View {
    @ObservedObject private var localization = AppLocalization.shared
    let title: String
    @Binding var selection: Color
    let identifierPrefix: String
    @State private var advanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(L10n.text(title)).font(.system(size: 12, weight: .medium))
                Spacer()
                Circle().fill(selection).frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                Text(L10n.text(currentName)).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 6, verticalSpacing: 7) {
                ForEach(0..<((ColorPreset.common.count + 5) / 6), id: \.self) { row in
                    GridRow {
                        ForEach(Array(ColorPreset.common.dropFirst(row * 6).prefix(6))) { preset in
                    let selected = preset.matches(NSColor(selection))
                    Circle().fill(Color(nsColor: preset.color))
                        .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                        .padding(3).background(selected ? Color.accentColor.opacity(0.14) : Color.clear, in: Circle())
                        .overlay(Circle().stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                        .overlay(NativePropertyButton(identifier: identifierPrefix + "-" + preset.id,
                            label: title + " " + L10n.text(preset.name), selected: selected) { selection = Color(nsColor: preset.color) })
                        }
                    }
                }
            }
            HStack(spacing: 6) {
                NativePropertyButton(identifier: identifierPrefix + "-advanced", label: L10n.text("Advanced ") + title.lowercased(),
                    selected: advanced) { advanced.toggle() }.frame(width: 17, height: 17)
                    .overlay(Image(systemName: advanced ? "chevron.down" : "chevron.right").font(.system(size: 9)).allowsHitTesting(false))
                Text(L10n.text("Advanced color")).font(.system(size: 11)).foregroundStyle(.secondary)
                    .onTapGesture { advanced.toggle() }
            }
            if advanced {
                ColorPicker(L10n.text("Custom color"), selection: $selection, supportsOpacity: false)
                    .font(.system(size: 12)).accessibilityIdentifier(identifierPrefix + "-custom")
            }
        }.accessibilityIdentifier(identifierPrefix)
    }
    private var currentName: String {
        ColorPreset.common.first { $0.matches(NSColor(selection)) }?.name ?? "Custom"
    }
}
