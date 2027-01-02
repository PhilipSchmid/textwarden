import Foundation
import Security
@testable import TextWarden
import XCTest

final class WritingProviderTests: XCTestCase {
    func testProviderCatalogMatchesOnlyVisibleNamesAndIdentifiers() {
        let first = WritingModelChoice(id: "vendor/alpha", name: "First model")
        let second = WritingModelChoice(id: "vendor/beta", name: "Second model")
        let choices = [first, second]
        XCTAssertEqual(WritingModelChoice.matching(choices, search: "  "), choices)
        XCTAssertEqual(WritingModelChoice.matching(choices, search: " beta "), [second])
        XCTAssertEqual(WritingModelChoice.matching(choices, search: "FIRST"), [first])
        XCTAssertTrue(WritingModelChoice.matching(choices, search: "absent").isEmpty)
    }

    func testProviderSetupAndRecoveryUseTheDisplayLanguage() {
        for language in DisplayLanguage.languages where language.code != "en" {
            for key in ["Test connection", "Can’t reach Ollama. Start it on this Mac and retry."] {
                XCTAssertNotEqual(DisplayLanguage.text(key, in: language.code), key, language.code)
            }
            let step = DisplayLanguage.formatted("Step \(2) of \(5)", in: language.code)
            XCTAssertFalse(step.contains("%"), language.code)
            XCTAssertFalse(step.isEmpty, language.code)
        }
        XCTAssertEqual(DisplayLanguage.formatted("Step \(2) of \(5)", in: "de"), "Schritt 2 von 5")
        XCTAssertEqual(DisplayLanguage.formatted("Connect to \("Ollama")", in: "de"), "Verbindung zu Ollama herstellen")
    }

