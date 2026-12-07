//
//  PopoverSentenceContextTests.swift
//  TextWardenTests
//

import SwiftUI
@testable import TextWarden
import XCTest

final class PopoverSentenceContextTests: XCTestCase {
    @MainActor
    func testRuleMenuFitsLongNamesFromEitherEngine() throws {
        let button = SuggestionMenuButton.Button()
        let harperRule = "Expands memory-related abbreviations (B, kB, MB, GB, TB, PB, KiB, MiB, GiB, TiB, PiB, etc.) to their full forms "
            + "(byte, kilobyte, megabyte, gigabyte, terabyte, petabyte, kibibyte, mebibyte, gibibyte, tebibyte, pebibyte, etc.)"
        let serverRule = "Agreement\tcheck\n" + String(repeating: "語👩🏽‍💻", count: 80)
        for (name, wholeRule) in [(harperRule, false), (serverRule, true)] {
            var ignored = false
            button.actions = GrammarPopoverActions(ignoreTitle: "Ignore this text", ruleName: name, ignoresWholeRule: wholeRule,
                                                   ignore: {}, ignoreRule: { ignored = true })
            let menu = try XCTUnwrap(button.makeMenu())
            let header = try XCTUnwrap(menu.items.first(where: \.isSectionHeader))
            XCTAssertLessThanOrEqual(menu.size.width, 290)
            XCTAssertTrue(header.title.hasPrefix("Rule: " + name.prefix(6)))
            XCTAssertTrue(header.title.hasSuffix("…"))
            let singleLineTitle = "Rule: " + name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            XCTAssertTrue(singleLineTitle.hasPrefix(header.title.dropLast()))
            XCTAssertEqual(header.toolTip, name)
            XCTAssertEqual(header.accessibilityLabel(), "Rule: \(name)")
            menu.performActionForItem(at: 1)
            XCTAssertTrue(ignored)
        }
    }

    @MainActor
    func testShortRuleNameAppearsInFull() throws {
        let button = SuggestionMenuButton.Button()
        for name in ["Spelling", "Avoid '  '"] {
            button.actions = GrammarPopoverActions(ignoreTitle: "Ignore this text", ruleName: name, ignore: {}, ignoreRule: {})
            let menu = try XCTUnwrap(button.makeMenu())
            XCTAssertEqual(menu.items.first(where: \.isSectionHeader)?.title, "Rule: \(name)")
        }
    }

    @MainActor
    func testSketchCardClearsWrappedUnderlineAtBothScreenEdges() {
        let screen = CGRect(x: -1000, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 310, height: 175)
        for y in [25, 650] {
            let bottom = CGRect(x: -980, y: y, width: 35, height: 3)
            let top = bottom.offsetBy(dx: 60, dy: 40)
            let card = SketchPopoverController.cardFrame(size: size, top: top, bottom: bottom, screen: screen)
            XCTAssertTrue(screen.contains(card))
            if y == 25 {
                XCTAssertGreaterThan(card.minY, top.maxY)
            } else {
                XCTAssertLessThan(card.maxY, bottom.minY)
            }
        }
    }

    @MainActor
    func testAdditionalReplacementsKeepTheCardTheSameSizeInBothAppearances() {
        for scheme in [ColorScheme.light, .dark] {
            func menuSize(_ count: Int) -> NSSize {
                let list = GrammarSuggestionList(
                    suggestions: (1 ... count).map { "Choice \($0)" },
                    colors: AppColors(for: scheme), textSize: 13, shortcutsEnabled: false, apply: { _ in }
                )
                return NSHostingView(rootView: list.frame(width: 310).environment(\.colorScheme, scheme)).fittingSize
            }
            let four = menuSize(4)
            XCTAssertGreaterThan(four.height, menuSize(1).height)
            XCTAssertEqual(four, menuSize(20))
        }
    }

    func testSentenceEndIgnoresPunctuationInsideMarkdownLinkURLs() throws {
        let text = "I definately decided to use [quickwit-oss/whichlang](https://github.com/quickwit-oss/whichlang) over [greyblake/whatlang-rs](https://github.com/greyblake/whatlang-rs)."
        let errorRange = try XCTUnwrap(text.range(of: "definately"))

        let sentenceEnd = SentenceContextView.sentenceEnd(
            in: text,
            startingAt: errorRange.lowerBound
        )

        XCTAssertEqual(String(text[..<sentenceEnd]), text)
    }

    func testSentenceEndStopsBeforeTheNextSentence() throws {
        let firstSentence = "A typoo appears before https://github.com/example/repository."
        let text = "\(firstSentence) Another sentence follows."
        let errorRange = try XCTUnwrap(text.range(of: "typoo"))

        let sentenceEnd = SentenceContextView.sentenceEnd(
            in: text,
            startingAt: errorRange.lowerBound
        )

        XCTAssertEqual(String(text[..<sentenceEnd]), firstSentence)
    }

    func testSentenceEndIgnoresQueryPunctuationInsideURLs() throws {
        let firstSentence = "A typoo points to https://example.com/search?q=all!active."
        let text = "\(firstSentence) Another sentence follows."
        let errorRange = try XCTUnwrap(text.range(of: "typoo"))

        let sentenceEnd = SentenceContextView.sentenceEnd(
            in: text,
            startingAt: errorRange.lowerBound
        )

        XCTAssertEqual(String(text[..<sentenceEnd]), firstSentence)
    }
}
