import AppKit
@testable import TextWarden
import XCTest

@MainActor
final class GrammarEngineSelectionTests: XCTestCase {
    private func defaults() throws -> UserDefaults {
        let name = "TextWardenTests.grammar." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return defaults
    }

    func testSelectionPersistsAndMigratesThePreviewToggle() throws {
        let store = try defaults()
        XCTAssertEqual(UserPreferences(defaults: store).selectedGrammarEngine, .harper)
        store.set(true, forKey: "enableLanguageToolSource")
        let migrated = UserPreferences(defaults: store)
        XCTAssertEqual(migrated.selectedGrammarEngine, .languageTool)
        migrated.selectedGrammarEngine = .harper
        XCTAssertEqual(UserPreferences(defaults: store).selectedGrammarEngine, .harper)
        store.set("unknown-engine", forKey: "selectedGrammarEngine")
        XCTAssertEqual(UserPreferences(defaults: store).selectedGrammarEngine, .harper)
    }

    func testOnlyPreviouslySupportedAddressesMigrateUntilANewAddressIsSaved() throws {
        let store = try defaults()
        store.set("http://127.0.0.1:8089/tool", forKey: "languageToolEndpoint")
        XCTAssertEqual(UserPreferences(defaults: store).languageToolEndpoint, "http://127.0.0.1:8089/tool")
        store.removeObject(forKey: "languageToolServerAddress")
        store.set("https://unconfirmed.example.org", forKey: "languageToolEndpoint")
        let preferences = UserPreferences(defaults: store)
        XCTAssertEqual(preferences.languageToolEndpoint, LanguageToolConfiguration.defaultEndpointString)
        preferences.languageToolEndpoint = "https://grammar.example.org"
        XCTAssertEqual(UserPreferences(defaults: store).languageToolEndpoint, "https://grammar.example.org")
        preferences.languageToolEndpoint = "http://192.168.1.10:8081"
        XCTAssertEqual(UserPreferences(defaults: store).languageToolEndpoint, "http://192.168.1.10:8081")
    }

