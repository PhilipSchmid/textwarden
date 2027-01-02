import AppKit
@testable import TextWarden
import XCTest

final class WordContentParserTests: XCTestCase {
    func testClarityChecksTheEntireWordRunForLabeledLinksAndStaleText() {
        let source = "See the guide for more details."
        let attributed = NSMutableAttributedString(string: source)
        let range = (source as NSString).range(of: "the guide")
        XCTAssertTrue(WordContentParser.isUnlinkedSentence(attributed, matching: source))
        XCTAssertFalse(WordContentParser.isUnlinkedSentence(attributed, matching: "Another sentence"))
        for key in [NSAttributedString.Key("AXLink"), .link] {
            attributed.addAttribute(key, value: "https://example.org", range: range)
            XCTAssertFalse(WordContentParser.isUnlinkedSentence(attributed, matching: source))
            attributed.removeAttribute(key, range: range)
        }
    }

    func testClarityReplacementUsesExactOccurrenceAfterEmojiAndRejectsStaleRanges() {
        let sentence = "The original text."
        let prefix = sentence + " 👩🏽‍💻 "
        let suggestion = StyleSuggestionModel(
            originalStart: prefix.count, originalEnd: prefix.count + sentence.count,
            originalText: sentence, suggestedText: "New text.", explanation: "Shorter",
            style: .default, isReadabilitySuggestion: true
        )
        XCTAssertEqual(WordContentParser.replacementRange(for: suggestion, in: prefix + sentence),
                       NSRange(location: prefix.utf16.count, length: sentence.utf16.count))
        XCTAssertNil(WordContentParser.replacementRange(for: suggestion, in: prefix + "The modified text."))
        XCTAssertNil(WordContentParser.replacementRange(for: suggestion, in: sentence))
    }

    func testPageRangesUseDocumentGraphemesAndRejectInvalidAXOffsets() {
        let prefix = "First page 👩🏽‍💻\n"
        let text = prefix + "Second page"
        let convert = WordContentParser.ReadabilityViewport.characterRange
        XCTAssertEqual(convert(NSRange(location: prefix.utf16.count, length: 11), text), NSRange(location: prefix.count, length: 11))
        XCTAssertNil(convert(NSRange(location: 12, length: 1), text))
        XCTAssertNil(convert(NSRange(location: NSNotFound, length: 1), text))
        XCTAssertNil(convert(NSRange(location: 0, length: Int.max), text))
    }

    func testRequestsFullTextOnlyWhenAXValueIsIncomplete() {
        XCTAssertTrue(
            WordContentParser.needsFullDocumentText(
                visibleText: "\n\n\n",
                characterCount: 160
            )
        )
        XCTAssertFalse(
            WordContentParser.needsFullDocumentText(
                visibleText: "Complete text",
                characterCount: "Complete text".utf16.count
            )
        )
    }
}
