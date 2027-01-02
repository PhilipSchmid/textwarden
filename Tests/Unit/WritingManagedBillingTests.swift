import Foundation
@testable import TextWarden
import XCTest

@MainActor
final class WritingManagedBillingTests: XCTestCase {
    private func custom(_ provider: WritingProvider = .ollama) -> WritingConnection {
        var server = WritingConnection(provider)
        server.address = "https://writing.example.invalid/v1"
        server.model = "writer"
        return server
    }

    func testManagedBillingRequiresAnUnpricedService() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let settings = WritingSettings(defaults: defaults, usageURL: url)
        for provider in WritingProvider.allCases where !provider.customServer {
            var server = WritingConnection(provider)
            server.model = "vendor/writer"
            server.upstream = "vendor"
            if provider == .lumo {
                server.address = "https://untrusted.invalid"
                XCTAssertEqual(server.baseURL?.host, "lumo-api.proton.me")
                try settings.select(server)
                XCTAssertFalse(settings.userManagedBilling)
                XCTAssertThrowsError(try settings.reserve(server, automatic: false, maximum: nil) {}) { error in
                    XCTAssertEqual(error as? WritingFailure, .billingConsent)
                }
                try settings.select(server, userManaged: true)
                XCTAssertTrue(settings.userManagedBilling)
                XCTAssertFalse(settings.automatic)
                server.model = "another-model"
                try settings.select(server)
                XCTAssertFalse(settings.userManagedBilling)
                XCTAssertThrowsError(try settings.reserve(server, automatic: false, maximum: nil) {}) { error in
                    XCTAssertEqual(error as? WritingFailure, .billingConsent)
                }
                continue
            }
            XCTAssertThrowsError(try settings.select(server, userManaged: true))
            if provider.hasOfficialPricing {
                for kind in [WritingProvider.compatible, .ollama] {
                    var alias = custom(kind)
                    let host = try XCTUnwrap(server.baseURL?.host)
                    alias.address = "https://\(host.uppercased())./v1"
                    XCTAssertThrowsError(try settings.select(alias, userManaged: true))
                    XCTAssertFalse(alias.allowsManagedBilling)
                }
            }
        }
        var local = WritingConnection(.ollama)
        local.model = "writer"
        XCTAssertThrowsError(try settings.select(local, userManaged: true))
        var localServer = WritingConnection(.compatible)
        localServer.model = "writer"
        try settings.select(localServer, userManaged: true)
        XCTAssertTrue(settings.userManagedBilling)
    }

    func testConsentRequiresAnExactMatchAndCannotRestoreOldAutomaticReview() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let server = custom()
        let encoded = try JSONEncoder().encode(server)
        for key in ["writingConnection", "writingStyleVerified", "writingAutomatic"] {
            defaults.set(encoded, forKey: key)
        }
        let legacy = WritingSettings(defaults: defaults, usageURL: url)
        XCTAssertFalse(legacy.userManagedBilling)
        XCTAssertFalse(legacy.automatic)
        XCTAssertThrowsError(try legacy.reserve(server, automatic: false, maximum: nil) {})
        try legacy.select(server, userManaged: true)
        XCTAssertFalse(legacy.automatic)
        legacy.verified(true)
        legacy.setAutomatic(true)
        let restored = WritingSettings(defaults: defaults, usageURL: url)
        XCTAssertTrue(restored.userManagedBilling)
        XCTAssertTrue(restored.automatic)
        for key in [\WritingConnection.model, \WritingConnection.address] {
            var changed = server
            changed[keyPath: key] += "-other"
            try defaults.set(JSONEncoder().encode(changed), forKey: "writingConnection")
            let other = WritingSettings(defaults: defaults, usageURL: url)
            XCTAssertFalse(other.userManagedBilling)
            XCTAssertFalse(other.automatic)
            XCTAssertThrowsError(try other.reserve(changed, automatic: false, maximum: nil) {})
        }
        try restored.select(custom(.compatible))
        XCTAssertNil(defaults.data(forKey: "writingManagedBilling"))
        XCTAssertFalse(restored.userManagedBilling)
        XCTAssertFalse(restored.automatic)
        try restored.select(server)
        XCTAssertFalse(restored.userManagedBilling)
    }

    func testManagedServerRunsBothProbesAtZeroAllowanceAndRevocationStopsTraffic() async throws {
        guard BuildInfo.isDevelopment else { throw XCTSkip("Use only the isolated Dev credential store") }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { StubURLProtocol.reset(); session.invalidateAndCancel() }
        let transport = WritingTransport(session: session)
        for provider in [WritingProvider.ollama, .compatible] {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: url) }
            let server = custom(provider)
            let settings = WritingSettings(defaults: defaults, usageURL: url)
            settings.setLimit(0)
            try settings.select(server)
            let prefs = UserPreferences(defaults: defaults)
            prefs.enableStyleChecking = true
            func engine() -> WritingEngine { WritingEngine(settings: settings, transport: transport, preferences: prefs) }
            StubURLProtocol.reset()
            StubURLProtocol.handler = { request in
                let target = try XCTUnwrap(request.url)
                XCTAssertEqual(target.host, "writing.example.invalid")
                XCTAssertEqual(request.httpMethod, "POST")
                let response = StubURLProtocol.okResponse(for: target.absoluteString)
                if target.path == "/api/show" {
                    XCTAssertEqual(provider, .ollama)
                    return (response, Data(#"{"model_info":{"general.architecture":"writer"}}"#.utf8))
                }
                XCTAssertEqual(target.path, "/v1/chat/completions")
                let edits = #"{"suggestions":[{"original":"Due to the fact that the meeting is currently underway, we will wait.","suggested":"We will wait until the meeting ends.","explanation":"Concise phrasing"}]}"#
                let json: [String: Any] = ["choices": [["finish_reason": "stop", "message": ["content": edits]]], "usage": ["prompt_tokens": 120, "completion_tokens": 20, "cost": 999]]
                return try (response, JSONSerialization.data(withJSONObject: json))
            }
            do {
                try await engine().testConnection()
                XCTFail("Sent a request without consent")
            } catch {
                XCTAssertEqual(error as? WritingFailure, .billingConsent)
            }
            XCTAssertEqual(StubURLProtocol.requestCount, 0)
            try settings.select(server, userManaged: true)
            let authorized = engine()
            try await authorized.testConnection()
            XCTAssertTrue(settings.styleVerified)
            XCTAssertFalse(settings.automatic)
            let row = try XCTUnwrap(settings.usage.first)
            XCTAssertEqual(row.userManaged, true)
            XCTAssertEqual(row.calls, 2)
            XCTAssertEqual(row.inputTokens, 240)
            XCTAssertEqual(row.outputTokens, 40)
            XCTAssertEqual(row.unknown, 0)
            XCTAssertEqual(try settings.meter.read(now: Date()).total, 0)
            settings.setAutomatic(true)
            let text = "Due to the fact that the meeting is currently underway, we will wait."
            _ = try await authorized.analyzeStyle(text, style: .concise, automatic: true)
            XCTAssertEqual(settings.usage.first(where: { $0.automatic })?.calls, 1)
            let count = StubURLProtocol.requestCount
            XCTAssertEqual(count, provider == .ollama ? 6 : 3)
            try settings.select(server)
            XCTAssertFalse(authorized.current)
            XCTAssertFalse(settings.automatic)
            XCTAssertFalse(settings.styleVerified)
            do {
                try await engine().testTextGeneration()
                XCTFail("Reused revoked consent")
            } catch {
                XCTAssertEqual(error as? WritingFailure, .billingConsent)
            }
            XCTAssertEqual(StubURLProtocol.requestCount, count)
            XCTAssertNil(defaults.data(forKey: "writingManagedBilling"))
        }
    }

    func testManagedUsageDoesNotConsumeAllowanceOrHideExistingCostsAndStillHasDailyLimits() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let meter = WritingMeter(url: url)
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
        var paid = WritingConnection(.openAI)
        paid.model = "writer"
        let server = custom()
        var local = WritingConnection(.ollama)
        local.model = server.model
        _ = try meter.reserve(connection: paid, automatic: false, maximum: 0.4, limit: 1, now: now)
        _ = try meter.reserve(connection: local, automatic: false, maximum: 0, limit: 0, now: now)
        let ticket = try meter.reserve(connection: server, automatic: false, maximum: nil, limit: 0, now: now, managedConnection: server)
        try meter.settle(ticket, input: 10, output: 2, reported: 100, estimated: 100, now: now)
        let rows = try meter.read(now: now).rows
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.last?.userManaged, true)
        XCTAssertEqual(rows.last?.inputTokens, 10)
        XCTAssertEqual(try meter.read(now: now).total, 0.4)
        _ = try meter.reserve(connection: server, automatic: true, maximum: nil, limit: 0, now: now, dailyLimit: 1, managedConnection: server)
        for (offset, failure) in [(1.0, WritingFailure.cooldown), (301.0, .budget)] {
            XCTAssertThrowsError(try meter.reserve(connection: server, automatic: true, maximum: nil, limit: 0, now: now.addingTimeInterval(offset), dailyLimit: 1, managedConnection: server)) {
                XCTAssertEqual($0 as? WritingFailure, failure)
            }
        }
        XCTAssertThrowsError(try meter.reserve(connection: paid, automatic: false, maximum: 0.7, limit: 1, now: now, managedConnection: server))
        _ = try meter.reserve(connection: paid, automatic: false, maximum: 0.6, limit: 1, now: now)
        XCTAssertEqual(try meter.read(now: now).total, 1)
    }
}
