import Foundation
@testable import TextWarden
import XCTest

private final class RefuseReferenceRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum GrammarComparisonReference {
    case harper([String: [[String]]])
    case languageTool

    init(_ engine: GrammarEngineSelection) throws {
        if engine == .harper {
            let path = try XCTUnwrap(ProcessInfo.processInfo.environment["TEXTWARDEN_HARPER_REFERENCE"], "Use make grammar-eval")
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            self = try .harper(JSONDecoder().decode([String: [[String]]].self, from: data))
        } else {
            self = .languageTool
        }
    }

    @MainActor func edits(for text: String, preferences: UserPreferences) async throws -> (edits: [[String]], version: String) {
        switch self {
        case let .harper(reference):
            return try (XCTUnwrap(reference[text], "Missing Harper reference for \(text)"), "Harper (Cargo.lock)")
        case .languageTool:
            // Decode the wire fields directly and apply Java's UTF-16 ranges independently of the app adapter.
            struct Response: Decodable {
                struct Software: Decodable { let version: String }
                struct Match: Decodable {
                    struct Replacement: Decodable { let value: String }
                    let offset, length: Int
                    let replacements: [Replacement]
                }

                let software: Software
                let matches: [Match]
                struct Warnings: Decodable { let incompleteResults: Bool? }
                let warnings: Warnings?
            }
            let config = try XCTUnwrap(LanguageToolProfile(preferences).configuration)
            guard config.checkURL.host == "127.0.0.1" else { throw URLError(.unsupportedURL) }
            let request = LanguageToolClient.makeRequest(text: text, configuration: config)
            let (data, response) = try await URLSession.shared.data(for: request, delegate: RefuseReferenceRedirect())
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let raw = try JSONDecoder().decode(Response.self, from: data)
            if raw.warnings?.incompleteResults == true { throw LanguageToolError.incomplete }
            let edits = try raw.matches.map { match in
                let length = text.utf16.count
                guard match.offset >= 0, match.offset <= length, match.length >= 0, match.length <= length - match.offset
                else { throw URLError(.cannotParseResponse) }
                let range = try XCTUnwrap(Range(NSRange(location: match.offset, length: match.length), in: text))
                return match.replacements.map { text.replacingCharacters(in: range, with: $0.value) }
            }
            return (edits, "LanguageTool \(raw.software.version)")
        }
    }
}
