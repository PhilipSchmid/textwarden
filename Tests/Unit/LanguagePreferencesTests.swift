// LanguagePreferencesTests.swift

import SwiftUI
@testable import TextWarden
import XCTest

@MainActor
final class LanguagePreferencesTests: XCTestCase {
    func testDisplayLanguageChangeWaitsUntilMenuTrackingFinishes() throws {
        let suite = "TextWardenTests.displayLanguage.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let changed = expectation(forNotification: DisplayLanguage.didChange, object: nil)

        DisplayLanguage.select("ar", in: defaults)
        _ = RunLoop.main.run(mode: .eventTracking, before: Date(timeIntervalSinceNow: 0.01))
        XCTAssertNil(defaults.string(forKey: DisplayLanguage.preferenceKey))

        wait(for: [changed], timeout: 2)
        XCTAssertEqual(defaults.string(forKey: DisplayLanguage.preferenceKey), "ar")
    }

    func testDisplayLanguageMatchesMacPreferencesAndFallsBackToEnglish() {
        XCTAssertEqual(DisplayLanguage.resolve("uk", preferred: ["de"]), "uk")
        XCTAssertEqual(DisplayLanguage.resolve("system", preferred: ["de-CH"]), "de")
        XCTAssertEqual(DisplayLanguage.resolve("unsupported", preferred: ["ja-JP"]), "ja")
        XCTAssertEqual(DisplayLanguage.resolve("system", preferred: ["is-IS"]), "en")
        XCTAssertEqual(DisplayLanguage.direction(for: "fa"), .rightToLeft)
        XCTAssertEqual(DisplayLanguage.direction(for: "ar"), .rightToLeft)
        XCTAssertEqual(DisplayLanguage.direction(for: "arz"), .rightToLeft)
        XCTAssertEqual(DisplayLanguage.direction(for: "ur"), .rightToLeft)
        XCTAssertEqual(DisplayLanguage.direction(for: "th"), .leftToRight)
        XCTAssertEqual(DisplayLanguage.resolve("system", preferred: ["pt-PT"]), "pt-PT")
        XCTAssertEqual(DisplayLanguage.resolve("system", preferred: ["pt-BR"]), "pt-BR")
    }

    func testWordCountUsesPluralRulesOfSelectedLanguage() {
        let one = 1, two = 2, five = 5
        XCTAssertEqual(DisplayLanguage.formatted("\(one) words", in: "en"), "1 word")
        XCTAssertEqual(DisplayLanguage.formatted("\(two) words", in: "ru"), "2 слова")
        XCTAssertEqual(DisplayLanguage.formatted("\(five) words", in: "ru"), "5 слов")
    }

    func testLanguagePickersShowEnglishThenTheNativeName() {
        let names = Dictionary(uniqueKeysWithValues: DisplayLanguage.languages.map { ($0.code, $0.pickerLabel) })
        XCTAssertEqual(names["nl"], "Dutch (Nederlands)")
        XCTAssertEqual(names["de"], "German (Deutsch)")
        XCTAssertEqual(names["en"], "English")
        XCTAssertEqual(names["pt-PT"], "European Portuguese (Português de Portugal)")
        XCTAssertEqual(names["pt-BR"], "Brazilian Portuguese (Português do Brasil)")
        XCTAssertEqual(LanguageToolLanguage(longCode: "de", name: "German").displayName, names["de"])
        XCTAssertEqual(LanguageToolLanguage(longCode: "de-DE-x-simple-language", name: "Simple German").displayName, "Simple German")
    }

