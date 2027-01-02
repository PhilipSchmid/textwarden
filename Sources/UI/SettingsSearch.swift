import AppKit
import KeyboardShortcuts
import SwiftUI

struct SettingsSearchItem: Identifiable, Hashable {
    let page: SettingsTab
    let section: String
    let title: String
    let keywords: String
    let anchor: String
    let prerequisite: String?
    var id: String {
        "\(page.rawValue):\(anchor)"
    }

    var destination: String {
        prerequisite ?? anchor
    }

    var displayTitle: String {
        // User dictionary entries, websites and application names are literal search results.
        anchor == title ? DisplayLanguage.text(title) : title
    }

    var searchDetail: String {
        guard let prerequisite else { return DisplayLanguage.text(section) }
        let hint: String = switch prerequisite {
        case "Grammar engine": section == "LanguageTool" || title == "Writing language" ? "Requires LanguageTool" : "Requires Harper"
        case "Writing language": "Choose English or Automatic"
        default: DisplayLanguage.formatted("Requires \(DisplayLanguage.text(prerequisite))")
        }
        return "\(DisplayLanguage.text(section)) · \(DisplayLanguage.text(hint))"
    }

    init(
        _ page: SettingsTab,
        _ section: String,
        _ title: String,
        _ keywords: String = "",
        anchor: String? = nil,
        prerequisite: String? = nil
    ) {
        self.page = page
        self.section = section
        self.title = title
        self.keywords = keywords
        self.anchor = anchor ?? title
        self.prerequisite = prerequisite
    }