    func testRequestInheritsDialectCategoriesAndNamespacedRules() throws {
        let preferences = try UserPreferences(defaults: defaults())
        preferences.selectedDialect = "British"
        preferences.enabledCategories.remove("Spelling")
        preferences.ignoredRules = ["LanguageTool::EXAMPLE", "Harper::OTHER"]
        func form() throws -> [String: String] {
            let configuration = try XCTUnwrap(LanguageToolProfile(preferences, region: "CH").configuration)
            let request = LanguageToolClient.makeRequest(text: "A+B", configuration: configuration)
            var query = URLComponents()
            query.percentEncodedQuery = try String(decoding: XCTUnwrap(request.httpBody), as: UTF8.self)
            return Dictionary(uniqueKeysWithValues: (query.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        }
        let automatic = try form()
        XCTAssertEqual(automatic["language"], "auto")
        XCTAssertEqual(automatic["preferredVariants"], "en-GB,de-CH,pt-PT")
        XCTAssertEqual(automatic["disabledRules"], "EXAMPLE")
        XCTAssertEqual(Set((automatic["disabledCategories"] ?? "").split(separator: ",")), ["TYPOS", "COMPOUNDING", "MISSPELLING"])
        XCTAssertEqual(automatic["text"], "A+B")
        preferences.languageToolLanguage = "fr"
        XCTAssertEqual(try form()["language"], "fr")
        XCTAssertNil(try form()["preferredVariants"])
        preferences.languageToolLanguage = "en"
        XCTAssertEqual(try form()["language"], "en-GB")
        XCTAssertEqual(UserPreferences.availableDialects.map(LanguageToolProfile.englishVariant), ["en-US", "en-GB", "en-CA", "en-AU", "en-GB"])
    }

    func testAutomaticSelectsRegionalDictionariesAndExplicitCodesReachTheServer() throws {
        let preferences = try UserPreferences(defaults: defaults())
        preferences.selectedDialect = "Canadian"
        for (region, german, portuguese) in [
            ("CH", "de-CH", "pt-PT"), ("AT", "de-AT", "pt-PT"), ("BR", "de-DE", "pt-BR"),
            ("AO", "de-DE", "pt-AO"), ("MZ", "de-DE", "pt-MZ"), ("US", "de-DE", "pt-PT"),
        ] {
            let config = try XCTUnwrap(LanguageToolProfile(preferences, region: region).configuration)
            XCTAssertEqual(config.preferredVariants, ["en-CA", german, portuguese])
        }
        for choice in ["de", "de-AT", "pt", "pt-BR", "pl-PL"] {
            preferences.languageToolLanguage = choice
            let config = try XCTUnwrap(LanguageToolProfile(preferences, region: "CH").configuration)
            XCTAssertEqual(config.language, choice)
            XCTAssertTrue(config.preferredVariants.isEmpty)
        }
    }

    func testExplicitLanguageConflictUsesTheExistingIgnoreList() throws {
        let preferences = try UserPreferences(defaults: defaults())
        preferences.excludedLanguages = ["deu"]
        preferences.languageToolLanguage = " de-CH "
        XCTAssertNil(preferences.ignoredLanguageToolLanguage)
        preferences.enableLanguageDetection = true
        XCTAssertEqual(preferences.ignoredLanguageToolLanguage, "German")
        preferences.languageToolLanguage = "auto"
        XCTAssertNil(preferences.ignoredLanguageToolLanguage)
        preferences.languageToolLanguage = "fr"
        XCTAssertNil(preferences.ignoredLanguageToolLanguage)
    }

    private func stub(_ text: String, matches: [(String, String)], suggestions: [String: [String]] = [:]) throws -> LanguageToolClient {
        let client = StubbedClient.make()
        let rows: [[String: Any]] = matches.map { word, category in
            let range = (text as NSString).range(of: word)
            return ["offset": range.location, "length": range.length, "message": "test", "replacements": suggestions[word, default: []].map { ["value": $0] },
                    "rule": ["id": category, "category": ["id": category]]]
        }
        let body = try JSONSerialization.data(withJSONObject: ["matches": rows])
        StubURLProtocol.handler = { request in
            (StubURLProtocol.okResponse(for: request.url?.absoluteString ?? ""), body)
        }
        return client
    }

    func testNameListsPreserveCapitalizationCorrections() async throws {
        let preferences = try UserPreferences(defaults: defaults())
        preferences.enablePersonNames = true
        preferences.enableLastNames = true
        let text = "tuesday montag Aaban"
        let client = try stub(text, matches: [("tuesday", "TYPOS"), ("montag", "TYPOS"), ("Aaban", "TYPOS")],
                              suggestions: ["tuesday": ["Tuesday"], "montag": ["Montag"], "Aaban": ["Alan"]])
        let result = try await LanguageToolProfile(preferences).analyze(text, client: client)
        XCTAssertEqual(result.errors.map(\.suggestions), [["Tuesday"], ["Montag"]])
    }

    func testEnabledWordlistSuppressesOnlySpelling() async throws {
        let preferences = try UserPreferences(defaults: defaults())
        let text = "👩🏽‍💻 KUBELET works."
        let client = try stub(text, matches: [("KUBELET", "TYPOS"), ("KUBELET works", "GRAMMAR")])
        preferences.enableITTerminology = true
        let enabled = try await LanguageToolProfile(preferences).analyze(text, client: client)
        XCTAssertEqual(enabled.errors.map(\.category), ["Grammar"])
        preferences.enableITTerminology = false
        let disabled = try await LanguageToolProfile(preferences).analyze(text, client: client)
        XCTAssertEqual(disabled.errors.map(\.category), ["Spelling", "Grammar"])
    }

    func testEachDictionarySwitchUsesItsOwnBundledList() async throws {
        let preferences = try UserPreferences(defaults: defaults())
        let lists: [(String, ReferenceWritableKeyPath<UserPreferences, Bool>)] = [
            ("aamof", \.enableInternetAbbreviations), ("Ghosting", \.enableGenZSlang), ("kubelet", \.enableITTerminology),
            ("AbbVie", \.enableBrandNames), ("Aaban", \.enablePersonNames), ("Gonzalez", \.enableLastNames),
        ]
        let text = lists.map(\.0).joined(separator: " ")
        let client = try stub(text, matches: lists.map { ($0.0, "TYPOS") })
        for (_, key) in lists {
            preferences[keyPath: key] = false
        }
        for (accepted, key) in lists {
            preferences[keyPath: key] = true
            let result = try await LanguageToolProfile(preferences).analyze(text, client: client)
            let flagged = result.errors.map { TextIndexConverter.extractErrorText(start: $0.start, end: $0.end, from: text) }
            XCTAssertEqual(flagged, lists.map(\.0).filter { $0 != accepted })
            preferences[keyPath: key] = false
        }
    }

    func testProductNameIsAcceptedByBothEnginesWithOptionalWordlistsDisabled() async throws {
        let preferences = try UserPreferences(defaults: defaults())
        preferences.enableInternetAbbreviations = false
        preferences.enableGenZSlang = false
        preferences.enableITTerminology = false
        preferences.enableBrandNames = false
        preferences.enablePersonNames = false
        preferences.enableLastNames = false
        let text = "TextWarden is textwarden. I use TEXTWARDEN and TextWarden's shortcuts every day. This is a sentnce."

        preferences.selectedGrammarEngine = .harper
        let harper = try await GrammarEngine.analyzeWithSelectedEngine(text, preferences: preferences)
        XCTAssertEqual(harper.errors.map { TextIndexConverter.extractErrorText(start: $0.start, end: $0.end, from: text) }, ["sentnce"])

        let client = try stub(text, matches: [("TextWarden", "TYPOS"), ("textwarden", "TYPOS"), ("TEXTWARDEN", "TYPOS"),
                                              ("TextWarden is textwarden", "GRAMMAR"), ("sentnce", "TYPOS")])
        let languageTool = try await LanguageToolProfile(preferences).analyze(text, client: client)
        XCTAssertEqual(languageTool.errors.map { TextIndexConverter.extractErrorText(start: $0.start, end: $0.end, from: text) },
                       ["TextWarden is textwarden", "sentnce"])
    }

    func testLanguageExclusionsApplyToWholeAndMixedDocuments() async throws {
        let preferences = try UserPreferences(defaults: defaults())
        preferences.enableLanguageDetection = true
        preferences.excludedLanguages = ["deu"]
        let german = "Ich bin gestern mit dem Fahrrad zur Arbeit gefahren."
        let profile = LanguageToolProfile(preferences)
        let client = StubbedClient.makeFailing()
        let skipped = try await profile.analyze(german, client: client)
        XCTAssertTrue(skipped.isNonEnglishDocument)
        XCTAssertEqual(StubURLProtocol.requestCount, 0)

        let mixed = "This is an English paragraph about our trip to the mountains.\n\n" + german
            + "\n\nWe will meet at the train station tomorrow morning."
        let result = try await profile.analyze(mixed, client: stub(mixed, matches: [("Fahrrad", "GRAMMAR"), ("mountains", "GRAMMAR")]))
        XCTAssertFalse(result.isNonEnglishDocument)
        XCTAssertEqual(result.errors.map { TextIndexConverter.extractErrorText(start: $0.start, end: $0.end, from: mixed) }, ["mountains"])
    }

    func testRealHomebrewServerUsesTheSelectedEngineAndPreferences() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TEXTWARDEN_TEST_LANGUAGETOOL"] == "1", "Requires a local LanguageTool server.")
        let preferences = try UserPreferences(defaults: defaults())
        preferences.selectedDialect = "British"
        preferences.selectedGrammarEngine = .languageTool
        preferences.languageToolLanguage = "invalid-language-code"
        do {
            _ = try await GrammarEngine.analyzeWithSelectedEngine("A test sentence.", preferences: preferences)
            XCTFail("Expected the server to reject an unsupported language code")
        } catch LanguageToolError.badStatus(400) {}
        preferences.languageToolLanguage = "auto"
        let text = "The colour of the neighbour’s favourite theatre is grey. We use kubelet, containerd and etcd. I look forward to see you tomorrow."
        let checked = try await GrammarEngine.analyzeWithSelectedEngine(text, preferences: preferences)
        XCTAssertEqual(checked.errors.map(\.lintId), ["LanguageTool::ADMIT_ENJOY_VB"])
        XCTAssertEqual(checked.errors.first?.suggestions.first, "to seeing")
        preferences.ignoredRules = ["LanguageTool::ADMIT_ENJOY_VB"]
        let ignored = try await GrammarEngine.analyzeWithSelectedEngine(text, preferences: preferences)
        XCTAssertTrue(ignored.errors.isEmpty)
        // Exercise the real learned-word API with a disposable, previously unlearned spelling.
        let word = "Quarnivexlum"
        let misspelled = try await GrammarEngine.analyzeWithSelectedEngine("We use " + word + " today.", preferences: preferences)
        XCTAssertTrue(misspelled.errors.contains { $0.category == "Spelling" })
        let checker = NSSpellChecker.shared
        try XCTSkipIf(checker.hasLearnedWord(word), "The fixture is already in the system dictionary.")
        checker.learnWord(word)
        defer { checker.unlearnWord(word) }
        preferences.enableMacOSDictionary = true
        let filtered = GrammarErrorFilter.filter(errors: misspelled.errors, sourceText: "We use " + word + " today.",
                                                 config: .fromPreferences(preferences), customVocabulary: CustomVocabulary.shared)
        XCTAssertFalse(filtered.contains { $0.category == "Spelling" })
        preferences.selectedGrammarEngine = .harper
        let harper = try await GrammarEngine.analyzeWithSelectedEngine("This is a sentnce.", preferences: preferences)
        XCTAssertTrue(harper.errors.contains { $0.suggestions.contains("sentence") })
        XCTAssertFalse(harper.errors.contains { $0.lintId.hasPrefix("LanguageTool::") })
    }

    func testRealServerMultilingualCorrectionsAndCleanControls() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TEXTWARDEN_TEST_LANGUAGETOOL"] == "1", "Requires a local LanguageTool server.")
        let preferences = try UserPreferences(defaults: defaults())
        preferences.selectedGrammarEngine = .languageTool
        preferences.enableMacOSDictionary = false
        let vocabulary = CustomVocabulary(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        for (language, text, error, correction) in [
            ("de-CH", "👩🏽‍💻 Heute fahren wir mit dem Fahhrad zur Arbeit.", "Fahhrad", "Fahrrad"),
            ("fr", "Les enfants mange une pomme avant de partir.", "mange", "mangent"),
            ("es", "Mañana vamos a visitar la biblioteka de nuestra ciudad.", "biblioteka", "biblioteca"),
            ("it", "Oggi prendiamo il trreno per andare a Roma.", "trreno", "treno"),
            ("pt-BR", "Amanhã vamos visitar a biblioteka da nossa cidade.", "biblioteka", "biblioteca"),
            ("nl-NL", "Morgen gaan we samen met de fietss naar het station.", "fietss", "fiets"),
            ("pl-PL", "Jutro pójdziemy do biblioteki, poniewarz chcemy wypożyczyć książkę.", "poniewarz", "ponieważ"),
            ("ru-RU", "Завтра мы пойдём в библеотеку, чтобы взять новую книгу.", "библеотеку", "библиотеку"),
            ("uk-UA", "Сьогодні ми підемо до біблеотеки, щоб узяти нову книжку.", "біблеотеки", "бібліотеки"),
        ] {
            for choice in [language, "auto"] {
                preferences.languageToolLanguage = choice
                let result = try await GrammarEngine.analyzeWithSelectedEngine(text, preferences: preferences)
                let visible = GrammarErrorFilter.filter(errors: result.errors, sourceText: text, config: .fromPreferences(preferences), customVocabulary: vocabulary)
                let match = try XCTUnwrap(visible.first { $0.suggestions.contains(correction) }, "\(choice): \(text)")
                let range = TextIndexConverter.scalarToUTF16Range(NSRange(location: match.start, length: match.end - match.start), in: text)
                XCTAssertEqual((text as NSString).substring(with: range), error)
                let corrected = (text as NSString).replacingCharacters(in: range, with: correction)
                let clean = try await GrammarEngine.analyzeWithSelectedEngine(corrected, preferences: preferences)
                XCTAssertTrue(clean.errors.isEmpty, "\(choice): \(corrected)")
            }
        }
    }

    func testRealServerRespectsExplicitRegionalSpelling() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TEXTWARDEN_TEST_LANGUAGETOOL"] == "1", "Requires a local LanguageTool server.")
        let preferences = try UserPreferences(defaults: defaults())
        preferences.selectedGrammarEngine = .languageTool
        for (text, accepted, flagged, correction) in [
            ("Heute überqueren wir die Straße.", "de-DE", "de-CH", "Strasse"),
            ("Eu ando de ônibus todos os dias.", "pt-BR", "pt-PT", "ónibus"),
        ] {
            preferences.languageToolLanguage = accepted
            let clean = try await GrammarEngine.analyzeWithSelectedEngine(text, preferences: preferences)
            XCTAssertTrue(clean.errors.isEmpty, accepted)
            preferences.languageToolLanguage = flagged
            let other = try await GrammarEngine.analyzeWithSelectedEngine(text, preferences: preferences)
            XCTAssertTrue(other.errors.contains { $0.suggestions.contains(correction) }, flagged)
        }
    }