    func testEveryDisplayLanguageHasItsOwnCompiledPickerAndHelp() throws {
        let codes = DisplayLanguage.languages.map(\.code)
        XCTAssertEqual(Set(codes), Set(["en", "de", "fr", "es", "pt-BR", "ja", "it", "zh-Hans", "fil", "ms", "ru", "uk", "nl", "fa", "th", "ar",
                                        "arz", "bn", "ha", "hi", "id", "mr", "pcm", "pt-PT", "sw", "te", "ur", "vi"]))
        for code in codes {
            let label = DisplayLanguage.text("Display language", in: code)
            XCTAssertFalse(label.isEmpty, code)
            if code != "en" { XCTAssertNotEqual(label, "Display language", code) }
            let page = try XCTUnwrap(DisplayLanguage.helpPage(in: code), code)
            let html = try String(contentsOf: page, encoding: .utf8)
            XCTAssertTrue(html.contains("lang=\"\(code)\""), code)
        }
        XCTAssertEqual(DisplayLanguage.text("Display language", in: "de"), "Anzeigesprache")
        XCTAssertEqual(DisplayLanguage.text("Settings", in: "pt-PT"), "Definições")
    }

    func testDetectorCatalogContainsAllLanguagesAndExcludesEnglishFromPreferences() {
        let detectorLanguages = GrammarEngine.supportedLanguages
        let preferenceLanguages = UserPreferences.availableLanguages

        XCTAssertEqual(detectorLanguages.count, 70)
        XCTAssertEqual(Set(detectorLanguages.map(\.code)).count, 70)
        XCTAssertEqual(preferenceLanguages.count, 69)
        XCTAssertFalse(preferenceLanguages.contains { $0.code == "eng" })

        let latvian = preferenceLanguages.first { $0.code == "lav" }
        XCTAssertEqual(latvian?.englishName, "Latvian")
        XCTAssertEqual(latvian?.nativeName, "Latviešu")
    }

    func testLegacyLanguageNamesMigrateToISO639Codes() {
        let migrated = UserPreferences.migratedLanguageCodes(
            from: ["German", "Latviešu", "spa", "English", "Unknown"]
        )

        XCTAssertEqual(migrated, ["deu", "lav", "spa"])
    }

    func testLanguageCodeMigrationIsIdempotent() {
        let codes: Set = ["deu", "lav", "spa"]

        XCTAssertEqual(UserPreferences.migratedLanguageCodes(from: codes), codes)
    }

    func testLatvianMatchesEnglishNativeAndCodeSearches() throws {
        let latvian = try XCTUnwrap(UserPreferences.availableLanguages.first { $0.code == "lav" })

        XCTAssertTrue(latvian.matches("Latvian"))
        XCTAssertTrue(latvian.matches("latviesu"))
        XCTAssertTrue(latvian.matches("lav"))
        XCTAssertFalse(latvian.matches("Lithuanian"))
    }

    func testOnboardingPagesFitWithoutScrollingInEveryDisplayLanguage() throws {
        let suite = "TextWardenTests.onboarding.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let writing = WritingSettings(defaults: defaults)
        var local = WritingConnection(.ollama)
        local.model = "google/gemma4:e4b-qat"
        let steps: [OnboardingStep] = [.overview, .welcome, .permissionRequest, .verification, .launchAtLogin, .writingEnhancements, .languageDetection, .websiteExclusion, .sponsoring]

        func verify(_ step: OnboardingStep) {
            for language in DisplayLanguage.languages {
                autoreleasepool {
                    let context = "\(step) in \(language.code), \(writing.connection.provider)"
                    let page = OnboardingView(initialStep: step, writing: writing)
                        .environment(\.locale, Locale(identifier: language.code))
                        .environment(\.layoutDirection, DisplayLanguage.direction(for: language.code))
                        .fixedSize(horizontal: false, vertical: true)
                    let host = NSHostingView(rootView: page)
                    host.frame = NSRect(x: 0, y: 0, width: 640, height: 760)
                    host.layoutSubtreeIfNeeded()
                    let size = host.fittingSize
                    XCTAssertGreaterThan(size.height, 0, context)
                    XCTAssertLessThanOrEqual(size.height, 761, context)
                    XCTAssertLessThanOrEqual(size.width, 641, context)
                }
            }
        }

        for step in steps { verify(step) }
        try writing.select(local)
        verify(.writingEnhancements)
    }
}
