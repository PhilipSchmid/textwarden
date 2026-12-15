import Foundation
@testable import TextWarden
import XCTest

@MainActor
final class SupportPrivacyTests: XCTestCase {
    func testArchiveOnlyContainsSafeOverview() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: dir) }
        let prefs = UserPreferences(defaults: defaults)
        prefs.selectedWritingStyle = "StyleCanary"
        prefs.customDictionary = ["DictionaryCanary"]
        prefs.ignoredErrorTexts = ["IgnoredCanary"]
        prefs.disabledWebsites = ["sitecanary.invalid"]
        prefs.discoveredApplications = ["com.example.AppCanary"]
        prefs.selectedGrammarEngine = .languageTool
        prefs.languageToolEndpoint = "https://servercanary.invalid/v2/check"
        let log = dir.appendingPathComponent("LogNameCanary.log")
        try "Authorization: Bearer AuthorizationCanary\napi key: KeyCanary\nhttps://example.invalid/?code=URLCanary\ncontent=ContentCanary\nsk-PlainCanary000000000000000000000000\n".write(to: log, atomically: true, encoding: .utf8)
        try "sk-proj-RotatedKeyCanary\nmessage=RotatedCanary".write(to: log.appendingPathExtension("1"), atomically: true, encoding: .utf8)
        try "Authorization: Bearer CrashCanary".write(to: dir.appendingPathComponent("TextWarden-test.ips"), atomically: true, encoding: .utf8)
        let zip = dir.appendingPathComponent("probe.zip")
        let usage = dir.appendingPathComponent("usage.json")
        var connection = WritingConnection(.compatible)
        connection.address = "https://providerCanary.invalid/v1"
        connection.model = "privateModelCanary"
        try defaults.set(JSONEncoder().encode(connection), forKey: "writingConnection")
        defaults.set("sk-proj-KeyCanary", forKey: "unrelatedPreference")
        let writing = WritingSettings(defaults: defaults, usageURL: usage)
        try writing.select(connection, userManaged: true)
        writing.setDailyLimit(50)
        prefs.styleSensitivity = "SensitivityCanary"
        prefs.selectedModelId = "LegacyCanary"
        prefs.sketchPadCopyFormat = "FormatCanary"
        prefs.excludedLanguages = ["LanguageCanary"]
        prefs.enabledCategories = ["CategoryCanary"]
        prefs.styleInferencePreset = "PresetCanary"
        let existing = Process()
        existing.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        existing.arguments = ["-q", "-j", zip.path, log.path, log.appendingPathExtension("1").path, dir.appendingPathComponent("TextWarden-test.ips").path]
        try existing.run()
        existing.waitUntilExit()
        XCTAssertEqual(existing.terminationStatus, 0)
        let ok = await DiagnosticReport.exportAsZIP(to: zip, preferences: prefs, writing: writing)
        XCTAssertTrue(ok)
        let out = dir.appendingPathComponent("out")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-x", "-k", zip.path, out.path]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
        let paths = try FileManager.default.subpathsOfDirectory(atPath: out.path)
        XCTAssertEqual(paths, ["diagnostic_overview.json"])
        let data = try Data(contentsOf: out.appendingPathComponent("diagnostic_overview.json"))
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        for value in ["Canary", "sk-proj-", "/Users/", "appUsageBreakdown", "topWritingApp", "profileCachePath", "logFilePath", "appLaunchHistory"] {
            XCTAssertFalse(json.localizedCaseInsensitiveContains(value), "Unexpected field or private value")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let report = try decoder.decode(DiagnosticReport.self, from: data)
        XCTAssertEqual(report.writingProvider.provider, .compatible)
        XCTAssertEqual(report.writingProvider.billingMode, "userManaged")
        XCTAssertEqual(report.writingProvider.dailyReviewLimit, 50)
        XCTAssertFalse(report.writingProvider.priceAvailable)
        var cloud = WritingConnection(.openAI)
        cloud.model = "ModelCanary"
        try writing.select(cloud, quote: WritingQuote(cloud, rates: WritingRates(input: 0.8, output: 4.0)))
        let next = DiagnosticReport.generate(preferences: prefs, writing: writing)
        XCTAssertTrue(next.writingProvider.priceAvailable)
        XCTAssertEqual(next.writingProvider.billingMode, "metered")
        XCTAssertFalse(try XCTUnwrap(next.toJSON()).contains("Canary"))
        XCTAssertEqual(report.writingProvider.destination, "remote")
        XCTAssertTrue(report.writingProvider.modelSelected)
        XCTAssertEqual(report.settings.languageToolDestination, "remote")
        XCTAssertEqual(report.settings.selectedGrammarEngine, prefs.selectedGrammarEngine.rawValue)
        XCTAssertEqual(report.settings.languageToolCharacterLimit, prefs.languageToolCharacterLimit)
        XCTAssertEqual(report.settings.customDictionaryCount, 1)
        XCTAssertEqual(report.settings.disabledWebsitesCount, 1)
        XCTAssertEqual(report.applicationState.discovered, 1)
        XCTAssertNotNil(report.settings.shortcuts["quickRewrite"])
        XCTAssertEqual(report.appleIntelligence.selectedWritingStyle, "unknown")
    }

    func testClassifiesHostsWithoutExportingThem() {
        XCTAssertEqual(SettingsDump.destination("127.0.0.1"), "loopback")
        XCTAssertEqual(SettingsDump.destination("localhost"), "loopback")
        XCTAssertEqual(SettingsDump.destination(nil), "invalid")
        XCTAssertEqual(SettingsDump.destination("private.invalid"), "remote")
    }
}
