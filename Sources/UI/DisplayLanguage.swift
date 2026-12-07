import SwiftUI

/// Interface preferences are independent of the region and language used for proofreading.
enum DisplayLanguage {
    static let preferenceKey = "displayLanguage"
    static let system = "system"
    static let didChange = Notification.Name("TextWarden.displayLanguageChanged")
    static let languages = [
        ("ar", "العربية"), ("arz", "العربية المصرية"), ("bn", "বাংলা"),
        ("de", "Deutsch"), ("en", "English"), ("es", "Español"),
        ("fa", "فارسی"), ("fil", "Filipino"), ("fr", "Français"),
        ("ha", "Hausa"), ("hi", "हिन्दी"), ("id", "Bahasa Indonesia"),
        ("it", "Italiano"), ("ja", "日本語"), ("mr", "मराठी"),
        ("ms", "Bahasa Melayu"), ("nl", "Nederlands"), ("pcm", "Naijá"),
        ("pt-BR", "Português do Brasil"), ("pt-PT", "Português de Portugal"), ("ru", "Русский"),
        ("sw", "Kiswahili"), ("te", "తెలుగు"), ("th", "ไทย"),
        ("uk", "Українська"), ("ur", "اردو"), ("vi", "Tiếng Việt"),
        ("zh-Hans", "简体中文"),
    ].map { SupportedLanguage(localeIdentifier: $0.0, nativeName: $0.1) }
        .sorted { $0.englishName < $1.englishName }

    private static let supported = ["en"] + languages.map(\.code).filter { $0 != "en" }
    private static let systemLanguage = resolve(system, preferred: Bundle.main.preferredLocalizations)

    static func resolve(_ selection: String, preferred: [String]) -> String {
        if supported.contains(selection) { return selection }
        return Bundle.preferredLocalizations(from: supported, forPreferences: preferred).first ?? "en"
    }

    static var current: String {
        guard let selection = UserDefaults.standard.string(forKey: preferenceKey), supported.contains(selection) else { return systemLanguage }
        return selection
    }

    static var formattingLocale: Locale {
        guard let code = UserDefaults.standard.string(forKey: preferenceKey), supported.contains(code) else { return .autoupdatingCurrent }
        return Locale(identifier: code == "arz" ? "ar-EG" : code)
    }

    private static let bundles = Dictionary(uniqueKeysWithValues: languages.compactMap { language -> (String, Bundle)? in
        guard let url = Bundle.main.url(forResource: language.code, withExtension: "lproj"),
              let bundle = Bundle(url: url) else { return nil }
        return (language.code, bundle)
    })

    /// Look up a known UI label without changing its persisted value or navigation identifier.
    static func text(_ key: String, in code: String = current) -> String {
        bundles[code]?.localizedString(forKey: key, value: key, table: nil) ?? key
    }

    static func formatted(_ value: String.LocalizationValue, in code: String = current) -> String {
        String(localized: value, bundle: bundles[code] ?? .main, locale: Locale(identifier: code))
    }

    static func helpPage(in code: String) -> URL? {
        guard let url = Bundle.main.url(forResource: "TextWarden", withExtension: "help") else { return nil }
        return Bundle(url: url)?.url(forResource: "index", withExtension: "html", subdirectory: nil, localization: code)
    }

    static func direction(for code: String) -> LayoutDirection {
        ["ar", "arz", "fa", "ur"].contains(code) ? .rightToLeft : .leftToRight
    }

    static func select(_ code: String, in defaults: UserDefaults = .standard) {
        // Changing layout direction can replace the view that anchors the native picker menu.
        RunLoop.main.perform(inModes: [.default]) {
            guard code != (defaults.string(forKey: preferenceKey) ?? system) else { return }
            defaults.set(code, forKey: preferenceKey)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }
}

/// Standalone AppKit panels each own a separate SwiftUI environment.
struct LocalizedRoot<Content: View>: View {
    @AppStorage(DisplayLanguage.preferenceKey) private var selection = DisplayLanguage.system
    let content: Content

    var body: some View {
        let code = DisplayLanguage.resolve(selection, preferred: Bundle.main.preferredLocalizations)
        content
            .environment(\.locale, Locale(identifier: code))
            .environment(\.layoutDirection, DisplayLanguage.direction(for: code))
    }
}

struct DisplayLanguagePicker: View {
    static let proofreadingHint: LocalizedStringKey = "Harper checks English only. For other writing languages, choose LanguageTool in Settings → Grammar and connect a server that supports your language."

    @AppStorage(DisplayLanguage.preferenceKey) private var selection = DisplayLanguage.system
    var body: some View {
        Picker(selection: Binding(get: { selection }, set: { DisplayLanguage.select($0) })) {
            Text("Follow macOS").tag(DisplayLanguage.system)
            ForEach(DisplayLanguage.languages) { language in
                Text(verbatim: language.pickerLabel).tag(language.code)
            }
        } label: {
            Label("Display language", systemImage: "globe")
        }
        .accessibilityLabel("Display language")
    }
}
