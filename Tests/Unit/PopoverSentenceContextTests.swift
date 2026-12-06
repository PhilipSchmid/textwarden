//
//  PopoverSentenceContextTests.swift
//  TextWardenTests
//

import SwiftUI
@testable import TextWarden
import XCTest

final class PopoverSentenceContextTests: XCTestCase {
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
