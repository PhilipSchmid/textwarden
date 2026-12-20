import Foundation

/// Connection settings for an optional LanguageTool-compatible endpoint.
struct LanguageToolConfiguration: Sendable, Hashable {
    enum EndpointPrivacy: Equatable, Sendable {
        case local
        case encrypted
        case cleartext
    }

    /// Base URL explicitly chosen in Grammar settings.
    let endpoint: URL

    /// Language code sent with each request. `auto` defers to the server.
    let language: String
    var preferredVariants: [String] = []
    var disabledRules: [String] = []
    var disabledCategories: [String] = []

    /// Base allowance for a response before the request is abandoned.
    ///
    /// This is the floor, not the whole story: the allowance grows with the
    /// text, because a chapter legitimately takes a server longer than a
    /// sentence. See `timeout(forCharacters:)`.
    let timeout: TimeInterval

    /// UTF-16 units per local request, or per whole document for an off-device server.
    let characterLimit: Int
    var isLocal: Bool {
        endpoint.host.map(Self.isLoopback) == true
    }

    /// Largest reply worth decoding.
    ///
    /// The request timeout bounds how long a transfer may take and the
    /// character limit bounds what is sent, but neither bounds what comes
    /// back. A server answering quickly with an enormous body would otherwise
    /// be decoded in full before anything could reject it.
    static let maximumResponseBytes = 4 * 1024 * 1024

    /// Bound conversion work for unusually large replies.
    static let maximumMatches = 2000

    static let defaultEndpointString = "http://localhost:8081"
    static let defaultLanguage = "auto"
    /// Allowance for a short passage. A local server answers a sentence in
    /// tens of milliseconds, so anything near this already means trouble.
    static let defaultTimeout: TimeInterval = 4.0

    /// Characters of text that buy one further second of patience.
    static let charactersPerAdditionalSecond = 5000.0

    /// Ceiling on the grown allowance, so a pathological server cannot hold a
    /// request for as long as the character limit would otherwise permit.
    static let maximumTimeout: TimeInterval = 15.0

    /// Hard ceiling on a single request, start to finish.
    ///
    /// `URLRequest.timeoutInterval` is an inactivity timeout: it restarts every
    /// time a byte arrives, so a server that answers slowly enough can hold a
    /// request open indefinitely without ever tripping it. This is the deadline
    /// that actually bounds one exchange, and it sits above `maximumTimeout`
    /// so that it only catches the trickling case the other cannot.
    static let resourceTimeout: TimeInterval = 20.0

    /// LanguageTool's own hosted API refuses longer texts, and a self-hosted
    /// server slows noticeably well before this, so it is a sane starting point
    /// rather than a hard constraint.
    static let defaultCharacterLimit = 20000

    static let characterLimitRange = 1000 ... GrammarTextLimit.maximum

    init?(
        endpointString: String,
        language: String,
        timeout: TimeInterval,
        characterLimit: Int = defaultCharacterLimit
    ) {
        guard let endpoint = Self.serverURL(endpointString) else { return nil }
        self.endpoint = endpoint
        self.language = language.isEmpty ? Self.defaultLanguage : language
        self.timeout = timeout
        // Clamped rather than rejected: the limit arrives from a text field the
        // user is still typing in, and a half-entered number should not switch
        // the whole source off.
        self.characterLimit = min(max(characterLimit, Self.characterLimitRange.lowerBound), Self.characterLimitRange.upperBound)
    }

