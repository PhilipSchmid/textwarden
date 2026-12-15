import Foundation
@testable import TextWarden
import XCTest

@MainActor
final class WritingMonthTests: XCTestCase {
    private func date(_ value: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: value))
    }

    private func meter(_ zone: String = "Europe/Zurich", at file: URL? = nil) throws -> WritingMeter {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        let url = file ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        if file == nil {
            addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        }
        return WritingMeter(url: url, calendar: calendar)
    }

    @discardableResult
    private func charge(
        _ meter: WritingMeter,
        at now: Date,
        provider: WritingProvider = .openAI,
        amount: Double = 1,
        automatic: Bool = false
    ) throws -> WritingMeter.Ticket {
        var connection = WritingConnection(provider)
        connection.model = "test"
        return try meter.reserve(connection: connection, automatic: automatic, maximum: amount, limit: 1, now: now, dailyLimit: 1)
    }

    func testTravelDoesNotReopenManualOrAutomaticAllowance() throws {
        let local = try meter()
        let now = try date("2026-12-15T12:00:00Z")
        try charge(local, at: now)
        for zone in ["America/New_York", "Pacific/Kiritimati", "Pacific/Honolulu"] {
            let other = try meter(zone, at: local.url)
            for automatic in [true, false] {
                XCTAssertThrowsError(try charge(other, at: now, provider: .anthropic, amount: 0.1, automatic: automatic)) {
                    XCTAssertEqual($0 as? WritingFailure, .monthlyLimit)
                }
            }
            XCTAssertEqual(try other.read(now: now).total, 1)
        }
    }

    func testLegacyLedgerWithoutZoneOrHistoryMigratesAfterTravel() throws {
        for zone in ["Europe/Zurich", "America/New_York", "Asia/Kathmandu", "Pacific/Kiritimati"] {
            let original = try meter(zone)
            let now = try date("2026-12-15T12:00:00Z")
            try charge(original, at: now, automatic: true)
            var old = try original.read(now: now)
            old.timeZoneID = nil
            try JSONEncoder().encode(old).write(to: original.url)
            let migrated = try meter("Pacific/Honolulu", at: original.url)
            XCTAssertThrowsError(try charge(migrated, at: now, amount: 0.1))
            let restored = try original.read(now: now)
            XCTAssertEqual(restored.total, 1)
            XCTAssertEqual(restored.automaticToday, 1)
            XCTAssertNotNil(restored.timeZoneID)
            XCTAssertNil(restored.previous)
        }
    }

    func testYearBoundaryLateResponseAndRollback() throws {
        let local = try meter()
        let december = try date("2026-12-31T22:59:00Z")
        let january = december.addingTimeInterval(120)
        let ticket = try charge(local, at: december, automatic: true)
        let away = try meter("America/New_York", at: local.url)
        XCTAssertEqual(try away.read(now: january).total, 0)
        XCTAssertThrowsError(try charge(away, at: january, automatic: true)) {
            XCTAssertEqual($0 as? WritingFailure, .cooldown)
        }
        try charge(away, at: january, provider: .anthropic)
        try away.settle(ticket, input: 3, output: 7, reported: 0.15, estimated: nil, now: january)
        let current = try local.read(now: january)
        XCTAssertEqual(current.rows.first?.provider, .anthropic)
        XCTAssertEqual(current.rows.first?.inputTokens, 0)
        XCTAssertEqual(current.total, 1)
        XCTAssertEqual(current.previous?.rows.first?.reported, 0.15)
        XCTAssertEqual(current.previous?.rows.first?.estimated, 0)
        XCTAssertEqual(current.previous?.rows.first?.inputTokens, 3)
        XCTAssertThrowsError(try charge(local, at: december))
        XCTAssertThrowsError(try charge(local, at: january))
        let february = try date("2027-02-01T00:00:00Z")
        XCTAssertEqual(try local.read(now: february).previous?.rows.first?.provider, .anthropic)
        try local.settle(ticket, input: 100, output: 100, reported: 0.5, estimated: nil, now: february)
        XCTAssertEqual(try local.read(now: february).previous?.rows.first?.estimated, 1)
        let april = try date("2027-04-01T00:00:00Z")
        XCTAssertNil(try local.read(now: april).previous)
        let persisted = try JSONDecoder().decode(WritingMeter.Ledger.self, from: Data(contentsOf: local.url))
        XCTAssertTrue(persisted.rows.isEmpty)
        XCTAssertNil(persisted.previous)
    }

    func testDSTAndDailyReviewUseBillingZone() throws {
        let local = try meter()
        let away = try meter("America/New_York", at: local.url)
        try charge(local, at: date("2026-03-31T03:59:00Z"), amount: 0.5, automatic: true)
        XCTAssertThrowsError(try charge(away, at: date("2026-03-31T04:15:00Z"), amount: 0.1, automatic: true)) {
            XCTAssertEqual($0 as? WritingFailure, .budget)
        }
        try charge(away, at: date("2026-03-31T21:59:59Z"), amount: 0.5)
        try charge(away, at: date("2026-03-31T22:00:00Z"), automatic: true)
        let april = try local.read(now: date("2026-04-01T00:00:00Z"))
        XCTAssertEqual(april.previous?.rows.count, 2)
        XCTAssertEqual(april.rows.count, 1)
        XCTAssertEqual(april.total, 1)
    }

    func testBrokenZoneCannotSilentlyResetLimit() throws {
        let local = try meter()
        let now = Date()
        try charge(local, at: now)
        var invalid = try local.read(now: now)
        invalid.timeZoneID = "Bad/Zone"
        let data = try JSONEncoder().encode(invalid)
        try data.write(to: local.url)
        XCTAssertThrowsError(try charge(local, at: now))
        XCTAssertEqual(try Data(contentsOf: local.url), data)
    }

    func testRefreshPreservesCostsAcrossProviderAndLimitChanges() throws {
        let local = try meter()
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = WritingSettings(defaults: defaults, usageURL: local.url)
        let now = Date()
        try charge(local, at: now)
        settings.refresh(now: now)
        settings.setLimit(2)
        settings.status = WritingFailure.monthlyLimit.localizedDescription
        let next = try XCTUnwrap(settings.nextMonth)
        settings.refresh(now: next)
        XCTAssertEqual(settings.status, "")
        XCTAssertEqual(settings.limit, 2)
        XCTAssertTrue(settings.usage.isEmpty)
        var ollama = WritingConnection(.ollama)
        ollama.model = "sample"
        try settings.select(ollama)
        settings.refresh(now: next)
        XCTAssertEqual(settings.previousMonth?.rows.first?.estimated, 1)
        XCTAssertEqual(settings.previousMonth?.rows.first?.provider, .openAI)
        XCTAssertEqual(settings.billingZone.identifier, "Europe/Zurich")
    }
}