    @MainActor func testDailyLimitPersistsAndPreservesExistingConsent() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: url) }
        let settings = WritingSettings(defaults: defaults, usageURL: url)
        XCTAssertEqual(settings.dailyLimit, 20)
        XCTAssertFalse(settings.automatic)
        let server = connection(.ollama)
        try settings.select(server)
        settings.verified(true)
        try defaults.set(JSONEncoder().encode(server), forKey: "writingAutomatic")
        let existing = WritingSettings(defaults: defaults, usageURL: url)
        XCTAssertTrue(existing.automatic)
        XCTAssertEqual(existing.dailyLimit, 5)
        existing.setDailyLimit(10)
        existing.setDailyLimit(1234)
        XCTAssertEqual(WritingSettings(defaults: defaults, usageURL: url).dailyLimit, 10)
        let start = Calendar.current.startOfDay(for: Date())
        for index in 0 ..< 10 {
            _ = try existing.meter.reserve(connection: server, automatic: true, maximum: 0, limit: 0, now: start.addingTimeInterval(Double(index * 300)), dailyLimit: existing.dailyLimit)
        }
        let later = start.addingTimeInterval(3100)
        XCTAssertThrowsError(try existing.meter.reserve(connection: server, automatic: true, maximum: 0, limit: 0, now: later, dailyLimit: existing.dailyLimit)) {
            XCTAssertEqual($0 as? WritingFailure, .budget)
        }
        _ = try existing.meter.reserve(connection: server, automatic: false, maximum: 0, limit: 0, now: later)
        _ = try existing.meter.reserve(connection: server, automatic: true, maximum: 0, limit: 0, now: later.addingTimeInterval(86400), dailyLimit: existing.dailyLimit)
    }

    @MainActor func testConnectionRequiresBothWritingAndUsableStyleEdits() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            session.invalidateAndCancel()
            StubURLProtocol.reset()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let settings = WritingSettings(defaults: defaults, usageURL: url)
        try settings.select(connection(.ollama))
        let engine = WritingEngine(settings: settings, transport: WritingTransport(session: session))
        for expected: WritingFailure? in [nil, .unsupported, .ollamaModelMissing] {
            StubURLProtocol.reset()
            StubURLProtocol.handler = { request in
                let url = try XCTUnwrap(request.url)
                if expected == .ollamaModelMissing, StubURLProtocol.requestCount == 3 {
                    let missing = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil))
                    return (missing, Data())
                }
                let response = StubURLProtocol.okResponse(for: url.absoluteString)
                if url.path == "/api/show" { return (response, Data(#"{"model_info":{"general.architecture":"test"}}"#.utf8)) }
                let content = StubURLProtocol.requestCount == 2 ? "Hello" : expected == nil ?
                    #"{"suggestions":[{"original":"Due to the fact that","suggested":"Because","explanation":"More direct."}]}"# : #"{"suggestions":[]}"#
                return try (response, JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content], "finish_reason": "stop"]]]))
            }
            do {
                try await engine.testConnection()
                XCTAssertNil(expected)
            } catch {
                XCTAssertNotNil(expected)
                XCTAssertEqual(error as? WritingFailure, expected)
            }
            XCTAssertEqual(settings.styleVerified, expected == nil)
            XCTAssertFalse(settings.automatic)
            XCTAssertEqual(StubURLProtocol.requestCount, expected == .ollamaModelMissing ? 3 : 4)
        }
        XCTAssertEqual(settings.usage.first?.calls, 5)
        XCTAssertNotEqual(WritingProviderSettings.amount(0.0012), WritingProviderSettings.amount(0))
        XCTAssertNotEqual(WritingProviderSettings.amount(0.00001), WritingProviderSettings.amount(0))
    }

    func testSelectedEditsPreserveSeparatorsWithoutChangingNewDrafts() {
        XCTAssertEqual(WritingEngine.preservingSpacing("We are reviewing 17 reports.", in: " We are currently reviewing 17 reports."), " We are reviewing 17 reports.")
        XCTAssertEqual(WritingEngine.preservingSpacing("  New words.\n", in: "\tOld words.\r\n"), "\tNew words.\r\n")
        XCTAssertEqual(WritingEngine.preservingSpacing(" New words. ", in: "Old words."), "New words.")
        XCTAssertEqual(WritingEngine.preservingSpacing(" A new draft.\n", in: nil), " A new draft.\n")
    }

    private func connection(_ provider: WritingProvider = .compatible) -> WritingConnection {
        var value = WritingConnection(provider)
        value.model = provider == .openRouter ? "example/writer" : "writer"
        value.upstream = "example"
        return value
    }

    @MainActor func testBackgroundConsentIsBoundToTheExactConnection() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let settings = WritingSettings(defaults: defaults, usageURL: url)
        var server = connection(.ollama)
        try settings.select(server)
        settings.verified(true)
        settings.setAutomatic(true)
        XCTAssertTrue(WritingSettings(defaults: defaults, usageURL: url).automatic)
        server.model = "different"
        try defaults.set(JSONEncoder().encode(server), forKey: "writingConnection")
        let restored = WritingSettings(defaults: defaults, usageURL: url)
        XCTAssertFalse(restored.automatic)
        XCTAssertFalse(restored.styleVerified)
    }

    @MainActor func testNewAllowancePreservesExplicitLimits() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertEqual(WritingSettings(defaults: defaults, usageURL: url).limit, 10)
        for amount in [0.0, 1.0, 27.5] {
            defaults.set(amount, forKey: "writingMonthlyLimit")
            XCTAssertEqual(WritingSettings(defaults: defaults, usageURL: url).limit, amount)
        }
    }

    func testProviderTokenCountsAndReportedCost() throws {
        let chat = Data(#"{"choices":[{"message":{"content":"Edited"},"finish_reason":"stop"}],"usage":{"prompt_tokens":120,"completion_tokens":45,"cost":0.012}}"#.utf8)
        for provider in [WritingProvider.openAI, .xAI, .lumo, .compatible, .ollama, .openRouter] {
            let reply = try WritingTransport.decode(chat, provider: provider)
            XCTAssertEqual(reply.input, 120)
            XCTAssertEqual(reply.output, 45)
            XCTAssertEqual(reply.cost, provider == .openRouter ? 0.012 : nil)
        }
        let messages = Data(#"{"content":[{"type":"text","text":"Edited"}],"stop_reason":"end_turn","usage":{"input_tokens":100,"output_tokens":24}}"#.utf8)
        let reply = try WritingTransport.decode(messages, provider: .anthropic)
        XCTAssertEqual(reply.input, 100)
        XCTAssertEqual(reply.output, 24)
        XCTAssertNil(reply.cost)
        XCTAssertTrue(WritingConnection(.openAI).model.isEmpty)
    }

    @MainActor func testLocalOllamaKeepsPaidAndUnpricedHistoryWithoutSpendingAllowance() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("usage.json")
        let settings = WritingSettings(defaults: defaults, usageURL: url)
        let now = Date()
        let paid = connection(.openAI)
        try settings.select(paid, quote: WritingQuote(paid, rates: WritingRates(input: 1, output: 2)))
        let ticket = try settings.reserve(paid, automatic: false, maximum: 0.25) {}
        try settings.meter.settle(ticket, input: 100, output: 25, reported: 0.02, estimated: 0.03, now: now)
        // An interrupted request keeps its reservation until its cost is known.
        _ = try settings.reserve(paid, automatic: false, maximum: 0.05) {}
        settings.setLimit(0)
        let local = connection(.ollama)
        try settings.select(local)
        let free = try settings.reserve(local, automatic: false, maximum: 0) {}
        try settings.meter.settle(free, input: 199, output: 75, reported: nil, estimated: 0, now: now)
        let restored = WritingSettings(defaults: defaults, usageURL: url)
        XCTAssertEqual(restored.limit, 0)
        XCTAssertTrue(restored.connection.isLocalOllama)
        let usage = try XCTUnwrap(restored.usage.first { $0.provider == .ollama })
        XCTAssertEqual(usage.calls, 1)
        XCTAssertEqual(usage.inputTokens, 199)
        XCTAssertEqual(usage.outputTokens, 75)
        XCTAssertFalse(usage.showsCostDetails)
        let earlier = try XCTUnwrap(restored.usage.first { $0.provider == .openAI })
        XCTAssertTrue(earlier.showsCostDetails)
        XCTAssertEqual(earlier.reported, 0.02)
        XCTAssertEqual(earlier.estimated, 0.05, accuracy: 0.000001)
        var remote = local
        remote.address = "https://example.org/v1"
        XCTAssertFalse(remote.isLocalOllama)
        XCTAssertThrowsError(try restored.meter.reserve(connection: remote, automatic: false, maximum: nil, limit: 0, now: now))
        // An earlier version allowed unpriced manual usage.
        var legacy = try restored.meter.read(now: now)
        let index = try XCTUnwrap(legacy.rows.firstIndex { $0.provider == .ollama })
        legacy.rows[index].unknown = 1
        try JSONEncoder().encode(legacy).write(to: restored.meter.url)
        XCTAssertThrowsError(try restored.meter.reserve(connection: paid, automatic: false, maximum: 0.01, limit: 10, now: now)) {
            XCTAssertEqual($0 as? WritingFailure, .unknownSpend)
        }
        _ = try restored.meter.reserve(connection: local, automatic: false, maximum: 0, limit: 0, now: now)
        try restored.select(paid)
        restored.refresh()
        XCTAssertTrue(try XCTUnwrap(restored.usage.first { $0.provider == .ollama }).showsCostDetails)
        XCTAssertEqual(try restored.meter.read(now: now).total, 0.07, accuracy: 0.000001)
        XCTAssertEqual(restored.limit, 0)
    }

    @MainActor func testHardLimitStopsEveryWritingActionBeforeSending() async throws {
        guard BuildInfo.isDevelopment else { throw XCTSkip("Never replace a production credential") }
        let server = connection(.openAI)
        let quote = try XCTUnwrap(WritingQuote(server, rates: WritingRates(input: 0.75, output: 4.5)))
        guard !WritingCredential.exists(server) else { throw XCTSkip("Keep the existing session credential") }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        StubURLProtocol.reset()
        try WritingCredential.save(UUID().uuidString, for: server)
        defer {
            try? WritingCredential.remove(server)
            session.invalidateAndCancel()
            StubURLProtocol.reset()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let settings = WritingSettings(defaults: defaults, usageURL: url)
        try settings.select(server, quote: quote)
        settings.verified(true)
        settings.setAutomatic(true)
        let prefs = UserPreferences(defaults: defaults)
        prefs.enableStyleChecking = true
        XCTAssertTrue(prefs.isEnabled)
        let transport = WritingTransport(session: session)
        let engine = WritingEngine(settings: settings, transport: transport, preferences: prefs)
        let text = "Due to the fact that the meeting is currently underway, we will wait."
        func blocked(_ failure: WritingFailure, _ action: () async throws -> Void) async {
            do {
                try await action()
                XCTFail("Unexpectedly allowed writing")
            } catch {
                XCTAssertEqual(error as? WritingFailure, failure)
                XCTAssertEqual(FoundationModelsError.safeMessage(for: error), failure.localizedDescription)
                XCTAssertEqual(QuickRewriteStatus.failureMessage(for: error, cancelled: false), failure.localizedDescription)
            }
        }
        for limit in [0.0, 0.0001] {
            settings.setLimit(limit)
            await blocked(.monthlyLimit) { try await engine.testConnection() }
            await blocked(.monthlyLimit) { try await engine.testStyleReview() }
            await blocked(.monthlyLimit) { _ = try await engine.generateText(instruction: "Greet Sam", context: .empty, style: .default) }
            await blocked(.monthlyLimit) { _ = try await engine.rewriteSelection(text, style: .concise, preset: .consistent, customVocabulary: []) }
            for automatic in [false, true] {
                await blocked(.monthlyLimit) { _ = try await engine.analyzeStyle(text, style: .concise, automatic: automatic) }
            }
            XCTAssertEqual(settings.status, WritingFailure.monthlyLimit.localizedDescription)
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 0)
        XCTAssertTrue(settings.usage.isEmpty)
        for provider in [WritingProvider.compatible, .ollama] {
            var unpriced = connection(provider)
            if provider.customServer { unpriced.address = "https://example.invalid/v1" }
            try settings.select(unpriced)
            let other = WritingEngine(settings: settings, transport: transport, preferences: prefs)
            await blocked(.billingConsent) { try await other.testConnection() }
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 0)
        try settings.select(server, quote: quote)
        settings.setLimit(0.011)
        StubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let json = #"{"choices":[{"message":{"content":"Hello"},"finish_reason":"stop"}]}"#
            return (StubURLProtocol.okResponse(for: url.absoluteString), Data(json.utf8))
        }
        let fresh = WritingEngine(settings: settings, transport: transport, preferences: prefs)
        await blocked(.monthlyLimit) { try await fresh.testConnection() }
        XCTAssertEqual(StubURLProtocol.requestCount, 1, "The first sample used the available reservation")
        XCTAssertEqual(settings.usage.first?.calls, 1)
        let restored = WritingSettings(defaults: defaults, usageURL: url)
        XCTAssertEqual(restored.limit, settings.limit)
        await blocked(.monthlyLimit) { try await WritingEngine(settings: restored, transport: transport, preferences: prefs).testTextGeneration() }
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
    }

    func testProviderCatalogFetchesFreshResultsWithoutFallback() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); StubURLProtocol.reset() }
        StubURLProtocol.reset()
        let transport = WritingTransport(session: session)
        XCTAssertNil(WritingTransport.shared.session.configuration.urlCache)
        XCTAssertEqual(WritingTransport.shared.session.configuration.requestCachePolicy, .reloadIgnoringLocalCacheData)
        let server = WritingConnection(.openAI)
        let key = UUID().uuidString
        StubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            if url.host == "developers.openai.com" {
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                let table = "Prices per 1M tokens.\n### Standard pricing data\n| Model | Input | Output |\n| writer-\(StubURLProtocol.requestCount - 1) | $1 | $2 |"
                return (StubURLProtocol.okResponse(for: url.absoluteString), Data(table.utf8))
            }
            XCTAssertEqual(url.absoluteString, "https://api.openai.com/v1/models")
            if StubURLProtocol.requestCount == 5 { throw URLError(.notConnectedToInternet) }
            let id = "writer-\(StubURLProtocol.requestCount)"
            return try (StubURLProtocol.okResponse(for: url.absoluteString), JSONSerialization.data(withJSONObject: ["data": [["id": id]]]))
        }
        for count in 1 ... 2 {
            let choices = try await transport.modelChoices(for: server, enteredKey: key)
            XCTAssertEqual(choices.map(\.id), ["writer-\(count * 2 - 1)"])
            XCTAssertEqual(choices.first?.rates, WritingRates(input: 1, output: 2))
        }
        do {
            _ = try await transport.modelChoices(for: server, enteredKey: key)
            XCTFail("Returned a cached model")
        } catch {
            XCTAssertEqual(error as? WritingFailure, .offline)
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 5)
    }

    func testCatalogsSendOnlyMetadataAndUseTheRightCredential() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        let transport = WritingTransport(session: session)
        defer { session.invalidateAndCancel(); StubURLProtocol.reset() }
        let key = UUID().uuidString
        for provider in WritingProvider.allCases where provider != .apple {
            let server = connection(provider)
            StubURLProtocol.reset()
            StubURLProtocol.handler = { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertNil(request.httpBody)
                if url.path.hasSuffix("pricing.md") {
                    XCTAssertEqual(url, server.priceSource)
                    XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                    XCTAssertNil(request.value(forHTTPHeaderField: "x-api-key"))
                    let table = provider == .openAI
                        ? "Prices per 1M tokens.\n### Standard pricing data\n| Model | Input | Output |\n| sample | $1 | $2 |"
                        : "## Model pricing\n| Model | Base input tokens | Output tokens |\n| Readable name | $1 / MTok | $5 / MTok |"
                    return (StubURLProtocol.okResponse(for: url.absoluteString), Data(table.utf8))
                }
                var json: [String: Any]
                switch provider {
                case .anthropic:
                    XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), key)
                    XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                    XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
                    let first = url.query?.contains("after_id") != true
                    json = ["data": [["id": first ? "sample" : "second", "display_name": "Readable name"]], "has_more": first, "last_id": "sample"]
                case .xAI:
                    XCTAssertEqual(url.path, "/v1/language-models")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + key)
                    json = ["models": [["id": "sample", "output_modalities": ["text"], "prompt_text_token_price": 12500, "completion_text_token_price": 25000], ["id": "image", "output_modalities": ["image"]]]]
                case .openRouter:
                    XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                    json = ["data": [["id": "example/sample", "name": "Readable name", "pricing": ["prompt": "0.000001", "completion": "0.000002"], "architecture": ["output_modalities": ["text"]]], ["id": "example/image", "architecture": ["output_modalities": ["image"]]]]]
                case .ollama:
                    XCTAssertEqual(url.path, "/api/tags")
                    XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                    json = ["models": [["name": "sample"], ["name": "remote:cloud"]]]
                case .lumo:
                    XCTAssertEqual(url.absoluteString, "https://lumo-api.proton.me/v1/models")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + key)
                    json = ["data": [
                        ["id": "sample", "capabilities": ["completion_chat": true], "max_context_length": 4096],
                        ["id": "old", "archived": true, "capabilities": ["completion_chat": true]],
                        ["id": "other", "capabilities": ["completion_chat": false]],
                    ]]
                case .openAI, .compatible:
                    XCTAssertEqual(url.path, "/v1/models")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), provider == .openAI ? "Bearer " + key : nil)
                    json = ["data": [["id": "sample"], ["id": "sample"]]]
                case .apple: throw WritingFailure.invalidConfiguration
                }
                return try (StubURLProtocol.okResponse(for: url.absoluteString), JSONSerialization.data(withJSONObject: json))
            }
            let entries = try await transport.modelChoices(for: server, enteredKey: server.baseURL?.scheme == "https" ? key : nil)
            XCTAssertEqual(entries.map(\.id), provider == .anthropic ? ["sample", "second"] : [provider == .openRouter ? "example/sample" : "sample"])
            XCTAssertEqual(StubURLProtocol.requestCount, provider == .anthropic ? 3 : (provider == .openAI ? 2 : 1))
        }
    }

    func testUpstreamPickerUsesRoutingTagsAndPriceCeilings() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); StubURLProtocol.reset() }
        StubURLProtocol.reset()
        StubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.path, "/api/v1/models/example/writer/endpoints")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            let rows = [["provider_name": "Supplier", "tag": "supplier/fast", "pricing": ["prompt": "0.000001", "completion": "0.000009"]],
                        ["provider_name": "Malformed", "tag": "supplier\n", "pricing": ["prompt": "0"]],
                        ["provider_name": "Expensive", "tag": "expensive", "pricing": ["prompt": "0.001"]]]
            return try (StubURLProtocol.okResponse(for: url.absoluteString), JSONSerialization.data(withJSONObject: ["data": ["id": "example/writer", "endpoints": rows]]))
        }
        let choices = try await WritingTransport(session: session).routingChoices(for: connection(.openRouter))
        XCTAssertEqual(choices, [WritingModelChoice(id: "supplier/fast", name: "Supplier", rates: WritingRates(input: 1, output: 9))])
        var unsafe = connection(.openRouter)
        unsafe.model = "provider/.."
        do {
            _ = try await WritingTransport(session: session).routingChoices(for: unsafe)
            XCTFail("Accepted an invalid model URL")
        } catch { XCTAssertEqual(error as? WritingFailure, .invalidConfiguration) }
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
    }

    func testCredentialsStayBoundToOneDestination() throws {
        var server = connection()
        for invalid in ["http://example.org/v1", "https://key@example.org/v1", "https://example.org/v1?token=x", "https://example.org/v1#key"] {
            server.address = invalid
            XCTAssertThrowsError(try server.validate())
        }
        server.address = "https://first.invalid/v1"
        let first = server.credentialID
        server.address = "https://second.invalid/v1"
        XCTAssertNotEqual(first, server.credentialID)
        var request = try URLRequest(url: XCTUnwrap(URL(string: "https://first.invalid/v1/chat/completions")))
        XCTAssertThrowsError(try WritingCredential.authorize(&request, connection: server))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        server.address = "http://127.0.0.1:11434/v1"
        XCTAssertThrowsError(try WritingCredential.save(UUID().uuidString, for: server))
    }

    func testTransportCarriesOneActionAndNoEditorContext() throws {
        let context = GenerationContext(selectedText: nil, surroundingText: "PRIVATE_OTHER_DOCUMENT", fullTextLength: 95, cursorPosition: 8, source: .cursorWindow)
        for kind in WritingProvider.allCases where kind != .apple {
            let request = try WritingTransport.request(connection(kind),
                                                       instructions: StyleInstructions.compose(for: .concise, hasSelection: false),
                                                       content: context.composePrompt(instruction: "Write a greeting"),
                                                       styleReview: false,
                                                       preset: .consistent, rates: WritingRates(input: 1.25, output: 7.5))
            let bytes = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            let body = try XCTUnwrap(String(data: bytes, encoding: .utf8))
            XCTAssertEqual(json["reasoning_effort"] as? String, kind == .ollama ? "none" : nil)
            XCTAssertTrue(body.contains("Concise"))
            XCTAssertTrue(body.contains("Write a greeting"))
            XCTAssertFalse(body.contains("PRIVATE_OTHER_DOCUMENT"))
            for key in ["tools", "conversation", "previous_response_id"] {
                XCTAssertNil(json[key])
            }
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            if kind == .lumo {
                XCTAssertEqual(request.url?.absoluteString, "https://lumo-api.proton.me/v1/chat/completions")
                XCTAssertNotNil(json["max_tokens"])
                XCTAssertNil(json["temperature"])
            }
            if kind == .openRouter {
                let routing = try XCTUnwrap(json["provider"] as? [String: Any])
                XCTAssertEqual(routing["allow_fallbacks"] as? Bool, false)
                XCTAssertEqual(routing["only"] as? [String], ["example"])
                XCTAssertEqual(routing["max_price"] as? [String: Double], ["prompt": 1.25, "completion": 7.5, "request": 0])
            }
        }
        XCTAssertEqual(WritingEngine.vocabulary(["SecretProject", "TextWarden"], in: "I use TextWarden"), ["TextWarden"])
    }

    @MainActor func testWritingPreferencesReachEveryProviderRequest() throws {
        XCTAssertEqual(Set(UserPreferences.writingStyles), Set(WritingStyle.allCases.map(\.displayName)))
        for style in WritingStyle.allCases {
            let guidance = StyleInstructions.styleContract(style)
            XCTAssertTrue(StyleInstructions.build(for: style).contains(guidance))
            let draft = StyleInstructions.appleDraft(for: style, prompt: "Use my requested tone.")
            XCTAssertTrue(StyleInstructions.appleEdit(for: style).contains(style.description))
            XCTAssertTrue(draft.prompt.contains(style.displayName))
            XCTAssertTrue(draft.prompt.hasSuffix("Use my requested tone."))
            XCTAssertFalse(draft.instructions.contains(style.description))
            let actions = [
                (StyleInstructions.rewrite(for: style), false),
                (StyleInstructions.compose(for: style, hasSelection: false), false),
                (StyleInstructions.compose(for: style, hasSelection: true), false),
                (StyleInstructions.externalReview(for: style, customVocabulary: []), true),
            ]
            for provider in WritingProvider.allCases where provider != .apple {
                for (instructions, review) in actions {
                    var variations = Set<String>()
                    for preset in StyleTemperaturePreset.allCases {
                        let request = try WritingTransport.request(connection(provider), instructions: instructions,
                                                                   content: "Example", styleReview: review, preset: preset, rates: WritingRates(input: 1, output: 2))
                        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
                        let system = try XCTUnwrap(body["system"] as? String ?? messages.first?["content"])
                        XCTAssertTrue(system.contains(style.displayName))
                        XCTAssertTrue(system.contains(guidance))
                        XCTAssertEqual(messages.last, ["role": "user", "content": "Example"])
                        XCTAssertEqual(body[provider == .anthropic ? "output_config" : "response_format"] != nil, review)
                        XCTAssertEqual(body["temperature"] as? Double, provider.customServer ? preset.temperature : nil)
                        XCTAssertNil(body["seed"])
                        variations.insert(system)
                    }
                    XCTAssertEqual(variations.count, StyleTemperaturePreset.allCases.count)
                }
            }
        }
    }

    @MainActor func testStaleAppleStyleIsRejectedBeforeGeneration() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Apple Intelligence requires macOS 26") }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = UserPreferences(defaults: defaults)
        prefs.enableStyleChecking = true
        let engine = WritingEngine(settings: WritingSettings(defaults: defaults), preferences: prefs)
        prefs.selectedWritingStyle = "Casual"
        do {
            _ = try await engine.generateText(instruction: "Greet Sam", context: .empty, style: .default)
            XCTFail("Used a stale style")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    @MainActor func testProviderSimplificationDistinguishesUnchangedFromRejectedResponses() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            session.invalidateAndCancel()
            StubURLProtocol.reset()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let settings = WritingSettings(defaults: defaults, usageURL: directory.appendingPathComponent("usage.json"))
        try settings.select(connection(.ollama))
        settings.verified(true)
        let prefs = UserPreferences(defaults: defaults)
        prefs.enableStyleChecking = true
        let engine = WritingEngine(settings: settings, transport: WritingTransport(session: session), preferences: prefs)
        let source = "The library is currently open to visitors."
        let rewrite = "The library is open to visitors."
        func simplify(_ entries: [[String: String]]) async throws -> [String] {
            let payload = try JSONSerialization.data(withJSONObject: ["suggestions": entries])
            let output = String(decoding: payload, as: UTF8.self)
            StubURLProtocol.handler = { request in
                let url = try XCTUnwrap(request.url)
                let response = StubURLProtocol.okResponse(for: url.absoluteString)
                if url.path == "/api/show" { return (response, Data(#"{"model_info":{"general.architecture":"test"}}"#.utf8)) }
                XCTAssertEqual(url.path, "/v1/chat/completions")
                let choice = ["finish_reason": "stop", "message": ["content": output]] as [String: Any]
                return try (response, JSONSerialization.data(withJSONObject: ["choices": [choice]]))
            }
            return try await engine.simplifySentence(source, targetAudience: .general, writingStyle: .default)
        }
        let empty = try await simplify([])
        XCTAssertTrue(empty.isEmpty)
        let same = try await simplify([["original": source, "suggested": " \(source)\n", "explanation": "Clear"]])
        XCTAssertTrue(same.isEmpty)
        let changed = try await simplify([["original": source, "suggested": rewrite, "explanation": "Shorter"]])
        XCTAssertEqual(changed, [rewrite])
        for invalid in [["original": "Different source", "suggested": rewrite], ["original": source, "suggested": " "]] {
            do {
                _ = try await simplify([invalid.merging(["explanation": "Invalid"]) { old, _ in old }])
                XCTFail("Invalid provider response was treated as a completed review")
            } catch {
                XCTAssertEqual(error as? WritingFailure, .invalidReply)
            }
        }
    }

    @MainActor func testComposeOverrideAndRetryUseCurrentPreferences() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            session.invalidateAndCancel()
            StubURLProtocol.reset()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let settings = WritingSettings(defaults: defaults, usageURL: directory.appendingPathComponent("usage.json"))
        try settings.select(connection(.ollama))
        let prefs = UserPreferences(defaults: defaults)
        prefs.enableStyleChecking = true
        prefs.selectedWritingStyle = "Formal"
        for preset in StyleTemperaturePreset.allCases {
            prefs.styleTemperaturePreset = preset.rawValue
            let engine = WritingEngine(settings: settings, transport: WritingTransport(session: session), preferences: prefs)
            for seed: UInt64? in [nil, 42] {
                StubURLProtocol.reset()
                StubURLProtocol.handler = { request in
                    let url = try XCTUnwrap(request.url)
                    let response = StubURLProtocol.okResponse(for: url.absoluteString)
                    if url.path == "/api/show" { return (response, Data(#"{"model_info":{"general.architecture":"test"}}"#.utf8)) }
                    XCTAssertEqual(url.path, "/v1/chat/completions")
                    let json: Any
                    if let stream = request.httpBodyStream {
                        stream.open()
                        defer { stream.close() }
                        json = try JSONSerialization.jsonObject(with: stream)
                    } else {
                        json = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody))
                    }
                    let body = try XCTUnwrap(json as? [String: Any])
                    let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
                    XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
                    XCTAssertTrue(try XCTUnwrap(messages.first?["content"]).contains("Casual"))
                    XCTAssertFalse(try XCTUnwrap(messages.first?["content"]).contains("Formal"))
                    XCTAssertEqual(body["seed"] as? UInt64, seed)
                    XCTAssertEqual(body["temperature"] as? Double, seed == nil ? preset.temperature : preset.retryTemperature)
                    XCTAssertEqual(body["reasoning_effort"] as? String, "none")
                    return (response, Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"Hello!"}}]}"#.utf8))
                }
                _ = try await engine.generateText(instruction: "Greet Sam", context: .empty, style: .informal, variationSeed: seed)
                XCTAssertEqual(StubURLProtocol.requestCount, 2)
            }
            prefs.styleTemperaturePreset = preset == .balanced ? "creative" : "balanced"
            XCTAssertFalse(engine.current)
        }
    }

    @MainActor func testStyleInstructionsAndContextAcrossIndependentRequests() throws {
        let styles: [WritingStyle] = [.concise, .formal, .informal]
        let sources = ["First document only.", "Second independent document.", "Third independent document."]
        for provider in WritingProvider.allCases where provider != .apple {
            var systems: [String] = []
            for (index, style) in styles.enumerated() {
                let prompt = StyleInstructions.externalReview(for: style, customVocabulary: [])
                let request = try WritingTransport.request(connection(provider), instructions: prompt, content: sources[index], styleReview: true, preset: .consistent, rates: WritingRates(input: 1, output: 2))
                let body = try XCTUnwrap(request.httpBody)
                let root = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                let messages = try XCTUnwrap(root["messages"] as? [[String: String]])
                XCTAssertEqual(messages.filter { $0["role"] == "user" }, [["role": "user", "content": sources[index]]])
                XCTAssertEqual(messages.count, provider == .anthropic ? 1 : 2)
                let system = try XCTUnwrap(root["system"] as? String ?? messages.first(where: { $0["role"] == "system" })?["content"])
                XCTAssertTrue(system.contains(StyleInstructions.styleContract(style)))
                XCTAssertTrue(sources.allSatisfy { !system.contains($0) })
                systems.append(system)
            }
            XCTAssertEqual(Set(systems).count, styles.count)
        }
        let alternative = try WritingEngine.regenerationContent(text: "This passage.", previous: "Previous proposed wording.")
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(alternative.utf8)) as? [String: String])
        XCTAssertEqual(fields, ["source": "This passage.", "rejectedWording": "Previous proposed wording."])
    }

    @MainActor func testOllamaRecoveryMessagesDistinguishMissingModelFromStoppedServer() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); StubURLProtocol.reset() }
        let transport = WritingTransport(session: session)
        let local = connection(.ollama)
        StubURLProtocol.reset()
        StubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }
        do {
            try await transport.verifyLocalModel(local)
            XCTFail("Accepted absent model")
        } catch {
            XCTAssertEqual(error as? WritingFailure, .ollamaModelMissing)
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
        for (code, expected) in [(URLError.Code.cannotConnectToHost, WritingFailure.ollamaConnection), (.timedOut, .ollamaTimeout)] {
            StubURLProtocol.reset()
            StubURLProtocol.handler = { _ in throw URLError(code) }
            do {
                _ = try await transport.modelChoices(for: local, enteredKey: nil)
                XCTFail("Unexpected catalog")
            } catch {
                XCTAssertEqual(error as? WritingFailure, expected)
                XCTAssertEqual(WritingProviderSetup.message(for: error), expected.localizedDescription)
            }
            XCTAssertEqual(StubURLProtocol.requestCount, 1)
        }
    }

    func testNetworkErrorsAreSafeAndNeverReplayed() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); StubURLProtocol.reset() }
        let transport = WritingTransport(session: session)
        let url = try XCTUnwrap(URL(string: "https://writer.invalid/v1/chat/completions"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let marker = UUID().uuidString
        request.setValue("Bearer " + marker, forHTTPHeaderField: "Authorization")
        for code in [400, 401, 402, 403, 404, 408, 422, 429, 500, 503, 504] {
            StubURLProtocol.reset()
            StubURLProtocol.handler = { _ in
                (HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["Retry-After": "120"])!, Data(marker.utf8))
            }
            do {
                _ = try await transport.data(request)
                XCTFail("Accepted HTTP \(code)")
            } catch let LanguageToolError.busy(_, delay) {
                XCTAssertEqual(delay, 120)
            } catch {
                XCTAssertFalse(error.localizedDescription.contains(marker))
            }
            XCTAssertEqual(StubURLProtocol.requestCount, 1)
        }
        for code: URLError.Code in [.timedOut, .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed, .serverCertificateUntrusted] {
            StubURLProtocol.reset()
            StubURLProtocol.handler = { _ in throw URLError(code, userInfo: [NSLocalizedDescriptionKey: marker]) }
            do {
                _ = try await transport.data(request)
                XCTFail("Accepted transport failure")
            } catch {
                XCTAssertTrue(error is WritingFailure)
                XCTAssertFalse(error.localizedDescription.contains(marker))
            }
            XCTAssertEqual(StubURLProtocol.requestCount, 1)
        }
        StubURLProtocol.reset()
        StubURLProtocol.redirectTo = "https://other.invalid/v1"
        do {
            _ = try await transport.data(request)
            XCTFail("Followed redirect")
        } catch {
            XCTAssertEqual(error as? WritingFailure, .redirect)
        }
        XCTAssertEqual(StubURLProtocol.attemptedURLs, [url.absoluteString])
    }

    func testPartialAndMalformedOutputsCannotBeApplied() throws {
        let valid = #"{"choices":[{"message":{"content":"Edited"},"finish_reason":"stop"}],"usage":{"prompt_tokens":20,"completion_tokens":2}}"#
        let response = try WritingTransport.decode(Data(valid.utf8), provider: .openAI)
        XCTAssertEqual(response.text, "Edited")
        XCTAssertEqual(response.input, 20)
        for invalid in [valid.replacingOccurrences(of: "stop", with: "length"), "{}", "{", valid.replacingOccurrences(of: "Edited", with: "")] {
            XCTAssertThrowsError(try WritingTransport.decode(Data(invalid.utf8), provider: .openAI))
        }
        XCTAssertThrowsError(try WritingTransport.decode(Data(#"{"stop_reason":"max_tokens","content":[{"type":"text","text":"partial"}]}"#.utf8), provider: .anthropic))
    }

    @MainActor func testLiveLoopbackWriting() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["TEXTWARDEN_TEST_OLLAMA_PORT"].flatMap(Int.init), (1 ... 65535).contains(port),
              let model = environment["TEXTWARDEN_TEST_OLLAMA_MODEL"], !model.isEmpty else { throw XCTSkip("Opt-in loopback model test") }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let settings = WritingSettings(defaults: defaults, usageURL: directory.appendingPathComponent("usage.json"))
        var server = WritingConnection(.ollama)
        server.address = "http://127.0.0.1:\(port)/v1"
        server.model = model
        try settings.select(server)
        let preferences = UserPreferences(defaults: defaults)
        preferences.enableStyleChecking = true
        preferences.styleTemperaturePreset = StyleTemperaturePreset.consistent.rawValue
        let engine = WritingEngine(settings: settings, preferences: preferences)
        let choices = try await engine.transport.modelChoices(for: server, enteredKey: nil)
        XCTAssertTrue(choices.contains { $0.id == model })
        try await engine.testTextGeneration()
        let source = "Due to the fact that the meeting is currently underway, we will wait."
        let edits = try await engine.analyzeStyle(source, style: .concise, probe: true)
        XCTAssertFalse(edits.isEmpty)
        XCTAssertTrue(edits.allSatisfy { source.contains($0.originalText) && $0.suggestedText != $0.originalText })
        settings.verified(!edits.isEmpty)

        let selection = "I wanted to let you know that Nora will not approve the 17 orders unless the review is complete."
        let rewrite = try await engine.rewriteSelection(selection, style: .concise, preset: .consistent, customVocabulary: [])
        let context = GenerationContext(selectedText: selection, surroundingText: "Unrelated Canary429.", fullTextLength: 140, cursorPosition: 0, source: .selection)
        let edit = try await engine.generateText(instruction: "Make this more formal.", context: context, style: .formal)
        let draft = try await engine.generateText(instruction: "Ask Leo to confirm the Friday meeting in one sentence.", context: .empty, style: .business)
        let evidence = XCTAttachment(string: """
        Review: \(edits.map(\.suggestedText))
        Rewrite: \(rewrite.text)
        Edit: \(edit)
        Draft: \(draft)
        """)
        evidence.lifetime = .keepAlways
        add(evidence)
        XCTAssertTrue(rewrite.hasChanges(comparedTo: selection))
        for output in [rewrite.text, edit] {
            XCTAssertTrue(output.contains("Nora") && output.contains("17"))
            XCTAssertFalse(output.contains("Canary429"))
        }
        XCTAssertTrue(draft.contains("Leo") && draft.contains("Friday"))
        XCTAssertFalse(draft.localizedCaseInsensitiveContains("with Leo"))
        XCTAssertFalse(draft.contains("Nora") || draft.contains("17") || draft.contains("Canary429"))
        XCTAssertEqual(settings.usage.first?.calls, 5)
        XCTAssertEqual(settings.usage.first?.estimated, 0)
        XCTAssertGreaterThan(settings.usage.first?.inputTokens ?? 0, 0)
        XCTAssertGreaterThan(settings.usage.first?.outputTokens ?? 0, 0)

        settings.setAutomatic(true)
        let paragraph = "We would like to inform you that the office will remain closed on Friday due to the fact that repairs are in progress."
        _ = try await engine.analyzeStyle(paragraph, style: .concise, automatic: true)
        do {
            _ = try await engine.analyzeStyle(paragraph, style: .concise, automatic: true)
            XCTFail("Automatic review ignored the five-minute interval")
        } catch {
            XCTAssertEqual(error as? WritingFailure, .cooldown)
        }
        let automatic = try XCTUnwrap(settings.usage.first(where: { $0.automatic }))
        XCTAssertEqual(automatic.calls, 1)
        XCTAssertEqual(automatic.estimated, 0)
    }

    func testDiagnosticExportRedactsAuthHeaders() {
        let value = UUID().uuidString
        for prefix in ["Authorization: Bearer ", "x-api-key: ", "sk-proj-", "sk-ant-", "sk-or-", "xai-"] {
            XCTAssertFalse(LogSanitizer.sanitize(prefix + value).contains(value))
        }
    }

    func testDevelopmentKeysAreBoundToTheSessionAndDestination() throws {
        try XCTSkipUnless(BuildInfo.isDevelopment)
        var first = connection()
        first.address = "https://\(UUID().uuidString).invalid/v1"
        var second = first
        second.address = "https://\(UUID().uuidString).invalid/v1"
        let secret = UUID().uuidString
        defer { try? WritingCredential.remove(first) }
        try WritingCredential.save(secret, for: first)
        XCTAssertTrue(WritingCredential.exists(first))
        XCTAssertFalse(WritingCredential.exists(second))
        var request = try URLRequest(url: XCTUnwrap(first.baseURL))
        try WritingCredential.authorize(&request, connection: first)
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + secret)
        try WritingCredential.remove(first)
        XCTAssertFalse(WritingCredential.exists(first))
    }

    func testKeychainLifecycleInSignedHost() throws {
        try XCTSkipIf(BuildInfo.isDevelopment, "Dev holds keys only for the current session")
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TEXTWARDEN_TEST_KEYCHAIN"] == "1", "Requires the provisioned main app")
        var server = connection()
        server.address = "https://\(UUID().uuidString).invalid/v1"
        let first = UUID().uuidString
        let replacement = UUID().uuidString
        defer { try? WritingCredential.remove(server) }
        try WritingCredential.save(first, for: server)
        XCTAssertTrue(WritingCredential.exists(server))
        let attributesQuery: [String: Any] = try [
            kSecClass as String: kSecClassGenericPassword,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrService as String: "io.textwarden.writing",
            kSecAttrAccount as String: XCTUnwrap(server.credentialID),
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnAttributes as String: true,
        ]
        var attributes: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(attributesQuery as CFDictionary, &attributes), errSecSuccess)
        let item = try XCTUnwrap(attributes as? [String: Any])
        XCTAssertEqual(item[kSecAttrAccessible as String] as? String, kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertFalse(item[kSecAttrSynchronizable as String] as? Bool ?? false)
        XCTAssertEqual(item[kSecAttrAccessGroup as String] as? String, "KSW8RTNTKJ.io.textwarden.TextWarden")
        try WritingCredential.save(replacement, for: server)
        var request = try URLRequest(url: XCTUnwrap(server.baseURL))
        try WritingCredential.authorize(&request, connection: server)
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(replacement)")
        let config = try XCTUnwrap(String(data: JSONEncoder().encode(server), encoding: .utf8))
        XCTAssertFalse(config.contains(first) || config.contains(replacement))
        try WritingCredential.remove(server)
        XCTAssertFalse(WritingCredential.exists(server))
    }

    @MainActor func testOllamaReviewSendsOnlyTheCurrentSourceAndRejectsCloudModels() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { session.invalidateAndCancel(); StubURLProtocol.reset(); try? FileManager.default.removeItem(at: directory) }
        let settings = WritingSettings(defaults: defaults, usageURL: directory.appendingPathComponent("usage.json"))
        let server = connection(.ollama)
        try settings.select(server)
        let engine = WritingEngine(settings: settings, transport: WritingTransport(session: session))
        let source = "We will review the proposal."
        StubURLProtocol.reset()
        StubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let response = StubURLProtocol.okResponse(for: url.absoluteString)
            if url.path.hasSuffix("/show") { return (response, Data(#"{"model_info":{"general.architecture":"test"}}"#.utf8)) }
            let edits = #"{"suggestions":[{"original":"We will review the proposal.","suggested":"We'll review the proposal.","explanation":"Conversational tone"},{"original":"Another private document.","suggested":"Discard this.","explanation":"Wrong source"}]}"#
            let json: [String: Any] = ["choices": [["finish_reason": "stop", "message": ["content": edits]]]]
            return try (response, JSONSerialization.data(withJSONObject: json))
        }
        let busy = try settings.beginRequest()
        do {
            _ = try await engine.analyzeStyle(source, style: .informal, probe: true)
            XCTFail("Duplicated an active request")
        } catch {
            XCTAssertEqual(error as? WritingFailure, .inProgress)
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 0)
        settings.endRequest(busy)
        let edits = try await engine.analyzeStyle(source, style: .informal, probe: true)
        XCTAssertEqual(edits.map(\.originalText), [source])
        XCTAssertEqual(settings.usage.first?.calls, 1)
        XCTAssertEqual(settings.usage.first?.estimated, 0)
        StubURLProtocol.reset()
        StubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            return (StubURLProtocol.okResponse(for: url.absoluteString), Data(#"{"remote_model":"some/remote","model_info":{"general.architecture":"test"}}"#.utf8))
        }
        do {
            _ = try await engine.analyzeStyle(source, style: .informal, probe: true)
            XCTFail("Accepted hosted Ollama model")
        } catch {
            XCTAssertEqual(error as? WritingFailure, .localModel)
        }
        XCTAssertEqual(StubURLProtocol.attemptedURLs.compactMap { URL(string: $0)?.path }, ["/api/show"])
        try settings.select(.init())
        do {
            _ = try await engine.analyzeStyle(source, style: .informal, probe: true)
            XCTFail("Sent to an obsolete provider")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
    }

    func testOversizedOrCancelledResponsesDoNotProduceEdits() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); StubURLProtocol.reset() }
        let transport = WritingTransport(session: session)
        let request = try WritingTransport.request(connection(), instructions: "Edit", content: "Example", styleReview: false, preset: .balanced)
        StubURLProtocol.reset()
        StubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            return (StubURLProtocol.okResponse(for: url.absoluteString), Data(repeating: 65, count: LanguageToolConfiguration.maximumResponseBytes + 1))
        }
        do {
            _ = try await transport.data(request)
            XCTFail("Accepted oversized response")
        } catch {
            XCTAssertEqual(error as? WritingFailure, .invalidReply)
        }
        let entered = expectation(description: "request started")
        StubURLProtocol.reset()
        StubURLProtocol.handler = { request in
            entered.fulfill()
            Thread.sleep(forTimeInterval: 0.15)
            return try (StubURLProtocol.okResponse(for: XCTUnwrap(request.url).absoluteString), Data("late".utf8))
        }
        let pending = Task { try await transport.data(request) }
        await fulfillment(of: [entered], timeout: 2)
        pending.cancel()
        do {
            _ = try await pending.value
            XCTFail("Returned cancelled content")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
    }

    @MainActor func testChangedParagraphAndGlobalSpendingLimits() throws {
        let sentence = "This is a new paragraph of more than twenty distinct words that the user has deliberately added to the end of their existing draft."
        let old = "Unrelated paragraph.\n"
        XCTAssertEqual(WritingBackgroundReview.changedParagraph(from: old, to: old + sentence)?.text, sentence)
        XCTAssertNil(WritingBackgroundReview.changedParagraph(from: old + sentence, to: old + sentence + ","))
        XCTAssertNil(WritingBackgroundReview.changedParagraph(from: "A " + sentence + " Z", to: "B " + sentence + " Y"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let meter = WritingMeter(url: dir.appendingPathComponent("usage.json"))
        let now = Date()
        let cloud = connection(.openAI)
        let ticket = try meter.reserve(connection: cloud, automatic: true, maximum: 0.8, limit: 1, now: now)
        XCTAssertThrowsError(try meter.reserve(connection: cloud, automatic: true, maximum: 0.01, limit: 1, now: now))
        XCTAssertThrowsError(try meter.reserve(connection: cloud, automatic: false, maximum: 0.3, limit: 1, now: now))
        XCTAssertEqual(try WritingMeter(url: meter.url).read(now: now).total, 0.8)
        try meter.settle(ticket, input: 300, output: 150, reported: 0.01, estimated: 0.02, now: now)
        XCTAssertEqual(try meter.read(now: now).total, 0.01, accuracy: 0.000001)
        XCTAssertThrowsError(try meter.reserve(connection: cloud, automatic: true, maximum: nil, limit: 1, now: now.addingTimeInterval(400)))
        for automatic in [false, true] {
            for amount: Double? in [nil, -1, .nan, .infinity, 0, 1.01] {
                XCTAssertThrowsError(try meter.reserve(connection: cloud, automatic: automatic, maximum: amount, limit: 1, now: now.addingTimeInterval(400)))
            }
        }
        _ = try meter.reserve(connection: cloud, automatic: false, maximum: 0.99, limit: 1, now: now)
        XCTAssertEqual(try meter.read(now: now).total, 1, accuracy: 0.000001)
        XCTAssertThrowsError(try meter.reserve(connection: WritingConnection(.anthropic), automatic: false, maximum: 0.01, limit: 1, now: now))
        XCTAssertThrowsError(try meter.reserve(connection: cloud, automatic: true, maximum: 0.1, limit: 1, now: now.addingTimeInterval(400)))
    }
}