    func testBothEnginesUseTheEditorLimitAndFindErrorsAtTheEndOfLongDrafts() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TEXTWARDEN_TEST_LANGUAGETOOL"] == "1", "Requires a local LanguageTool server.")
        let preferences = try UserPreferences(defaults: defaults())
        preferences.languageToolLanguage = "en"
        let sentence = "This is a sentnce."
        let paragraph = "The park has a lake and a quiet place to sit.\n"
        for engine in GrammarEngineSelection.allCases {
            preferences.selectedGrammarEngine = engine
            for length in [20000, 20001, GrammarTextLimit.maximum] {
                let padding = length - sentence.utf16.count
                let document = String(repeating: paragraph, count: padding / paragraph.utf16.count) +
                    String(repeating: " ", count: padding % paragraph.utf16.count) + sentence
                let result = try await GrammarEngine.analyzeWithSelectedEngine(document, preferences: preferences)
                XCTAssertTrue(result.errors.contains { $0.start == length - 8 && $0.suggestions.contains("sentence") }, "\(engine) at \(length)")
            }
            do {
                _ = try await GrammarEngine.analyzeWithSelectedEngine(String(repeating: "a", count: GrammarTextLimit.maximum + 1), preferences: preferences)
                XCTFail("Expected a size notice for \(engine)")
            } catch GrammarTextLimit.exceeded {}
        }
    }
}