    static func matches(_ items: [Self], query: String, locale: Locale = .current) -> [Self] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return [] }
        func contains(_ text: String, _ term: String) -> Bool {
            text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
        }
        return items.compactMap { item -> (Self, Int)? in
            if item.anchor.hasPrefix("app-underlines:") {
                guard terms.contains(where: { contains(item.keywords, $0) }) else { return nil }
            }
            let context = [item.title, item.displayTitle, item.section, DisplayLanguage.text(item.section), item.page.label.title, DisplayLanguage.text(item.page.label.title), item.keywords, DisplayLanguage.text(item.keywords)].joined(separator: " ")
            guard terms.allSatisfy({ contains(context, $0) }) else { return nil }
            let score = terms.filter { contains(item.displayTitle, $0) || contains(item.title, $0) }.count
            return (item, score)
        }
        .sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.title.localizedStandardCompare($1.0.title) == .orderedAscending
        }
        .map(\.0)
    }

    @MainActor
    static func catalog(preferences: UserPreferences, words: Set<String>, writing: WritingConnection) -> [Self] {
        let languageTool = preferences.selectedGrammarEngine == .languageTool
        let engineRequired = languageTool ? nil : "Grammar engine"
        let punctuationRequired = languageTool ? "Grammar engine" : (preferences.enabledCategories.contains("Punctuation") ? nil : "Punctuation")
        let underlinesRequired = preferences.showUnderlines ? nil : "Show error underlines"
        let readabilityRequired = preferences.readabilityEnabled ? nil : "Enable Readability Analysis"
        let styleRequired = preferences.enableStyleChecking ? nil : "Enable AI Style Suggestions"
        // Translate each catalog key before combining the search terms.
        let themeKeywords = ["System Light Dark appearance mode", "Sketch Pad"]
            .flatMap { [$0, DisplayLanguage.text($0)] }.joined(separator: " ")
        var items: [Self] = [
            .init(.general, "General", "Display language", "language interface translation macOS"),
            .init(.general, "Text checking", "TextWarden status", "global pause resume grammar checking spelling style suggestions " + PauseDuration.allCases.map(\.rawValue).joined(separator: " ")),
            .init(.general, "Text checking", "Launch at login", "startup automatically"),
            .init(.general, "Permissions", "Accessibility", "permission granted request open accessibility settings system privacy security"),
            .init(.appearance, "Suggestion Popover", "Popover position", UserPreferences.suggestionPositions.joined(separator: " ")),
            .init(.appearance, "Suggestion Popover", "Show on hover"),
            .init(.appearance, "Suggestion Popover", "Text size", "font size"),
            .init(.appearance, "Color Scheme", "Settings theme", themeKeywords),
            .init(.appearance, "Color Scheme", "Overlay theme", "System Light Dark popover indicator"),
            .init(.appearance, "Underlines", "Show error underlines"),
            .init(.appearance, "Underlines", "Thickness", "line width", prerequisite: underlinesRequired),
            .init(.appearance, "Underlines", "Hide when errors exceed", "threshold maximum", prerequisite: underlinesRequired),
            .init(.appearance, "Floating Indicator", "Default indicator position", UserPreferences.indicatorPositions.joined(separator: " ")),
            .init(.appearance, "Floating Indicator", "Always show indicator", "capsule"),
            .init(.appearance, "Floating Indicator", "Hover delay", "milliseconds"),
            .init(.shortcuts, "Keyboard Shortcuts", "Enable keyboard shortcuts", "hotkeys"),
            .init(.shortcuts, "Global Shortcuts", "Toggle TextWarden", "hotkey key binding"),
            .init(.shortcuts, "Global Shortcuts", "Fix All Grammar Errors", "hotkey key binding"),
            .init(.shortcuts, "Feature Shortcuts", "Show Grammar Suggestions", "hotkey key binding"),
            .init(.shortcuts, "Feature Shortcuts", "Show Style Suggestions", "hotkey key binding"),
            .init(.shortcuts, "Feature Shortcuts", "Show AI Compose", "hotkey key binding"),
            .init(.shortcuts, "Feature Shortcuts", "Show Readability", "hotkey key binding"),
            .init(.shortcuts, "Feature Shortcuts", "Run Style Check", "hotkey key binding"),
            .init(.shortcuts, "Feature Shortcuts", "Quick Rewrite Selected Text", "hotkey key binding"),
            .init(.shortcuts, "Suggestion Popover", "Accept Suggestion", "hotkey key binding"),
            .init(.shortcuts, "Suggestion Popover", "Dismiss Popover", "hotkey key binding"),
            .init(.shortcuts, "Suggestion Popover", "Previous Suggestion", "hotkey key binding"),
            .init(.shortcuts, "Suggestion Popover", "Next Suggestion", "hotkey key binding"),
            .init(.shortcuts, "Quick Apply", "Choose by Number", "hotkey key binding"),
            .init(.grammar, "Grammar engine", "Grammar engine", "Harper LanguageTool offline server multilingual proofreading"),
            .init(.grammar, "Grammar engine", "Compare grammar engines", "Harper LanguageTool speed accuracy ratings setup ease complexity memory footprint resources"),
            .init(.grammar, "LanguageTool", "Server address", "URL endpoint save address \(preferences.languageToolEndpoint)", prerequisite: engineRequired),
            .init(.grammar, "LanguageTool", "Maximum document size", "size per request characters local limit", prerequisite: engineRequired),
            .init(.grammar, "LanguageTool", "Local server setup", "install start Homebrew guide", prerequisite: engineRequired),
            .init(.grammar, "LanguageTool", "Test connection", "server status check", prerequisite: engineRequired),
            .init(.grammar, "Language preferences", "Writing language", "automatic LanguageTool \(preferences.languageToolLanguage) \(Locale.current.localizedString(forIdentifier: preferences.languageToolLanguage) ?? "")", prerequisite: engineRequired),
            .init(.grammar, "Language preferences", "English dialect", UserPreferences.availableDialects.joined(separator: " "), prerequisite: languageTool && !["", LanguageToolConfiguration.defaultLanguage, "en"].contains(preferences.languageToolLanguage) ? "Writing language" : nil),
            .init(.grammar, "Language preferences", "Ignore selected languages", "detection"),
            .init(.grammar, "Language preferences", "Languages to ignore", UserPreferences.availableLanguages.map { "\($0.englishName) \($0.nativeName) \($0.code)" }.joined(separator: " "), prerequisite: preferences.enableLanguageDetection ? nil : "Ignore selected languages"),
            .init(.grammar, "Grammar Categories", "Grammar categories", "enable all disable all filters"),
            .init(.grammar, "Punctuation", "Oxford comma", "Harper", prerequisite: punctuationRequired),
            .init(.grammar, "Punctuation", "Ellipsis formatting", "Harper", prerequisite: punctuationRequired),
            .init(.grammar, "Punctuation", "Unclosed quotes", "Harper", prerequisite: punctuationRequired),
            .init(.grammar, "Punctuation", "Dash usage", "Harper", prerequisite: punctuationRequired),
            .init(.grammar, "Grammar Categories", "Ignored rules", "re-enable clear all"),
            .init(.dictionary, "Predefined Wordlists", "Internet Abbreviations"),
            .init(.dictionary, "Predefined Wordlists", "Gen Z Slang"),
            .init(.dictionary, "Predefined Wordlists", "IT & Tech Terminology"),
            .init(.dictionary, "Predefined Wordlists", "Brand & Company Names"),
            .init(.dictionary, "Predefined Wordlists", "Person Names (First Names)"),
            .init(.dictionary, "Predefined Wordlists", "Surnames (Last Names)"),
            .init(.dictionary, "System Dictionary", "Import macOS learned words"),
            .init(.dictionary, "Custom Dictionary", "Add new word", "vocabulary spelling"),
            .init(.dictionary, "Ignored Words", "Ignored words", "dismissed errors clear all"),
            .init(.style, "Readability", "Enable Readability Analysis", "score complexity"),
            .init(.style, "Readability", "Target Audience", UserPreferences.targetAudienceOptions.joined(separator: " "), prerequisite: readabilityRequired),
            .init(.style, "Readability", "Show complexity underlines", "violet dashed sentences", prerequisite: readabilityRequired),
            .init(.writingProviders, "Connection", "Writing provider", "Apple Intelligence Foundation Models status OpenAI Anthropic Claude xAI Grok OpenRouter Ollama vLLM local server API key model"),
            .init(.writingProviders, "Usage", writing.provider.customServer ? "Monthly usage" : "Monthly allowance", "budget cost spending tokens billing"),
            .init(.style, "AI Style Suggestions", "Enable AI Style Suggestions", "Apple Intelligence AI Compose"),
            .init(.style, "AI Style Suggestions", "Writing style", UserPreferences.writingStyles.joined(separator: " "), prerequisite: styleRequired),
            .init(.style, "AI Style Suggestions", "Creativity", "Consistent Balanced Creative temperature", prerequisite: styleRequired),
            .init(.diagnostics, "Diagnostics", "Runtime health", "status recovery accessibility"),
            .init(.diagnostics, "Diagnostics", "Session information", "uptime started"),
            .init(.diagnostics, "Diagnostics", "Export diagnostics", "zip package support privacy provider"),
            .init(.diagnostics, "Resource Monitoring", "System resource usage", "CPU memory log volume time range 15m 1h 1d 7d 30d"),
            .init(.diagnostics, "Debug Overlays", "Show Text Field Bounds"),
            .init(.diagnostics, "Debug Overlays", "Show CGWindow Coordinates"),
            .init(.diagnostics, "Debug Overlays", "Show Cocoa Coordinates"),
            .init(.diagnostics, "Debug Overlays", "Show Character Position Markers"),
            .init(.diagnostics, "Reset Options", "Reset All Settings"),
            .init(.diagnostics, "Reset Options", "Clear Custom Dictionary"),
            .init(.diagnostics, "Reset Options", "Clear Ignored Rules"),
            .init(.diagnostics, "Reset Options", "Clear Ignored Error Texts"),
            .init(.diagnostics, "Reset Options", "Reset Milestones"),
            .init(.diagnostics, "Logging", "Log level", LogLevel.allCases.map(\.rawValue).joined(separator: " ")),
            .init(.diagnostics, "Logging", "Enable file logging"),
            .init(.diagnostics, "Logging", "Log file location", "choose location open finder reset default", prerequisite: Logger.fileLoggingEnabled ? nil : "Enable file logging"),
            .init(.statistics, "Statistics", "Time period", TimeRange.allCases.map(\.rawValue).joined(separator: " ")),
            .init(.statistics, "Statistics", "Reset statistics", "usage history"),
            .init(.about, "Updates", "Version", "copy build number"),
            .init(.about, "Updates", "Automatically check for updates on launch"),
            .init(.about, "Updates", "Include experimental releases", "beta"),
            .init(.about, "Updates", "Check for updates"),
            .init(.about, "Help & Resources", "Replay tutorial", "onboarding help"),
            .init(.about, "Help & Resources", "View on GitHub"),
            .init(.about, "Help & Resources", "View license", "Apache"),
            .init(.about, "Help & Resources", "Report an issue"),
            .init(.about, "Help & Resources", "Support TextWarden", "buy me a coffee"),
            .init(.applications, "Applications", "Pause another app", "exclusions pause until resumed safe trial"),
            .init(.applications, "Supported Applications", "Show underlines for an app", "per application more options"),
            .init(.websites, "Website Rules", "Add website", "disable pause domain page URL wildcard exclude"),
            .init(.browser, "Browser Extensions", "Google Chrome", "install extension setup connection reconnect"),
            .init(.browser, "Browser Extensions", "Brave", "install extension setup connection reconnect"),
            .init(.browser, "Browser Extensions", "Firefox", "install extension setup connection reconnect"),
            .init(.browser, "Browser Extensions", "Zen", "install extension setup connection reconnect"),
            .init(.browser, "Browser Extensions", "Safari", "install extension setup connection reconnect"),
        ]
        if writing.provider != .apple {
            items.append(Self(.writingProviders, "Connection", "Test connection", "verify generation style review"))
            items.append(Self(.writingProviders, "Automatic review", "Automatic review", "background paragraphs"))
            items.append(Self(.writingProviders, "Automatic review", "Daily review limit", "maximum per day"))
        }
        let categories = [
            ("Spelling", "Spelling"),
            ("Typos", "Typo"),
            ("Grammar", "Grammar"),
            ("Word Order", "WordOrder"),
            ("Agreement", "Agreement"),
            ("Punctuation", "Punctuation"),
            ("Capitalization", "Capitalization"),
            ("Style", "Style"),
            ("Enhancement", "Enhancement"),
            ("Redundancy", "Redundancy"),
            ("Repetition", "Repetition"),
            ("Word Choice", "WordChoice"),
            ("Usage", "Usage"),
            ("Eggcorns", "Eggcorn"),
            ("Malapropisms", "Malapropism"),
            ("Formatting", "Formatting"),
            ("Boundary Errors", "BoundaryError"),
            ("Regionalism", "Regionalism"),
            ("Nonstandard", "Nonstandard"),
            ("Miscellaneous", "Miscellaneous"),
        ]
        for (title, category) in categories {
            let available = !languageTool || LanguageToolClient.supportedCategories.contains(category)
            items.append(Self(.grammar, "Grammar Categories", title, category, prerequisite: available ? nil : "Grammar engine"))
        }
        for index in KeyboardShortcuts.Name.quickApplyShortcuts.indices {
            items.append(Self(.shortcuts, "Quick Apply", DisplayLanguage.formatted("Apply Suggestion \(index + 1)"), "hotkey keyboard binding", anchor: "Apply Suggestion \(index + 1)"))
        }
        items += preferences.disabledWebsites.map { Self(.websites, "Website Rules", $0, "pause domain URL", anchor: "site:\($0)") }
        items += words.map { Self(.dictionary, "Custom Dictionary", $0, "word vocabulary", anchor: "word:\($0)") }
        items += preferences.ignoredErrorTexts.map { Self(.dictionary, "Ignored Words", $0, anchor: "ignored:\($0)") }
        items += preferences.ignoredRules.map { Self(.grammar, "Ignored Rules", $0, $0.replacingOccurrences(of: "_", with: " "), anchor: "rule:\($0)") }
        return items
    }

    static func applications(_ bundleIDs: Set<String>) -> [Self] {
        var items: [Self] = []
        for id in bundleIDs {
            guard let url = ApplicationSettingsView.installedURL(for: id) else { continue }
            let name = FileManager.default.displayName(atPath: url.path)
            items.append(Self(.applications, "Applications", name, "\(id) pause exclude", anchor: "app:\(id)"))
            if AppRegistry.shared.policy(for: id) == .supported {
                items.append(Self(.applications, "Per-app Underlines", DisplayLanguage.formatted("Show underlines in \(name)"), "\(name) \(id)", anchor: "app-underlines:\(id)"))
            }
            if id == "com.vivaldi.Vivaldi" {
                items.append(Self(.browser, "Browser Extensions", "Vivaldi", "install extension setup connection reconnect"))
            }
        }
        return items
    }
}

extension EnvironmentValues {
    @Entry var settingsDestination: String?
}

private struct SettingsScrollTarget: NSViewRepresentable {
    final class Marker: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                scrollToVisible(bounds.insetBy(dx: 0, dy: -12))
            }
        }
    }

    func makeNSView(context _: Context) -> Marker {
        let marker = Marker()
        marker.identifier = NSUserInterfaceItemIdentifier("settings.searchTarget")
        return marker
    }

    func updateNSView(_: Marker, context _: Context) {}
}

private struct SettingsAnchor: ViewModifier {
    let name: String
    @Environment(\.settingsDestination) private var destination
    @FocusState private var focused: Bool
    @AccessibilityFocusState private var accessibilityFocused: Bool

    func body(content: Content) -> some View {
        Group {
            if destination == name {
                content
                    .background { SettingsScrollTarget() }
                    .overlay {
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .focusable()
                    .focused($focused)
                    .accessibilityFocused($accessibilityFocused)
                    .onAppear {
                        focused = true
                        accessibilityFocused = true
                    }
            } else {
                content
            }
        }
    }
}

extension View {
    func settingAnchor(_ name: String) -> some View {
        modifier(SettingsAnchor(name: name)).id(name)
    }
}
