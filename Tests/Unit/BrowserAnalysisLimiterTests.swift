@testable import TextWarden
import XCTest

final class BrowserAnalysisLimiterTests: XCTestCase {
    func testLocalLanguageToolUsesLocalBudget() {
        typealias Work = BrowserAnalysisLimiter.Work
        XCTAssertEqual(Work.grammar(.languageTool, endpoint: "http://127.0.0.1:8081"), .localGrammar)
        XCTAssertEqual(Work.grammar(.languageTool, endpoint: "https://example.org"), .remoteGrammar)
        XCTAssertEqual(Work.grammar(.languageTool, endpoint: ""), .remoteGrammar)
    }

    func testOffsetPreservingNormalizationDeduplicatesCompletedText() {
        var limiter = BrowserAnalysisLimiter()
        let origin = "https://example.com"
        let nonbreaking = "One\u{00a0}draft\rNext"
        let ordinary = "One draft\nNext"

        XCTAssertEqual(nonbreaking.utf16.count, ordinary.utf16.count)
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: nonbreaking,
                                         work: .localGrammar, now: 0), .allow)
        limiter.completed(origin: origin, session: "editor", text: nonbreaking,
                          work: .localGrammar, now: 0.5)
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: ordinary,
                                         work: .localGrammar, now: 2), .duplicate)
    }

    func testCompletionIntervalDelaysRemoteGrammar() {
        var limiter = BrowserAnalysisLimiter()
        let origin = "https://example.com"
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: "First",
                                         work: .remoteGrammar, now: 0), .allow)
        limiter.completed(origin: origin, session: "editor", text: "First",
                          work: .remoteGrammar, now: 1)
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: "Second",
                                         work: .remoteGrammar, now: 5),
                       .deferUntil(11, exhausted: false))
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: "Second",
                                         work: .remoteGrammar, now: 11), .allow)
    }

    func testOriginBudgetSurvivesSessionRotation() {
        var limiter = BrowserAnalysisLimiter()
        let origin = "https://example.com"
        for second in 0 ..< 12 {
            XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: "Draft \(second)",
                                             work: .localGrammar, now: TimeInterval(second)), .allow)
        }
        XCTAssertEqual(limiter.authorize(origin: origin, session: "rotated", text: "Another draft",
                                         work: .localGrammar, now: 12),
                       .deferUntil(27, exhausted: true))
        XCTAssertEqual(limiter.authorize(origin: origin, session: "another", text: "Still changing",
                                         work: .localGrammar, now: 13),
                       .deferUntil(27, exhausted: true))
        XCTAssertEqual(limiter.authorize(origin: "https://other.example", session: "other", text: "Legitimate draft",
                                         work: .localGrammar, now: 13), .allow)
    }

    func testRemoteProviderHasSeparateCompletionBudget() {
        var limiter = BrowserAnalysisLimiter()
        let origin = "https://example.com"
        for second in [0.0, 10.0, 20.0] {
            let text = "Remote draft \(Int(second))"
            XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: text,
                                             work: .remoteGrammar, now: second), .allow)
            limiter.completed(origin: origin, session: "editor", text: text,
                              work: .remoteGrammar, now: second)
        }
        XCTAssertEqual(limiter.authorize(origin: origin, session: "new-editor", text: "Fourth remote draft",
                                         work: .remoteGrammar, now: 30),
                       .deferUntil(90, exhausted: true))
        XCTAssertEqual(limiter.authorize(origin: origin, session: "local", text: "Local draft",
                                         work: .localGrammar, now: 30), .allow)
    }

    func testRemoteStyleUsesIndependentLongerBudget() {
        var limiter = BrowserAnalysisLimiter()
        let origin = "https://example.com"
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: "First style draft",
                                         work: .remoteStyle, now: 0, deduplicate: false), .allow)
        limiter.completed(origin: origin, session: "editor", text: "First style draft",
                          work: .remoteStyle, now: 0, rememberText: false)
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: "Second style draft",
                                         work: .remoteStyle, now: 30, deduplicate: false),
                       .deferUntil(60, exhausted: false))
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: "Second style draft",
                                         work: .remoteStyle, now: 60, deduplicate: false), .allow)
        limiter.completed(origin: origin, session: "editor", text: "Second style draft",
                          work: .remoteStyle, now: 60, rememberText: false)
        XCTAssertEqual(limiter.authorize(origin: origin, session: "rotated", text: "Third style draft",
                                         work: .remoteStyle, now: 120, deduplicate: false),
                       .deferUntil(240, exhausted: true))
    }

    func testUserInitiatedAndReleasedSessionsRemainUsable() {
        var limiter = BrowserAnalysisLimiter()
        let origin = "https://example.com"
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: "Draft",
                                         work: .localGrammar, now: 0), .allow)
        limiter.completed(origin: origin, session: "editor", text: "Draft",
                          work: .localGrammar, now: 0.5)
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: "Draft",
                                         work: .localGrammar, now: 0.6, userInitiated: true), .allow)
        limiter.release(session: "editor")
        XCTAssertEqual(limiter.authorize(origin: origin, session: "editor", text: "Draft",
                                         work: .localGrammar, now: 2), .allow)
    }
}
