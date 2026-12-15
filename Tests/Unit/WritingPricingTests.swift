import Foundation
@testable import TextWarden
import XCTest

final class WritingPricingTests: XCTestCase {
    func testStandardTextPricesExcludeCacheAndOtherTiers() throws {
        let table = """
        Prices per 1M tokens.
        ### Standard pricing data
        | Model | Short context input | Short context output | Long context input | Long context output |
        | example (<272K context length) | $1 | $2 | $3 | $4 |
        | Model | Input | Cached input | Output |
        | example-mini | $0.25 | $0.01 | $1 |
        | example discount | $0.5 | $0.1 | $1 |
        ### Batch pricing data
        | Model | Input | Output |
        | example | $0.01 | $0.01 |
        """
        let prices = try WritingPricing.table(Data(table.utf8), provider: .openAI)
        XCTAssertEqual(prices, ["example": WritingRates(input: 3, output: 4), "example-mini": WritingRates(input: 0.25, output: 1)])
        for bad in [table.replacingOccurrences(of: "1M", with: "1K"), table.replacingOccurrences(of: "Standard", with: "Fast"), table.replacingOccurrences(of: "example-mini", with: "example")] {
            XCTAssertThrowsError(try WritingPricing.table(Data(bad.utf8), provider: .openAI))
        }
        let claude = """
        ## Model pricing
        | Model | Base input tokens | 5m cache writes | Output tokens |
        | Claude Example | $2 / MTok<sup>3</sup> | $2.50 / MTok | $10 / MTok |
        | Other | $1 / KTok | $1 / MTok | $1 / MTok |
        """
        XCTAssertEqual(try WritingPricing.table(Data(claude.utf8), provider: .anthropic), ["Claude Example": WritingRates(input: 2, output: 10)])
    }

    func testRateUnitsAndUnsupportedFees() throws {
        let xai = try XCTUnwrap(WritingPricing.xAI(["prompt_text_token_price": 12500, "completion_text_token_price": 75000, "prompt_text_token_price_long_context": 25000]))
        XCTAssertEqual(xai, WritingRates(input: 2.5, output: 7.5))
        XCTAssertEqual(xai.cost(inputTokens: 1000, outputTokens: 1000), 0.01, accuracy: 0.0000001)
        let tier = ["prompt": "0.000004", "completion": "0.000005"]
        let base: [String: Any] = ["prompt": "0.000001", "completion": "6e-6", "overrides": [tier]]
        XCTAssertEqual(WritingPricing.router(["pricing": base]), WritingRates(input: 4, output: 6))
        for key in ["request", "internal_reasoning", "overrides"] {
            var fees = base
            fees[key] = "0.001"
            XCTAssertNil(WritingPricing.router(["pricing": fees]))
        }
        let invalid: [Any] = [true, NSNull(), "0", -1, "nan", "Infinity", "0.0001\n", "1e309"]
        for value in invalid {
            XCTAssertNil(WritingPricing.router(["pricing": ["prompt": value, "completion": "0.00001"]]))
            XCTAssertNil(WritingPricing.xAI(["prompt_text_token_price": value, "completion_text_token_price": 10000]))
        }
    }