    static func serverURL(_ address: String) -> URL? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address, encodingInvalidCharacters: false),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, (1 ... 65535).contains(url.port ?? 80)
        else { return nil }
        return url
    }

    /// User-facing privacy state for a validated server URL.
    static func endpointPrivacy(for url: URL) -> EndpointPrivacy {
        if url.host.map(Self.isLoopback) == true { return .local }
        return url.scheme?.lowercased() == "https" ? .encrypted : .cleartext
    }

    static func isLoopback(_ host: String) -> Bool {
        let normalized = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))

        // RFC 6761 reserves localhost and anything under it for the loopback.
        if normalized == "localhost" || normalized.hasSuffix(".localhost") {
            return true
        }

        // IPv6 loopback, with or without a zone identifier.
        if normalized == "::1" || normalized.hasPrefix("::1%") {
            return true
        }

        // The whole 127.0.0.0/8 block, not just 127.0.0.1.
        let octets = normalized.split(separator: ".", omittingEmptySubsequences: false)
        if octets.count == 4, octets[0] == "127" {
            return octets.allSatisfy { UInt8($0) != nil }
        }

        return false
    }

    /// Allowance for a request carrying `characters` of text.
    ///
    /// A fixed timeout has to be either too tight for a long document or too
    /// loose for a sentence. This grows with the text and stops at
    /// `maximumTimeout`.
    func timeout(forCharacters characters: Int) -> TimeInterval {
        let grown = timeout + Double(characters) / Self.charactersPerAdditionalSecond
        return min(grown, Self.maximumTimeout)
    }

    /// The URL to POST to, tolerating an endpoint that already names the path.
    ///
    /// LanguageTool's own documentation shows the full `/v2/check` URL, so a
    /// user pasting it must not end up requesting `/v2/check/v2/check`.
    var checkURL: URL {
        if endpoint.pathComponents.suffix(2).map({ $0.lowercased() }) == ["v2", "check"] { return endpoint }
        return endpoint.appendingPathComponent(endpoint.lastPathComponent.lowercased() == "v2" ? "check" : "v2/check")
    }
}

/// A failed check has no findings for the current document revision.
enum LanguageToolError: Error {
    case invalidEndpoint
    case transport(Error)
    case badStatus(Int)
    case decoding(Error)
    /// The document cannot be sent within the configured limit.
    case textTooLong(characters: Int, limit: Int)
    case busy(status: Int, retryAfter: TimeInterval?)
    case incomplete
    /// Superseded by a newer analysis before the reply arrived.
    case cancelled
    /// Reply larger than `LanguageToolConfiguration.maximumResponseBytes`.
    case responseTooLarge(bytes: Int)
    /// The server answered with a redirect, which is never followed.
    case redirectRefused
}

extension LanguageToolError {
    var userMessage: String {
        switch self {
        case .invalidEndpoint: DisplayLanguage.formatted("Enter a server address such as http://localhost:8081.")
        case .badStatus(400): DisplayLanguage.formatted("LanguageTool rejected the check. Try Automatic under Writing language.")
        case .badStatus(401), .badStatus(403): DisplayLanguage.formatted("The server denied access. Check its access settings.")
        case .badStatus(404): DisplayLanguage.formatted("The server could not find /v2/check. Verify the server address.")
        case .badStatus(413): DisplayLanguage.formatted("The server rejected the request size. Use a smaller request size in Grammar settings or check a shorter passage.")
        case let .busy(status, retryAfter):
            if let retryAfter, retryAfter > 0 {
                DisplayLanguage.formatted("The server requested a wait of \(Duration.seconds(retryAfter).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], maximumUnitCount: 2).locale(DisplayLanguage.formattingLocale))).")
            } else {
                status == 429 ? DisplayLanguage.formatted("LanguageTool is limiting requests.") : DisplayLanguage.formatted("LanguageTool is temporarily unavailable.")
            }
        case .badStatus(408), .badStatus(500 ... 599): DisplayLanguage.formatted("The LanguageTool server could not complete the request.")
        case let .badStatus(code): DisplayLanguage.formatted("LanguageTool returned HTTP \(code). Check the server configuration.")
        case let .textTooLong(_, limit): DisplayLanguage.formatted("This text exceeds the \(limit.formatted())-character LanguageTool limit in Grammar settings.")
        case let .transport(error):
            switch (error as? URLError)?.code {
            case .timedOut: DisplayLanguage.formatted("LanguageTool took too long to respond. It may still be starting.")
            case .cannotFindHost, .dnsLookupFailed: DisplayLanguage.formatted("The server name could not be found. Verify the address and network connection.")
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRequired, .clientCertificateRejected:
                DisplayLanguage.formatted("The secure connection failed. Check the server’s certificate.")
            case .appTransportSecurityRequiresSecureConnection: DisplayLanguage.formatted("macOS requires HTTPS for this server address.")
            case .networkConnectionLost: DisplayLanguage.formatted("The connection to LanguageTool was interrupted.")
            case .dataNotAllowed: DisplayLanguage.formatted("macOS has restricted the connection. Check Local Network access in System Settings.")
            case .notConnectedToInternet: DisplayLanguage.formatted("The network is unavailable. Check your connection to the server.")
            default: DisplayLanguage.formatted("LanguageTool is unreachable. Check that the server is running.")
            }
        case .decoding: DisplayLanguage.formatted("The server returned an invalid LanguageTool response. Check its address.")
        case .incomplete: DisplayLanguage.formatted("LanguageTool returned an incomplete check. Try a shorter passage or check the server limits.")
        case .redirectRefused: DisplayLanguage.formatted("The server redirected the check. Enter the final server address directly.")
        case .responseTooLarge: DisplayLanguage.formatted("The server response was too large. Try a shorter passage.")
        case .cancelled: DisplayLanguage.formatted("The check was cancelled.")
        }
    }

