import Foundation
import XCTest

final class LoggingPrivacyTests: XCTestCase {
    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: repositoryRoot.appendingPathComponent(path), encoding: .utf8)
    }

    func testUnifiedLoggingDoesNotPublishCompleteMessages() throws {
        let logger = try source("Sources/Models/Logger.swift")
        XCTAssertTrue(logger.contains(#"os_log("%{private}@""#))
        XCTAssertFalse(logger.contains("%{public}@"))
        XCTAssertTrue(logger.contains(".posixPermissions: 0o600"))
    }

    func testReplacementDiagnosticsDoNotIncludeWriting() throws {
        let forbiddenByPath: [String: [String]] = [
            "Sources/TextReplacement/Methods/StandardReplacement.swift": [
                #"Successfully replaced '\(context.errorText)' with '\(context.replacement)'"#,
            ],
            "Sources/App/AnalysisCoordinator+TextReplacement.swift": [
                #"\(searchText[expectedCtxStart ..< expectedCtxEnd])"#,
                #"\(selectedText[actualCtxStart ..< actualCtxEnd])"#,
                #"preview: '\(preview)"#,
                #"trailing '\(nextChar)'"#,
                #"Prefix last \(lastCharsCount) chars"#,
                #"'\(char)' (utf16="#,
            ],
            "Sources/ContentParsers/SlackContentParser.swift": [
                #"Expected error text: '\(expectedErrorText)'"#,
                #"selected wrong text: '\(selectedText)'"#,
                #"failed for '\(targetText)'"#,
                #"embedded object: \(object)"#,
            ],
        ]

        for (path, forbidden) in forbiddenByPath {
            let contents = try source(path)
            for fragment in forbidden {
                XCTAssertFalse(contents.contains(fragment), "Private writing must not appear in logging source: \(fragment)")
            }
        }
    }
}
