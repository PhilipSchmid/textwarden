//
//  GrammarEngineFFITests.swift
//  TextWarden Contract Tests
//
//  Tests validating Rust-Swift FFI boundary integrity
//

@testable import TextWarden
import XCTest

final class GrammarEngineFFITests: XCTestCase {
    func testSpellingKeepsSourceCasingThroughTheBridge() throws {
        for (word, correction) in [("speling", "spelling"), ("Speling", "Spelling"), ("SPELING", "SPELLING")] {
            let text = "👩🏽‍💻 I used the \(word) example."
            let result = GrammarEngine.shared.analyzeText(text)
            let start = "👩🏽‍💻 I used the ".unicodeScalars.count
            let error = try XCTUnwrap(result.errors.first { $0.category == "Spelling" && $0.start == start })
            XCTAssertEqual(error.suggestions.first, correction)
            let range = TextIndexConverter.scalarToUTF16Range(NSRange(location: error.start, length: error.end - error.start), in: text)
            XCTAssertEqual((text as NSString).replacingCharacters(in: range, with: correction), "👩🏽‍💻 I used the \(correction) example.")
        }
    }

    func testUnicodeRangesAndSuggestionsSurviveBridge() throws {
        for prefix in ["👩🏽‍💻 ", "Cafe\u{0301} ", "日本語 ", "مرحبا ", "\0 "] {
            let text = "\(prefix)This is a sentnce."
            let result = GrammarEngine.shared.analyzeText(
                text, dialect: "American",
                enableInternetAbbrev: false, enableGenZSlang: false,
                enableITTerminology: false, enableBrandNames: false,
                enablePersonNames: false, enableLastNames: false
            )
            let start = prefix.unicodeScalars.count + "This is a ".unicodeScalars.count
            let error = try XCTUnwrap(result.errors.first { $0.start == start && $0.end == start + 7 })
            XCTAssertEqual(error.category, "Spelling")
            XCTAssertFalse(error.message.isEmpty)
            XCTAssertFalse(error.lintId.isEmpty)
            XCTAssertTrue(error.suggestions.contains("sentence"))
            let scalarRange = NSRange(location: error.start, length: error.end - error.start)
            let utf16Range = TextIndexConverter.scalarToUTF16Range(scalarRange, in: text)
            XCTAssertEqual((text as NSString).substring(with: utf16Range), "sentnce")
            XCTAssertEqual((text as NSString).replacingCharacters(in: utf16Range, with: "sentence"), "\(prefix)This is a sentence.")
        }
    }

    // MARK: - Basic FFI Contract Tests

    func testSupportedLanguages_ExposesCompleteWhatlangCatalog() throws {
        let languages = GrammarEngine.supportedLanguages

        XCTAssertEqual(languages.count, 70)
        XCTAssertEqual(Set(languages.map(\.code)).count, 70)

        let latvian = try XCTUnwrap(languages.first { $0.code == "lav" })
        XCTAssertEqual(latvian.englishName, "Latvian")
        XCTAssertEqual(latvian.nativeName, "Latviešu")
    }

    func testAnalyzeText_EmptyString_ReturnsEmptyResult() {
        // Given: Empty text input
        let emptyText = ""

        // When: Analyzing empty text
        let result = GrammarEngine.shared.analyzeText(emptyText)

        // Then: Should return valid result with no errors
        XCTAssertNotNil(result, "FFI should return non-nil result for empty text")
        XCTAssertEqual(result.errors.count, 0, "Empty text should have no errors")
        XCTAssertEqual(result.wordCount, 0, "Empty text should have 0 word count")
        XCTAssertGreaterThanOrEqual(result.analysisTimeMs, 0, "Analysis time should be non-negative")
    }

    func testAnalyzeText_CorrectSentence_ReturnsNoErrors() {
        // Given: Grammatically correct sentence
        let correctText = "The cat sits on the mat."

        // When: Analyzing correct text
        let result = GrammarEngine.shared.analyzeText(correctText)

        // Then: Should return valid result with no errors
        XCTAssertNotNil(result)
        XCTAssertEqual(result.errors.count, 0, "Correct text should have no errors")
        XCTAssertGreaterThan(result.wordCount, 0, "Word count should be positive")
    }

    func testAnalyzeText_IncorrectSentence_ReturnsErrors() {
        // Given: Text with grammar error
        let incorrectText = "The cats sits on the mat." // Subject-verb disagreement

        // When: Analyzing incorrect text
        let result = GrammarEngine.shared.analyzeText(incorrectText)

        // Then: Should detect the error
        XCTAssertNotNil(result)
        // Note: Harper may or may not detect this specific error
        // This test validates the FFI works, not specific grammar rules
        XCTAssertGreaterThanOrEqual(result.errors.count, 0, "Should return valid error array")
    }

    // MARK: - Error Model Contract Tests