    var checkMessage: String {
        retriesAutomatically ? DisplayLanguage.formatted("\(userMessage) Retrying automatically.") : userMessage
    }

    var retriesAutomatically: Bool {
        switch self {
        case .busy, .badStatus(408), .badStatus(500 ... 599), .decoding: true
        case let .transport(error):
            switch (error as? URLError)?.code {
            case .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .networkConnectionLost,
                 .notConnectedToInternet, .resourceUnavailable, .dataNotAllowed: true
            default: false
            }
        default: false
        }
    }
}

// MARK: - Wire Format

struct LanguageToolLanguage: Decodable, Sendable {
    let longCode: String
    let name: String

    var displayName: String {
        SupportedLanguage(localeIdentifier: longCode, fallback: name).pickerLabel
    }
}

/// One match from `/v2/check`.
struct LanguageToolMatch: Decodable {
    struct Replacement: Decodable {
        let value: String
    }

    struct Rule: Decodable {
        struct Category: Decodable {
            let id: String
        }

        let id: String
        let description: String?
        let category: Category
        /// Internationalization Tag Set classification, set per rule. Optional
        /// because custom and older rules omit it.
        let issueType: String?
    }

    let message: String
    /// Offset in UTF-16 code units, because the server is Java.
    let offset: Int
    /// Length in UTF-16 code units.
    let length: Int
    let replacements: [Replacement]
    let rule: Rule
}

/// Response envelope. A single unexpected match is skipped rather than failing
/// the whole reply, since any LanguageTool-compatible proxy may add fields.
struct LanguageToolResponse: Decodable {
    let matches: [LanguageToolMatch]

    private enum CodingKeys: String, CodingKey {
        case matches, warnings
    }

    private struct Skippable: Decodable {
        let match: LanguageToolMatch?

        init(from decoder: Decoder) throws {
            match = try? LanguageToolMatch(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        struct Warnings: Decodable { let incompleteResults: Bool? }
        if try container.decodeIfPresent(Warnings.self, forKey: .warnings)?.incompleteResults == true {
            throw LanguageToolError.incomplete
        }
        let skippable = try container.decode([Skippable].self, forKey: .matches)
        matches = skippable.compactMap(\.match)
        if !skippable.isEmpty, matches.isEmpty {
            throw DecodingError.dataCorruptedError(forKey: .matches, in: container, debugDescription: "No readable matches")
        }
    }
}

// MARK: - Client

/// Sends text to a LanguageTool-compatible server and converts the reply into
/// the same `GrammarErrorModel` values the Rust engine produces.
final class LanguageToolClient: Sendable {
    /// Namespace for rule identifiers so dismissals cannot collide with Harper's.
    static let lintIdPrefix = "LanguageTool"
    static let probeText = "She dont like it."