    @MainActor func testOnlySelectedQuoteSurvivesRestartAndConsentSurvivesRepricing() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let settings = WritingSettings(defaults: defaults, usageURL: url)
        let rates = WritingRates(input: 1, output: 2)
        var server = WritingConnection(.openRouter)
        server.model = "service/writer"
        server.upstream = "vendor"
        let now = Date()
        let quote = try XCTUnwrap(WritingQuote(server, rates: rates, now: now))
        XCTAssertTrue(quote.valid(for: server, now: now.addingTimeInterval(86399)))
        XCTAssertFalse(quote.valid(for: server, now: now.addingTimeInterval(86400)))
        XCTAssertFalse(quote.valid(for: server, now: now.addingTimeInterval(-1)))
        try settings.select(server)
        XCTAssertThrowsError(try settings.reserve(server, automatic: false, maximum: 1) {})
        settings.verified(true)
        settings.setAutomatic(true)
        try settings.record(quote)
        let restored = WritingSettings(defaults: defaults, usageURL: url)
        XCTAssertEqual(restored.quote, quote)
        XCTAssertTrue(restored.automatic)
        server.upstream = "other"
        XCTAssertThrowsError(try restored.select(server, quote: quote))
        try restored.select(server)
        XCTAssertNil(restored.quote)
        XCTAssertNil(defaults.data(forKey: "writingQuote"))
        XCTAssertFalse(restored.automatic)
        for provider in [WritingProvider.compatible, .apple, .ollama] {
            XCTAssertNil(WritingConnection(provider).priceSource)
        }
    }

    @MainActor func testStalePriceMustRefreshBeforeGenerationAndRespectNewCost() async throws {
        guard BuildInfo.isDevelopment else { throw XCTSkip("Never replace a production credential") }
        var server = WritingConnection(.openAI)
        server.model = "writer"
        guard !WritingCredential.exists(server) else { throw XCTSkip("Keep the existing session credential") }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        StubURLProtocol.reset()
        let key = UUID().uuidString
        try WritingCredential.save(key, for: server)
        defer {
            try? WritingCredential.remove(server)
            session.invalidateAndCancel()
            StubURLProtocol.reset()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        try WritingSettings(defaults: defaults, usageURL: url).select(server)
        let expired = WritingQuote(server, rates: WritingRates(input: 0.01, output: 0.02), now: Date().addingTimeInterval(-86410))
        try defaults.set(JSONEncoder().encode(expired), forKey: "writingQuote")
        let settings = WritingSettings(defaults: defaults, usageURL: url)
        XCTAssertNil(settings.quote)
        settings.setLimit(0.01)
        let engine = WritingEngine(settings: settings, transport: WritingTransport(session: session), preferences: UserPreferences(defaults: defaults))
        XCTAssertEqual(StubURLProtocol.requestCount, 0)
        StubURLProtocol.handler = { request in
            let target = try XCTUnwrap(request.url)
            XCTAssertEqual(target.absoluteString, "https://developers.openai.com/api/docs/pricing.md")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            if StubURLProtocol.requestCount == 1 { throw URLError(.notConnectedToInternet) }
            let id = StubURLProtocol.requestCount == 2 ? "writer-mini" : "writer"
            let table = "Prices per 1M tokens.\n### Standard pricing data\n| Model | Input | Output |\n| \(id) | $2 | $10 |"
            return (StubURLProtocol.okResponse(for: target.absoluteString), Data(table.utf8))
        }
        for expected in [WritingFailure.offline, .unknownPrice, .monthlyLimit] {
            do {
                try await engine.testTextGeneration()
                XCTFail("Sent a generation")
            } catch { XCTAssertEqual(error as? WritingFailure, expected) }
        }
        XCTAssertTrue(settings.usage.isEmpty)
        XCTAssertEqual(settings.quote?.rates, WritingRates(input: 2, output: 10))
        XCTAssertEqual(StubURLProtocol.requestCount, 3)
        settings.setLimit(1)
        StubURLProtocol.handler = { request in
            let target = try XCTUnwrap(request.url)
            XCTAssertEqual(target.absoluteString, "https://api.openai.com/v1/chat/completions")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + key)
            let json = #"{"choices":[{"message":{"content":"Hello"},"finish_reason":"stop"}],"usage":{"prompt_tokens":100,"completion_tokens":10}}"#
            return (StubURLProtocol.okResponse(for: target.absoluteString), Data(json.utf8))
        }
        try await engine.testTextGeneration()
        XCTAssertEqual(StubURLProtocol.requestCount, 4)
        XCTAssertEqual(try XCTUnwrap(settings.usage.first?.estimated), 0.0003, accuracy: 0.00000001)
    }

    func testReportedCostUsesOnlyTheSelectedProvidersUnits() throws {
        func decode(_ usage: String, _ provider: WritingProvider) throws -> Double? {
            let json = #"{"choices":[{"message":{"content":"Test"},"finish_reason":"stop"}],"usage":\#(usage)}"#
            return try WritingTransport.decode(Data(json.utf8), provider: provider).cost
        }
        let both = #"{"cost_in_usd_ticks":12340000,"cost":0.05}"#
        XCTAssertEqual(try decode(both, .xAI), 0.001234)
        XCTAssertEqual(try decode(both, .openRouter), 0.05)
        XCTAssertNil(try decode(both, .openAI))
        for bad in ["-1", "null", "true", "0.1", #""123""#] {
            XCTAssertNil(try decode(#"{"cost_in_usd_ticks":\#(bad)}"#, .xAI))
        }
        XCTAssertNil(try decode(#"{"cost":0.001,"is_byok":true}"#, .openRouter))
        let complete = #"{"cost":0.001,"is_byok":true,"cost_details":{"upstream_inference_cost":0.02}}"#
        XCTAssertEqual(try XCTUnwrap(decode(complete, .openRouter)), 0.021, accuracy: 0.00000001)
    }

    func testMalformedUsageCannotClearAReservation() throws {
        for field in ["false", "true", "-1", "null"] {
            let json = #"{"choices":[{"message":{"content":"Test"},"finish_reason":"stop"}],"usage":{"prompt_tokens":\#(field),"completion_tokens":0,"cost":\#(field)}}"#
            let reply = try WritingTransport.decode(Data(json.utf8), provider: .openRouter)
            XCTAssertNil(reply.input)
            XCTAssertNil(reply.output)
            XCTAssertNil(reply.cost)
        }
    }

    /// Explicit opt-in. This exercises the app's bounded, redirect-refusing HTTP client.
    func testPublicPricingEndpoints() async throws {
        guard let model = ProcessInfo.processInfo.environment["TEXTWARDEN_TEST_PUBLIC_ROUTER_MODEL"] else {
            throw XCTSkip("No public pricing test requested")
        }
        let transport = WritingTransport.shared
        for provider in [WritingProvider.openAI, .anthropic] {
            let table = try await transport.priceTable(for: WritingConnection(provider))
            XCTAssertFalse(table.isEmpty)
            print("Fetched \(table.count) official \(provider.title) prices")
        }
        var router = WritingConnection(.openRouter)
        let choices = try await transport.modelChoices(for: router, enteredKey: nil)
        router.model = try XCTUnwrap(choices.first(where: { $0.id == model })?.id)
        let routes = try await transport.routingChoices(for: router)
        XCTAssertFalse(routes.isEmpty)
        print("Fetched \(choices.count) priced OpenRouter models and \(routes.count) routes")
    }

    /// Optional snapshots of public official feeds. CI never contacts a provider.
    func testOfficialFeedSnapshots() async throws {
        guard let directory = ProcessInfo.processInfo.environment["TW_PRICE_FIXTURES"] else { throw XCTSkip("No external pricing snapshots supplied") }
        func read(_ file: String) throws -> Data { try Data(contentsOf: URL(fileURLWithPath: directory).appendingPathComponent(file)) }
        for (file, provider) in [("openai", WritingProvider.openAI), ("anthropic", .anthropic)] {
            let prices = try WritingPricing.table(read(file), provider: provider)
            XCTAssertFalse(prices.isEmpty)
            print("Parsed \(prices.count) prices for \(file)")
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); StubURLProtocol.reset() }
        StubURLProtocol.reset()
        let transport = WritingTransport(session: session)
        let models = try read("router")
        let routes = try read("route")
        StubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "openrouter.ai")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (StubURLProtocol.okResponse(for: url.absoluteString), url.path.hasSuffix("endpoints") ? routes : models)
        }
        var connection = WritingConnection(.openRouter)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: routes) as? [String: Any])
        connection.model = try XCTUnwrap((root["data"] as? [String: Any])?["id"] as? String)
        let catalog = try await transport.modelChoices(for: connection, enteredKey: nil)
        XCTAssertTrue(catalog.contains { $0.id == connection.model })
        let choices = try await transport.routingChoices(for: connection)
        connection.upstream = try XCTUnwrap(choices.first?.id)
        let quote = try await transport.refreshQuote(for: connection)
        XCTAssertEqual(quote.rates, choices.first?.rates)
        print("Parsed \(catalog.count) priced models and \(choices.count) upstream routes")
    }
}
