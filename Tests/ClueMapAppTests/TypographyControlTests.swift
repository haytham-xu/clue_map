import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct TypographyControlTests {
    @Test func resolverPreservesRoleDefaultsAndScalesExplicitSubroles() throws {
        let ordinary = TextStyleResolver.nativeFont(nil, size: 13, weight: .semibold)
        let original = NSFont.systemFont(ofSize: 13, weight: .semibold)
        #expect(ordinary.fontName == original.fontName && ordinary.pointSize == original.pointSize)
        let monospace = TextStyleResolver.nativeFont(nil, size: 15, monospaced: true)
        #expect(monospace.fontName == NSFont.monospacedSystemFont(ofSize: 15, weight: .regular).fontName)
        let style = TextStyle(size: 32, weight: .bold)
        let smaller = TextStyleResolver.nativeFont(style, size: 11, scale: 0.5, sizeMultiplier: 0.75)
        #expect(smaller.pointSize == 12)
        #expect(smaller.fontName == NSFont.systemFont(ofSize: 12, weight: .bold).fontName)
        let inherited = TextStyleResolver.nativeFont(TextStyle(weight: .light), size: 11, scale: 2, sizeMultiplier: 0.75)
        #expect(inherited.pointSize == 22, "The original role size is not multiplied when the user did not set a size")
    }

    @Test func installedFamilyUsesNativeFontAndMissingFamilyFallsBack() throws {
        let family = try #require(TextStyleResolver.families.first { !$0.hasPrefix(".") })
        let selected = TextStyleResolver.nativeFont(TextStyle(family: family, size: 24), size: 13)
        #expect(selected.pointSize == 24 && selected.familyName?.caseInsensitiveCompare(family) == .orderedSame)
        let missing = TextStyleResolver.nativeFont(TextStyle(family: "Clue Map nonexistent test family", size: 20, weight: .medium), size: 13)
        #expect(missing.fontName == NSFont.systemFont(ofSize: 20, weight: .medium).fontName)
        #expect(missing.pointSize == 20)
    }

    @Test func nativeTypographyControlsChangeOnlyStylesAndResetDefaults() async throws {
        let box = StyleBox()
        let host = NSHostingView(rootView: TypographyHost(box: box))
        let window = window(host, height: 190)
        defer { window.close() }
        try await settle(host)
        let family = try #require(views(NSComboBox.self, in: host).first { $0.identifier?.rawValue == "test-font-family" })
        let size = try #require(views(NSTextField.self, in: host).first { $0.identifier?.rawValue == "test-font-size" })
        let weight = try #require(views(NSPopUpButton.self, in: host).first { $0.identifier?.rawValue == "test-font-weight" })
        #expect(box.style == nil && size.stringValue == "15" && family.stringValue == "System")
        size.stringValue = "24"
        size.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: size))
        weight.selectItem(withTitle: TextFontWeight.bold.displayName)
        weight.sendAction(weight.action, to: weight.target)
        try await settle(host)
        #expect(box.style?.size == 24 && box.style?.weight == .bold && box.style?.family == nil)
        let selectedFamily = try #require(TextStyleResolver.families.first { !$0.hasPrefix(".") })
        let index = try #require(TextStyleResolver.families.firstIndex(of: selectedFamily)) + 1
        family.selectItem(at: index)
        family.delegate?.comboBoxSelectionDidChange?(Notification(name: NSComboBox.selectionDidChangeNotification, object: family))
        try await settle(host)
        #expect(box.style?.family == selectedFamily && box.style?.size == 24 && box.style?.weight == .bold)
        let reset = try #require(views(NSButton.self, in: host).first { $0.identifier?.rawValue == "test-font-reset" })
        reset.performClick(nil)
        try await settle(host)
        #expect(box.style == nil && family.stringValue == "System" && size.stringValue == "15")
    }

    @Test func fontSizeRejectsPartialInvalidValuesAndClampsOnCommit() async throws {
        let box = StyleBox()
        let host = NSHostingView(rootView: TypographyHost(box: box))
        let window = window(host, height: 190)
        defer { window.close() }
        try await settle(host)
        let size = try #require(views(NSTextField.self, in: host).first { $0.identifier?.rawValue == "test-font-size" })
        size.stringValue = "-12"
        size.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: size))
        #expect(box.style == nil)
        size.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: size))
        #expect(box.style?.size == TextStyle.sizeRange.lowerBound)
        size.stringValue = "400"
        size.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: size))
        #expect(box.style?.size == TextStyle.sizeRange.upperBound)
        size.stringValue = "invalid"
        size.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: size))
        #expect(box.style?.size == TextStyle.sizeRange.upperBound)
    }

    @Test func unchangedNativeControlsPreserveInheritedAndPartialStyles() async throws {
        let styles: [TextStyle?] = [nil, TextStyle(), TextStyle(weight: .bold)]
        for initialStyle in styles {
            for defaultSize in [14.0, 26.0] {
                let box = StyleBox()
                box.style = initialStyle
                let host = NSHostingView(rootView: TypographyHost(box: box, defaultSize: defaultSize, defaultWeight: .semibold))
                let window = window(host, height: 190)
                defer { window.close() }
                try await settle(host)
                let family = try #require(views(NSComboBox.self, in: host).first { $0.identifier?.rawValue == "test-font-family" })
                let size = try #require(views(NSTextField.self, in: host).first { $0.identifier?.rawValue == "test-font-size" })
                let weight = try #require(views(NSPopUpButton.self, in: host).first { $0.identifier?.rawValue == "test-font-weight" })

                #expect(window.makeFirstResponder(family))
                #expect(window.makeFirstResponder(nil))
                family.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: family))
                #expect(box.style == initialStyle, "Blurring the inherited System family must not create a style")
                #expect(window.makeFirstResponder(size))
                #expect(window.makeFirstResponder(nil))
                size.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: size))
                #expect(box.style == initialStyle, "Blurring an unchanged size must retain inheritance in every role")
                weight.sendAction(weight.action, to: weight.target)
                try await settle(host)
                #expect(box.style == initialStyle, "Selecting the current weight must preserve absent attributes")
                #expect(TextStyleResolver.nativeFont(box.style, size: 14).pointSize == 14)
                #expect(TextStyleResolver.nativeFont(box.style, size: 26).pointSize == 26)
            }
        }
    }

    @Test func palettePreservesCustomColorsAndOnlyShowsAdvancedWellOnRequest() async throws {
        let custom = NSColor(srgbRed: 0.23, green: 0.45, blue: 0.65, alpha: 1)
        let box = ColorBox(color: Color(nsColor: custom))
        let host = NSHostingView(rootView: PaletteHost(box: box))
        let window = window(host, height: 240)
        defer { window.close() }
        try await settle(host)
        #expect(views(NSColorWell.self, in: host).isEmpty)
        let initial = try #require(NSColor(box.color).usingColorSpace(.sRGB))
        #expect(abs(initial.redComponent - custom.redComponent) < 0.001 && abs(initial.blueComponent - custom.blueComponent) < 0.001)
        for preset in ColorPreset.common {
            #expect(views(NSButton.self, in: host).contains { $0.identifier?.rawValue == "test-color-" + preset.id })
        }
        let blue = try #require(views(NSButton.self, in: host).first { $0.identifier?.rawValue == "test-color-blue" })
        blue.performClick(nil); try await settle(host)
        #expect(ColorPreset.common.first { $0.id == "blue" }?.matches(NSColor(box.color)) == true)
        let advanced = try #require(views(NSButton.self, in: host).first { $0.identifier?.rawValue == "test-color-advanced" })
        advanced.performClick(nil); try await settle(host)
        #expect(!views(NSColorWell.self, in: host).isEmpty)
        advanced.performClick(nil); try await settle(host)
        #expect(views(NSColorWell.self, in: host).isEmpty)
        #expect(ColorPreset.common.first { $0.id == "blue" }?.matches(NSColor(box.color)) == true)
    }

    private final class StyleBox: ObservableObject { @Published var style: TextStyle? }
    private final class ColorBox: ObservableObject {
        @Published var color: Color
        init(color: Color) { self.color = color }
    }
    private struct TypographyHost: View {
        @ObservedObject var box: StyleBox
        var defaultSize: Double = 15
        var defaultWeight: TextFontWeight = .regular
        var body: some View {
            TextStyleControls(title: "Text font", style: $box.style, defaultSize: defaultSize,
                defaultWeight: defaultWeight, identifierPrefix: "test-font").padding(12)
        }
    }
    private struct PaletteHost: View {
        @ObservedObject var box: ColorBox
        var body: some View { ColorPresetPicker(title: "Color", selection: $box.color, identifierPrefix: "test-color").padding(12) }
    }
    private func window(_ host: NSView, height: CGFloat) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 310, height: height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        return window
    }
    private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(80)); view.layoutSubtreeIfNeeded()
    }
    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }
}