    /// Shared instance, so the connection pool is reused across analyses.
    static let shared = LanguageToolClient(isSelected: { configuration in
        let preferences = UserPreferences.shared
        return preferences.selectedGrammarEngine == .languageTool && LanguageToolProfile(preferences).configuration == configuration
    })

    private let session: URLSession
    let connection = LanguageToolConnection()
    let isSelected: (@MainActor @Sendable (LanguageToolConfiguration) -> Bool)?

    /// URLSession serializes a task's delegate callbacks. Check headers and chunks before buffering.
    private final class ResponseReader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let result = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        private var body = Data()
        let maximumBytes: Int
        init(maximumBytes: Int) {
            self.maximumBytes = maximumBytes
        }

        func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                        newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void)
        {
            completionHandler(nil)
        }

        func urlSession(_: URLSession, dataTask _: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void)
        {
            do {
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                switch http.statusCode {
                case 200 ..< 300: break
                case 300 ..< 400: throw LanguageToolError.redirectRefused
                case 429, 503:
                    throw LanguageToolError.busy(status: http.statusCode, retryAfter: LanguageToolClient.retryAfter(http.value(forHTTPHeaderField: "Retry-After")))
                default: throw LanguageToolError.badStatus(http.statusCode)
                }
                guard response.expectedContentLength <= maximumBytes else {
                    throw LanguageToolError.responseTooLarge(bytes: Int(clamping: response.expectedContentLength))
                }
                completionHandler(.allow)
            } catch {
                result.continuation.finish(throwing: error)
                completionHandler(.cancel)
            }
        }

        func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard data.count <= maximumBytes - body.count else {
                result.continuation.finish(throwing: LanguageToolError.responseTooLarge(bytes: body.count + data.count))
                dataTask.cancel()
                return
            }
            body.append(data)
        }