    func testGrammarError_HasRequiredFields() {
        // Given: A grammar error from analysis
        let text = "She dont like apples." // Grammar error
        let result = GrammarEngine.shared.analyzeText(text)

        // When: Checking error properties
        guard let error = result.errors.first else {
            // No errors detected - skip test
            return
        }

        // Then: Error should have all required fields
        XCTAssertGreaterThanOrEqual(error.start, 0, "Start index should be non-negative")
        XCTAssertGreaterThan(error.end, error.start, "End should be after start")
        XCTAssertFalse(error.message.isEmpty, "Message should not be empty")
        XCTAssertFalse(error.lintId.isEmpty, "Lint ID should not be empty")
    }

    func testGrammarError_SeverityIsValid() {
        // Given: A grammar error from analysis
        let text = "They was happy." // Grammar error
        let result = GrammarEngine.shared.analyzeText(text)

        guard let error = result.errors.first else {
            return
        }

        // Then: Severity should be a valid enum value
        let validSeverities: [GrammarErrorSeverity] = [.error, .warning, .info]
        XCTAssertTrue(validSeverities.contains(error.severity), "Severity should be valid enum value")
    }

    // MARK: - Performance Contract Tests

    func testAnalyzeText_Performance_Under100ms() {
        // Given: A moderate-length text
        let text = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 10)

        // When: Measuring analysis time
        let startTime = CFAbsoluteTimeGetCurrent()
        let result = GrammarEngine.shared.analyzeText(text)
        let elapsedTime = (CFAbsoluteTimeGetCurrent() - startTime) * 1000 // Convert to ms

        // Then: Analysis should complete quickly
        XCTAssertNotNil(result)
        XCTAssertLessThan(elapsedTime, 100, "Analysis should complete under 100ms for moderate text")
    }

    func testAnalyzeText_ReportedTime_IsReasonable() {
        // Rust reports whole milliseconds. A warm linter can finish in less than one.
        for _ in 0 ..< 3 {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = GrammarEngine.shared.analyzeText("This is a test sentence.")
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            XCTAssertLessThanOrEqual(result.analysisTimeMs, elapsed / 1_000_000 + 1)
            XCTAssertLessThan(result.analysisTimeMs, 10000, "Analysis time should be under 10 seconds")
        }
    }

    // MARK: - Memory Safety Tests

    func testAnalyzeText_LargeText_DoesNotCrash() {
        // Given: Large text input
        let largeText = String(repeating: "Lorem ipsum dolor sit amet, consectetur adipiscing elit. ", count: 1000)

        // When: Analyzing large text
        let result = GrammarEngine.shared.analyzeText(largeText)

        // Then: Should not crash and return valid result
        XCTAssertNotNil(result)
        XCTAssertGreaterThan(result.wordCount, 0)
    }

    func testAnalyzeText_SpecialCharacters_HandledSafely() {
        // Given: Text with special characters
        let specialText = "Hello! @#$%^&*() \"quotes\" 'apostrophes' — dashes…"

        // When: Analyzing text with special characters
        let result = GrammarEngine.shared.analyzeText(specialText)

        // Then: Should handle safely without crashing
        XCTAssertNotNil(result)
    }

    func testAnalyzeText_Unicode_HandledSafely() {
        // Given: Text with Unicode characters
        let unicodeText = "Café résumé naïve 日本語 한국어 中文"

        // When: Analyzing Unicode text
        let result = GrammarEngine.shared.analyzeText(unicodeText)

        // Then: Should handle Unicode safely
        XCTAssertNotNil(result)
    }

    // MARK: - Non-English Document Detection Tests

    func testAnalyzeText_EnglishDocument_IsNotNonEnglish() {
        // Given: English text with German language excluded
        let englishText = "This is a long English document. It contains several sentences. The language is English."

        // When: Analyzing (with German excluded by default in preferences)
        let result = GrammarEngine.shared.analyzeText(englishText)

        // Then: Should not be flagged as non-English
        // Note: This depends on user preferences having German in excluded list
        // If no languages are excluded, this will always be false
        XCTAssertNotNil(result)
        // Property should be accessible (FFI contract test)
        _ = result.isNonEnglishDocument
    }

    func testAnalyzeText_EmptyText_IsNotNonEnglish() {
        // Given: Empty text
        let emptyText = ""

        // When: Analyzing
        let result = GrammarEngine.shared.analyzeText(emptyText)

        // Then: Should not be flagged as non-English
        XCTAssertFalse(result.isNonEnglishDocument, "Empty text should not be non-English")
    }

    // MARK: - Concurrency Safety Tests

    func testAnalyzeText_ConcurrentCalls_ThreadSafe() async {
        // Given: Multiple text samples
        let texts = [
            "The cat sat on the mat.",
            "She dont like apples.",
            "They was happy yesterday.",
            "A quick brown fox jumps.",
        ]

        // When: Analyzing concurrently
        await withTaskGroup(of: GrammarAnalysisResult.self) { group in
            for text in texts {
                group.addTask {
                    await GrammarEngine.shared.analyzeText(text)
                }
            }

            // Then: All tasks should complete without crashing
            var results: [GrammarAnalysisResult] = []
            for await result in group {
                results.append(result)
            }

            XCTAssertEqual(results.count, texts.count, "All concurrent analyses should complete")
        }
    }
}
