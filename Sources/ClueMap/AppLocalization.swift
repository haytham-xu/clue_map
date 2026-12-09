import AppKit
import Combine
import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en", chinese = "zh-Hans"
    static let preferenceKey = "interfaceLanguage"
    var id: String { rawValue }
    var displayName: String { self == .english ? "English" : "中文" }
    var locale: Locale { Locale(identifier: rawValue) }
}

@MainActor final class AppLocalization: ObservableObject {
    static let shared = AppLocalization()
    @Published var language: AppLanguage = .english {
        didSet { scheduleSystemUIRefresh() }
    }
    private var scheduled = false
    private var observers: [NSObjectProtocol] = []
    private let systemMenuKeys: Set<String> = [
        "File", "Edit", "View", "Window", "Help", "About Clue Map", "Settings", "Settings…", "Settings...", "Preferences…",
        "Services", "Hide Clue Map", "Hide Others", "Show All", "Quit Clue Map", "Close Window", "Minimize", "Zoom",
        "Bring All to Front", "Enter Full Screen", "Exit Full Screen", "Toggle Full Screen", "Cut", "Copy", "Paste",
        "Paste and Match Style", "Delete", "Select All", "Undo", "Redo", "Find", "Find…", "Spelling and Grammar",
        "Substitutions", "Transformations", "Speech", "Start Speaking", "Stop Speaking", "Show Colors", "Show Fonts",
        "Emoji & Symbols", "Show Previous Tab", "Show Next Tab", "Move Tab to New Window", "Merge All Windows",
        "Show Tab Bar", "Hide Tab Bar", "Show All Tabs", "New Window", "Clue Map Help"
    ]
    private lazy var chinese: [String: String] = {
        guard let path = Self.bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "zh-Hans"),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] else { return [:] }
        return values
    }()
    static var bundle: Bundle {
        if let url = Bundle.main.url(forResource: "ClueMap_ClueMap", withExtension: "bundle"), let bundle = Bundle(url: url) { return bundle }
        return .module
    }
    private init() {
        for name in [NSMenu.didAddItemNotification, NSMenu.didChangeItemNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleSystemUIRefresh() }
            })
        }
    }
    func text(_ key: String) -> String { language == .english ? key : chinese[key] ?? key }
    func isSystemFontLabel(_ value: String) -> Bool {
        value.caseInsensitiveCompare("System") == .orderedSame || value == chinese["System"]
    }
    func format(_ key: String, arguments: [CVarArg]) -> String {
        String(format: text(key), locale: language.locale, arguments: arguments)
    }
    func scheduleSystemUIRefresh() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.refreshSystemUI()
        }
    }
    func refreshSystemUI() {
        let reverse = Dictionary(chinese.filter { systemMenuKeys.contains($0.key) }.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        func translateMenu(_ menu: NSMenu) {
            for item in menu.items {
                let key = reverse[item.title] ?? item.title
                let translated = systemMenuKeys.contains(key) ? text(key) : item.title
                if item.title != translated { item.title = translated }
                if let child = item.submenu { translateMenu(child) }
            }
        }
        if let menu = NSApp?.mainMenu { translateMenu(menu) }
        for window in NSApp?.windows ?? [] {
            let key = window.title == chinese["Card editor"] ? "Card editor" : reverse[window.title] ?? window.title
            if ["Settings", "Card editor"].contains(key) { window.title = text(key) }
        }
    }
}

enum L10n {
    @MainActor static func text(_ key: String) -> String { AppLocalization.shared.text(key) }
    @MainActor static func format(_ key: String, _ arguments: CVarArg...) -> String {
        AppLocalization.shared.format(key, arguments: arguments)
    }
    @MainActor static func count(_ number: Int, singular: String, plural: String) -> String {
        format("%d " + (number == 1 ? singular : plural), number)
    }
}