        func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: Error?) {
            if let error {
                result.continuation.finish(throwing: error)
            } else {
                result.continuation.yield(body)
                result.continuation.finish()
            }
        }
    }

    init(session: URLSession? = nil, isSelected: (@MainActor @Sendable (LanguageToolConfiguration) -> Bool)? = nil) {
        self.isSelected = isSelected
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForResource = LanguageToolConfiguration.resourceTimeout
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.httpCookieAcceptPolicy = .never
            configuration.httpShouldSetCookies = false
            configuration.urlCredentialStorage = nil
            // Keep document checks on the direct route to the configured server.
            configuration.connectionProxyDictionary = [:]
            self.session = URLSession(configuration: configuration)
        }
    }

    /// Check `text` and return errors in TextWarden's own model.
    ///
    /// - Parameter respectCooldown: Pass `false` for a deliberate user action,
    ///   such as Test Connection, which must reach a server the user has just
    ///   fixed rather than report the failure that is still being waited out.
    func check(
        text: String,
        configuration: LanguageToolConfiguration,
        respectCooldown: Bool = true
    ) async throws -> [GrammarErrorModel] {
        guard !text.isEmpty else { return [] }

        let characters = text.utf16.count
        guard characters <= GrammarTextLimit.maximum else { throw GrammarTextLimit.exceeded }
        guard configuration.isLocal || characters <= configuration.characterLimit else {
            throw LanguageToolError.textTooLong(characters: characters, limit: configuration.characterLimit)
        }

        let sequence = try await connection.begin(configuration, automatic: respectCooldown)
        do {
            let errors: [GrammarErrorModel] = if characters <= configuration.characterLimit {
                try await performCheck(text, configuration: configuration)
            } else {
                try await checkLocalPassages(text, configuration: configuration)
            }
            try Task.checkCancellation()
            await connection.finish(configuration, sequence: sequence, error: nil, client: self, successfulProbe: !respectCooldown)
            return errors
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw LanguageToolError.cancelled
            }
            if case LanguageToolError.textTooLong = error { throw error }
            let failure = error as? LanguageToolError ?? .transport(error)
            await connection.finish(configuration, sequence: sequence, error: failure, client: self)
            throw failure
        }
    }

    private func checkLocalPassages(_ text: String, configuration: LanguageToolConfiguration) async throws -> [GrammarErrorModel] {
        var remaining = text[...]
        var scalarOffset = 0
        var errors: [GrammarErrorModel] = []
        while !remaining.isEmpty {
            try Task.checkCancellation()
            let end = try Self.passageEnd(in: remaining, limit: configuration.characterLimit)
            let passage = String(remaining[..<end])
            let matches = try await performCheck(passage, configuration: configuration, scalarOffset: scalarOffset)
            errors.append(contentsOf: matches.prefix(LanguageToolConfiguration.maximumMatches - errors.count))
            scalarOffset += passage.unicodeScalars.count
            remaining = remaining[end...]
        }
        return errors
    }

    /// Keep sentences together where possible. Never cut inside a grapheme.
    private static func passageEnd(in text: Substring, limit: Int) throws -> String.Index {
        var end = text.startIndex
        var sentenceEnd: String.Index?
        var wordEnd: String.Index?
        var units = 0
        var previous: Character?
        while end < text.endIndex {
            let character = text[end]
            units += character.utf16.count
            guard units <= limit else {
                guard end > text.startIndex else { throw LanguageToolError.textTooLong(characters: units, limit: limit) }
                return sentenceEnd ?? wordEnd ?? end
            }
            end = text.index(after: end)
            if character.isWhitespace {
                wordEnd = end
                if character.isNewline || previous.map({ ".!?。！？".contains($0) }) == true { sentenceEnd = end }
            }
            previous = character
        }
        return end
    }

    private func performCheck(_ text: String, configuration: LanguageToolConfiguration, scalarOffset: Int = 0) async throws -> [GrammarErrorModel] {
        let data = try await responseData(for: Self.makeRequest(text: text, configuration: configuration))
        return try Self.convert(responseData: data, in: text, scalarOffset: scalarOffset)
    }

    func availableLanguages(for configuration: LanguageToolConfiguration) async throws -> [LanguageToolLanguage] {
        let url = configuration.checkURL.deletingLastPathComponent().appendingPathComponent("languages")
        var request = URLRequest(url: url, timeoutInterval: configuration.timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data = try await responseData(for: request)
        let languages = try JSONDecoder().decode([LanguageToolLanguage].self, from: data)
        var seen: Set = ["auto"]
        return languages.prefix(1000)
            .filter { !$0.longCode.isEmpty && !$0.name.isEmpty && seen.insert($0.longCode).inserted }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    private func responseData(for request: URLRequest) async throws -> Data {
        try await Self.readBoundedResponse(for: request, session: session)
    }

    static func readBoundedResponse(for request: URLRequest, session: URLSession, maximumBytes: Int = LanguageToolConfiguration.maximumResponseBytes) async throws -> Data {
        let reader = ResponseReader(maximumBytes: maximumBytes)
        let task = session.dataTask(with: request)
        task.delegate = reader
        let data = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            task.resume()
            var iterator = reader.result.stream.makeAsyncIterator()
            guard let data = try await iterator.next() else { throw CancellationError() }
            return data
        } onCancel: {
            task.cancel()
        }
        try Task.checkCancellation()
        return data
    }

    static func retryAfter(_ header: String?, now: Date = Date()) -> TimeInterval? {
        guard let value = header?.trimmingCharacters(in: .whitespaces) else { return nil }
        if let seconds = UInt32(value) { return TimeInterval(seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss 'GMT'"
        return formatter.date(from: value).map { max(0, $0.timeIntervalSince(now)) }
    }

    // MARK: - Request

    static func makeRequest(text: String, configuration: LanguageToolConfiguration) -> URLRequest {
        var request = URLRequest(url: configuration.checkURL)
        request.httpMethod = "POST"
        request.timeoutInterval = configuration.timeout(forCharacters: text.count)
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var fields = [("text", text), ("language", configuration.language)]
        if configuration.language == "auto", !configuration.preferredVariants.isEmpty {
            fields.append(("preferredVariants", configuration.preferredVariants.joined(separator: ",")))
        }
        if !configuration.disabledRules.isEmpty { fields.append(("disabledRules", configuration.disabledRules.joined(separator: ","))) }
        if !configuration.disabledCategories.isEmpty { fields.append(("disabledCategories", configuration.disabledCategories.joined(separator: ","))) }
        request.httpBody = formEncodedBody(fields)
        return request
    }

    /// Percent-encode a form body.
    ///
    /// `URLComponents` leaves `+` alone because it is legal in a query, but a
    /// form decoder reads `+` as a space. Encoding everything outside the RFC
    /// 3986 unreserved set keeps the server's view of the text identical to the
    /// user's; otherwise "C++" is analyzed as "C  " and the resulting match is
    /// mapped back onto text the server never saw.
    static func formEncodedBody(_ fields: [(String, String)]) -> Data? {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = fields.map { name, value in
            let encodedName = name.addingPercentEncoding(withAllowedCharacters: unreserved) ?? name
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
            return "\(encodedName)=\(encodedValue)"
        }
        return encoded.joined(separator: "&").data(using: .utf8)
    }

    // MARK: - Conversion

    /// Decode a `/v2/check` reply and convert it to TextWarden's model.
    static func convert(responseData: Data, in text: String, scalarOffset: Int = 0) throws -> [GrammarErrorModel] {
        let decoded: LanguageToolResponse
        do {
            decoded = try JSONDecoder().decode(LanguageToolResponse.self, from: responseData)
        } catch let failure as LanguageToolError {
            throw failure
        } catch {
            throw LanguageToolError.decoding(error)
        }
        return convert(matches: Array(decoded.matches.prefix(LanguageToolConfiguration.maximumMatches)), in: text, scalarOffset: scalarOffset)
    }

    /// Convert matches, dropping any whose range cannot be mapped safely onto
    /// the analyzed text.
    static func convert(matches: [LanguageToolMatch], in text: String, scalarOffset: Int = 0) -> [GrammarErrorModel] {
        guard !matches.isEmpty else { return [] }
        let scalarByUTF16 = scalarOffsets(in: text)
        // Downstream positioning and replacement need Character boundaries, not
        // merely scalar ones, so a range splitting a grapheme is discarded here
        // rather than producing a suggestion that silently cannot be applied.
        let graphemeBoundaries = TextIndexConverter.stringIndicesByScalarOffset(in: text)

        return matches.compactMap { match in
            guard match.offset >= 0, match.length > 0 else { return nil }
            // Server-supplied integers: a sum that overflows would trap.
            let (utf16End, overflowed) = match.offset.addingReportingOverflow(match.length)
            guard !overflowed,
                  let start = scalarByUTF16[match.offset],
                  let end = scalarByUTF16[utf16End],
                  start < end,
                  graphemeBoundaries[start] != nil,
                  graphemeBoundaries[end] != nil
            else {
                return nil
            }

            // LanguageTool labels article agreement as a misspelling, but both articles are valid words.
            let category = match.rule.id == "EN_A_VS_AN" ? "Grammar" : category(forCategory: match.rule.category.id, issueType: match.rule.issueType)

            let ruleName = match.rule.description?.trimmingCharacters(in: .whitespacesAndNewlines)
            return GrammarErrorModel(
                start: scalarOffset + start,
                end: scalarOffset + end,
                message: match.message,
                severity: severity(forTextWardenCategory: category),
                category: category,
                lintId: "\(lintIdPrefix)::\(match.rule.id)",
                ruleName: ruleName.flatMap { $0.isEmpty ? nil : $0 } ?? "\(category) (\(match.rule.id))",
                suggestions: match.replacements.map(\.value)
            )
        }
    }

    /// Map every UTF-16 boundary in `text` to its Unicode scalar offset in one
    /// pass, so a response with many matches stays linear in the text length.
    private static func scalarOffsets(in text: String) -> [Int: Int] {
        var map = [0: 0]
        var utf16Offset = 0
        var scalarOffset = 0
        for scalar in text.unicodeScalars {
            utf16Offset += UTF16.width(scalar)
            scalarOffset += 1
            map[utf16Offset] = scalarOffset
        }
        return map
    }

    /// Fold LanguageTool's categories into the names TextWarden already shows,
    /// so existing per-category preferences keep working without migration.
    static let categories = [
        "TYPOS": "Spelling",
        "MISSPELLING": "Spelling",
        "COMPOUNDING": "Spelling",
        "GRAMMAR": "Grammar",
        "PUNCTUATION": "Punctuation",
        "TYPOGRAPHY": "Formatting",
        "CASING": "Capitalization",
        "CONFUSED_WORDS": "WordChoice",
        "FALSE_FRIENDS": "WordChoice",
        "COLLOCATIONS": "WordChoice",
        "REDUNDANCY": "Redundancy",
        "STYLE": "Style",
        "PLAIN_ENGLISH": "Style",
        "CREATIVE_WRITING": "Style",
        "SEMANTICS": "Usage",
        "IDIOMS": "Usage",
        "REPETITIONS": "Repetition",
        "REPETITIONS_STYLE": "Repetition",
        "REGIONALISMS": "Regionalism",
        "NONSTANDARD_PHRASES": "Nonstandard",
        "BARBARISM": "Nonstandard",
    ]

    static let supportedCategories = Set(categories.values).union(["Miscellaneous"])

    static func category(forLanguageToolCategory id: String) -> String {
        categories[id.uppercased()] ?? "Miscellaneous"
    }

    /// Second signal for a rule whose category TextWarden does not recognise.
    ///
    /// `issueType` comes from the Internationalization Tag Set and is set per
    /// rule, so it frequently classifies a match that arrived under a custom or
    /// server-specific category grouping. Consulted only after the category map
    /// has declined, so the documented category behaviour never changes.
    static func category(forIssueType issueType: String) -> String {
        switch issueType.lowercased() {
        case "misspelling": "Spelling"
        case "grammar": "Grammar"
        case "terminology": "WordChoice"
        case "typographical", "whitespace", "formatting": "Formatting"
        case "duplication": "Repetition"
        case "style", "register": "Style"
        case "locale-violation", "locale-specific-content": "Regionalism"
        case "non-conformance": "Nonstandard"
        default: "Miscellaneous"
        }
    }

    /// Resolve one rule to a TextWarden category, category identifier first.
    static func category(forCategory id: String, issueType: String?) -> String {
        let mapped = category(forLanguageToolCategory: id)
        guard mapped == "Miscellaneous", let issueType, !issueType.isEmpty else { return mapped }
        return category(forIssueType: issueType)
    }

    /// LanguageTool has no severity field, so derive one from the category the
    /// match was folded into.
    static func severity(forTextWardenCategory category: String) -> GrammarErrorSeverity {
        switch category {
        case "Spelling", "Grammar": .error
        case "Style", "Redundancy", "Repetition", "Regionalism": .info
        default: .warning
        }
    }

    /// Severity for a LanguageTool category identifier.
    static func severity(forCategory id: String) -> GrammarErrorSeverity {
        severity(forTextWardenCategory: category(forLanguageToolCategory: id))
    }
}
