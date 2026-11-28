@testable import TextWarden
import XCTest

@MainActor
final class LanguageToolRecoveryTests: XCTestCase {
    private func configuration() throws -> LanguageToolConfiguration {
        try XCTUnwrap(LanguageToolConfiguration(endpointString: "https://grammar.example.org/service", language: "en-GB", timeout: 2))
    }

    func testOutageUsesOneSampleProbeAndRefreshesUnchangedEditors() async throws {
        let config = try configuration()
        let client = StubbedClient.make { $0 == config }
        let restored = expectation(forNotification: .grammarEngineSettingsChanged, object: client.connection)
        let sampleBody = LanguageToolClient.makeRequest(text: LanguageToolClient.probeText, configuration: config).httpBody
        StubURLProtocol.handler = { request in
            if StubURLProtocol.requestCount == 1 { throw URLError(.cannotConnectToHost) }
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 256)
                let count = stream.read(&buffer, maxLength: buffer.count)
                XCTAssertEqual(Data(buffer.prefix(max(0, count))), sampleBody)
            } else {
                XCTAssertEqual(request.httpBody, sampleBody)
            }
            return (StubURLProtocol.okResponse(for: config.checkURL.absoluteString), Data(#"{"matches":[]}"#.utf8))
        }
        for text in ["first document", "second document", "edited again"] {
            do {
                _ = try await client.check(text: text, configuration: config)
                XCTFail("An unavailable check must not return a clean document")
            } catch LanguageToolError.transport {}
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
        XCTAssertTrue(client.connection.message(for: config)?.contains("Retrying automatically") == true)
        await fulfillment(of: [restored], timeout: 8)
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
        XCTAssertEqual(client.connection.message(for: config), "Last check succeeded")
    }

    func testRateLimitAppliesToManualTestsAndObsoleteProbeIsCancelled() async throws {
        let config = try configuration()
        let client = StubbedClient.make { $0 == config }
        StubURLProtocol.handler = { _ in
            (HTTPURLResponse(url: config.checkURL, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "60"])!, Data())
        }
        for automatic in [true, false] {
            do {
                _ = try await client.check(text: "test", configuration: config, respectCooldown: automatic)
                XCTFail("Expected rate limit")
            } catch let LanguageToolError.busy(status, delay) {
                XCTAssertEqual(status, 429)
                XCTAssertEqual(delay, 60)
            }
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
        XCTAssertTrue(client.connection.message(for: config)?.contains("requested a wait") == true)
        client.connection.cancelObsoleteProbes(keeping: nil)
        XCTAssertNil(client.connection.message(for: config))
    }

    func testLateFailureCannotOverwriteANewerSuccess() throws {
        let config = try configuration()
        let client = StubbedClient.make()
        let older = try client.connection.begin(config, automatic: true)
        let newer = try client.connection.begin(config, automatic: true)
        client.connection.finish(config, sequence: newer, error: nil, client: client)
        let checkedAt = try XCTUnwrap(client.connection.lastChecked(for: config))
        client.connection.finish(config, sequence: older, error: .transport(URLError(.timedOut)), client: client)
        XCTAssertEqual(client.connection.lastChecked(for: config), checkedAt)
        XCTAssertEqual(client.connection.message(for: config), "Last check succeeded")
    }

    func testServerFailuresExplainTheNextAction() {
        for status in [408, 500, 502, 503, 504] {
            XCTAssertTrue(LanguageToolError.badStatus(status).retriesAutomatically)
        }
        for status in [400, 401, 403, 404, 413] {
            XCTAssertFalse(LanguageToolError.badStatus(status).retriesAutomatically)
        }
        XCTAssertTrue(LanguageToolError.transport(URLError(.timedOut)).checkMessage.contains("starting"))
        XCTAssertTrue(LanguageToolError.transport(URLError(.cannotFindHost)).checkMessage.contains("server name"))
        XCTAssertFalse(LanguageToolError.transport(URLError(.serverCertificateUntrusted)).retriesAutomatically)
        XCTAssertTrue(LanguageToolError.transport(URLError(.appTransportSecurityRequiresSecureConnection)).userMessage.contains("HTTPS"))
        XCTAssertFalse(LanguageToolError.redirectRefused.retriesAutomatically)
    }

    func testRetryAfterSupportsHttpDatesAndSeconds() {
        XCTAssertEqual(LanguageToolClient.retryAfter(" Thu, 01 Jan 1970 00:02:00 GMT ", now: Date(timeIntervalSince1970: 60)), 60)
        XCTAssertEqual(LanguageToolClient.retryAfter("20"), 20)
        XCTAssertNil(LanguageToolClient.retryAfter("-4"))
        XCTAssertNil(LanguageToolClient.retryAfter("not a date"))
    }

    func testInvalidAndIncompleteRepliesNeverMarkTextClean() throws {
        for json in [#"{"matches":[{}]}"#, #"{"matches":[],"warnings":{"incompleteResults":true}}"#, "<html>Starting</html>"] {
            XCTAssertThrowsError(try LanguageToolClient.convert(responseData: Data(json.utf8), in: "test"))
        }
        XCTAssertTrue(try LanguageToolClient.convert(responseData: Data(#"{"matches":[]}"#.utf8), in: "test").isEmpty)
    }

    func testServerCanReturnAStartupPageBeforeItsFirstValidResponse() async throws {
        let config = try configuration()
        let client = StubbedClient.make { $0 == config }
        let restored = expectation(forNotification: .grammarEngineSettingsChanged, object: client.connection)
        StubURLProtocol.handler = { _ in
            let body = StubURLProtocol.requestCount == 1 ? "<html>Starting</html>" : #"{"matches":[]}"#
            return (StubURLProtocol.okResponse(for: config.checkURL.absoluteString), Data(body.utf8))
        }
        do {
            _ = try await client.check(text: "Initial document", configuration: config)
            XCTFail("Expected startup page")
        } catch LanguageToolError.decoding {}
        await fulfillment(of: [restored], timeout: 8)
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
        XCTAssertNil(client.connection.failure(for: config))
    }

    func testDocumentLimitDoesNotBlockTheNextCheck() async throws {
        let config = try configuration()
        let client = StubbedClient.make()
        StubURLProtocol.handler = { _ in (HTTPURLResponse(url: config.checkURL, statusCode: 413, httpVersion: nil, headerFields: nil)!, Data()) }
        do {
            _ = try await client.check(text: "longer", configuration: config)
            XCTFail("Expected the server's size limit")
        } catch LanguageToolError.badStatus(413) {}
        StubURLProtocol.handler = { _ in (StubURLProtocol.okResponse(for: config.checkURL.absoluteString), Data(#"{"matches":[]}"#.utf8)) }
        let result = try await client.check(text: "ok", configuration: config)
        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
    }

    func testSuccessfulManualProbeRefreshesAPreviouslyRejectedPassage() async throws {
        let config = try configuration()
        let client = StubbedClient.make { $0 == config }
        let first = try client.connection.begin(config, automatic: true)
        client.connection.finish(config, sequence: first, error: .incomplete, client: client)
        let refreshed = expectation(forNotification: .grammarEngineSettingsChanged, object: client.connection)
        StubURLProtocol.handler = { _ in (StubURLProtocol.okResponse(for: config.checkURL.absoluteString), Data(#"{"matches":[]}"#.utf8)) }
        _ = try await client.check(text: LanguageToolClient.probeText, configuration: config, respectCooldown: false)
        await fulfillment(of: [refreshed], timeout: 1)
    }

    func testRealSocketFailuresAndRecovery() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["TEXTWARDEN_TEST_LANGUAGETOOL"] == "1", "Opt-in socket integration test.")
        let host = environment["TEXTWARDEN_TEST_FIXTURE_IP"] ?? "127.0.0.1"
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/languagetool_server.py")
        let server = Process()
        let output = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = [fixture.path, host]
        server.standardOutput = output
        try server.run()
        defer { if server.isRunning { server.terminate(); server.waitUntilExit() } }
        let port = try XCTUnwrap(Int(String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        let client = LanguageToolClient()
        let slow = try XCTUnwrap(LanguageToolConfiguration(endpointString: "http://\(host):\(port)/stall", language: "en", timeout: 5))
        let cancelled = Task { try await client.check(text: "Cancelled check.", configuration: slow) }
        try await Task.sleep(for: .milliseconds(100))
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            XCTFail("Expected cancellation")
        } catch LanguageToolError.cancelled {}
        XCTAssertNil(client.connection.message(for: slow))
        for scenario in ["ok", "busy", "redirect", "malformed", "incomplete", "oversized", "large-stream", "interrupted", "stall", "ok"] {
            let config = try XCTUnwrap(LanguageToolConfiguration(endpointString: "http://\(host):\(port)/\(scenario)", language: "en", timeout: scenario == "stall" ? 1 : 5))
            do {
                let findings = try await client.check(text: "Socket test.", configuration: config)
                XCTAssertEqual(scenario, "ok")
                XCTAssertTrue(findings.isEmpty)
            } catch let error as LanguageToolError {
                switch (scenario, error) {
                case ("busy", .busy(503, 15)), ("redirect", .redirectRefused), ("malformed", .decoding), ("incomplete", .incomplete):
                    break
                case let ("oversized", .responseTooLarge(bytes)), let ("large-stream", .responseTooLarge(bytes)):
                    XCTAssertGreaterThan(bytes, LanguageToolConfiguration.maximumResponseBytes)
                case let ("stall", .transport(cause)):
                    XCTAssertEqual((cause as? URLError)?.code, .timedOut)
                case ("interrupted", .transport):
                    break
                default: XCTFail("\(scenario): \(error)")
                }
            }
        }
    }
}
