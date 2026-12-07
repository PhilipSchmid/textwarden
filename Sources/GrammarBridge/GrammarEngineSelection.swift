import Foundation

enum GrammarEngineSelection: String, CaseIterable {
    case harper = "Harper"
    case languageTool = "LanguageTool"
}

extension Notification.Name {
    static let grammarEngineSettingsChanged = Notification.Name("TextWarden.grammarEngineSettingsChanged")
}

/// A snapshot of the user's choices for one LanguageTool request.
struct LanguageToolProfile: Sendable {
    let configuration: LanguageToolConfiguration?
    private let excludedLanguages: [String]
    private let abbreviations, slang, terminology, brands, names, surnames: Bool

    @MainActor init(_ preferences: UserPreferencesProviding, region: String? = Locale.current.region?.identifier) {
        let override = preferences.languageToolLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        let english = Self.englishVariant(for: preferences.selectedDialect)
        var config = LanguageToolConfiguration(endpointString: preferences.languageToolEndpoint,
                                               language: override == "en" ? english : override,
                                               timeout: LanguageToolConfiguration.defaultTimeout,
                                               characterLimit: preferences.languageToolCharacterLimit)
        if config?.language == LanguageToolConfiguration.defaultLanguage {
            // Detection supplies a language, but spelling may require a regional dictionary.
            let german = ["AT": "de-AT", "CH": "de-CH"][region ?? ""] ?? "de-DE"
            let portuguese = ["BR": "pt-BR", "AO": "pt-AO", "MZ": "pt-MZ"][region ?? ""] ?? "pt-PT"
            config?.preferredVariants = [english, german, portuguese]
        }
        let prefix = LanguageToolClient.lintIdPrefix + "::"
        config?.disabledRules = preferences.ignoredRules.filter { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }.sorted()
        config?.disabledCategories = LanguageToolClient.categories.compactMap { id, category in
            preferences.enabledCategories.contains(category) ? nil : id
        }.sorted()
        configuration = config
        excludedLanguages = preferences.enableLanguageDetection ? Array(preferences.excludedLanguages) : []
        abbreviations = preferences.enableInternetAbbreviations
        slang = preferences.enableGenZSlang
        terminology = preferences.enableITTerminology
        brands = preferences.enableBrandNames
        names = preferences.enablePersonNames
        surnames = preferences.enableLastNames
    }

    static func englishVariant(for dialect: String) -> String {
        switch dialect {
        case "British", "Indian": "en-GB"
        case "Canadian": "en-CA"
        case "Australian": "en-AU"
        default: "en-US"
        }
    }

    func analyze(_ text: String, client: LanguageToolClient = .shared) async throws -> GrammarAnalysisResult {
        guard let configuration else { throw LanguageToolError.invalidEndpoint }
        guard GrammarTextLimit.allows(text) else { throw GrammarTextLimit.exceeded }
        let started = DispatchTime.now().uptimeNanoseconds
        let excluded = excludedRanges(in: text)
        let skip = excluded.count == 1 && excluded[0] == 0 ..< text.unicodeScalars.count
        try Task.checkCancellation()
        let matches = skip ? [] : try await client.check(text: text, configuration: configuration)
        try Task.checkCancellation()
        let indices = matches.contains { $0.category == "Spelling" } ? TextIndexConverter.stringIndicesByScalarOffset(in: text) : [:]
        let errors = matches.filter { match in
            if excluded.contains(where: { $0.lowerBound <= match.start && match.end <= $0.upperBound }) { return false }
            guard match.category == "Spelling", let start = indices[match.start], let end = indices[match.end] else { return true }
            let word = String(text[start ..< end])
            // Lowercase words such as "tuesday" can coincide with entries in the name lists.
            let correctsCapitalization = match.suggestions.contains { $0 != word && $0.lowercased() == word }
            return !wordlist_accepts(word, abbreviations, slang, terminology, brands, names && !correctsCapitalization, surnames && !correctsCapitalization)
        }
        return GrammarAnalysisResult(errors: errors, wordCount: text.split(whereSeparator: \.isWhitespace).count,
                                     analysisTimeMs: (DispatchTime.now().uptimeNanoseconds - started) / 1_000_000, isNonEnglishDocument: skip)
    }

    private func excludedRanges(in text: String) -> [Range<Int>] {
        guard !excludedLanguages.isEmpty else { return [] }
        let codes = RustVec<RustString>()
        for code in excludedLanguages {
            codes.push(value: RustString(code))
        }
        let bounds = grammar_excluded_ranges(RustString(text), codes)
        return stride(from: 0, to: bounds.count, by: 2).map { Int(bounds[$0]) ..< Int(bounds[$0 + 1]) }
    }
}

@MainActor
extension GrammarEngine {
    /// Shared entry point for the browser extension and Sketch Pad. Native monitoring also injects Harper for testing.
    static func analyzeWithSelectedEngine(_ text: String, preferences: UserPreferences) async throws -> GrammarAnalysisResult {
        guard GrammarTextLimit.allows(text) else { throw GrammarTextLimit.exceeded }
        if preferences.selectedGrammarEngine == .languageTool {
            return try await LanguageToolProfile(preferences).analyze(text)
        }
        return await shared.analyzeText(text, dialect: preferences.selectedDialect,
                                        enableInternetAbbrev: preferences.enableInternetAbbreviations, enableGenZSlang: preferences.enableGenZSlang,
                                        enableITTerminology: preferences.enableITTerminology, enableBrandNames: preferences.enableBrandNames,
                                        enablePersonNames: preferences.enablePersonNames, enableLastNames: preferences.enableLastNames,
                                        enableLanguageDetection: preferences.enableLanguageDetection, excludedLanguages: Array(preferences.excludedLanguages),
                                        enforceOxfordComma: preferences.enforceOxfordComma, checkEllipsis: preferences.checkEllipsis,
                                        checkUnclosedQuotes: preferences.checkUnclosedQuotes, checkDashes: preferences.checkDashes)
    }
}
