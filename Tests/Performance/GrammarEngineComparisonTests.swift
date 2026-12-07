import Foundation
@testable import TextWarden
import XCTest

private struct GrammarFixture: Decodable {
    let id, language, category, clean: String
    let input: String?
    let alternatives: [String]?

    var samples: [(text: String, repairs: Set<String>)] {
        let control = (clean, Set<String>())
        guard let input else { return [control] }
        return [(input, Set([clean] + (alternatives ?? []))), control]
    }
}

private struct CorrectionScore {
    var expected = 0
    var hits = 0
    var firstChoice = 0
    var extras = 0
    var controls = 0
    var quietControls = 0

    /// Each positive has one annotated error. Several equivalent findings can earn only one hit.
    mutating func record(rank: Int?, findings: Int, control: Bool) {
        if control {
            controls += 1
            if findings == 0 { quietControls += 1 }
        } else {
            expected += 1
        }
        if rank != nil { hits += 1 }
        if rank == 1 { firstChoice += 1 }
        extras += findings - (rank == nil ? 0 : 1)
    }

    var f1: Double {
        2 * Double(hits) / Double(max(1, expected + hits + extras))
    }

    var accuracyRating: Int {
        1 + [0.50, 0.70, 0.85, 0.95].filter { f1 >= $0 }.count
    }
}

@MainActor
final class GrammarEngineComparisonTests: XCTestCase {
    private let ratedLanguages = ["en-US", "de-DE", "fr", "es"]
    private let categories = ["spelling", "agreement", "usage", "mechanics"]

    private func corpus() throws -> [GrammarFixture] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "grammar-comparison", withExtension: "json"))
        return try JSONDecoder().decode([GrammarFixture].self, from: Data(contentsOf: url))
    }

    private func rank(of errors: [GrammarErrorModel], text: String, repairs: Set<String>) throws -> Int? {
        let indices = TextIndexConverter.stringIndicesByScalarOffset(in: text)
        let edits = try errors.map { error in
            let start = try XCTUnwrap(indices[error.start])
            let end = try XCTUnwrap(indices[error.end])
            let range = try XCTUnwrap(start <= end ? start ..< end : nil, "Inverted correction range")
            return error.suggestions.map { text.replacingCharacters(in: range, with: $0) }
        }
        return rank(of: edits, repairs: repairs)
    }

    private func rank(of edits: [[String]], repairs: Set<String>) -> Int? {
        func normalized(_ text: String) -> String {
            text.replacingOccurrences(of: "’", with: "'")
                .replacingOccurrences(of: "\u{00A0}", with: " ")
                .replacingOccurrences(of: "\u{202F}", with: " ")
        }
        let targets = Set(repairs.map(normalized))
        return edits.compactMap { choices in
            choices.firstIndex { targets.contains(normalized($0)) }
        }.min().map { $0 + 1 }
    }

    func testCorpusAndScoring() throws {
        let fixtures = try corpus()
        XCTAssertFalse(fixtures.isEmpty)
        XCTAssertEqual(Set(fixtures.map(\.id)).count, fixtures.count)
        for language in ratedLanguages {
            let cases = fixtures.filter { $0.language == language }
            let samples = cases.flatMap(\.samples).map(\.text)
            XCTAssertEqual(Set(samples).count, samples.count, language)
            for category in categories {
                XCTAssertGreaterThanOrEqual(cases.filter { $0.category == category && $0.input != nil }.count, 25, "\(language) \(category)")
            }
            XCTAssertGreaterThanOrEqual(cases.filter { $0.input == nil }.count, 20, language)
            XCTAssertGreaterThanOrEqual(cases.filter { $0.input?.contains("\n\n") == true }.count, 8, language)
        }
        for fixture in fixtures {
            XCTAssertFalse(fixture.clean.isEmpty)
            XCTAssertTrue(fixture.input == nil ? fixture.category == "control" : categories.contains(fixture.category), fixture.id)
            if let input = fixture.input {
                XCTAssertFalse(input.isEmpty)
                XCTAssertFalse(fixture.samples[0].repairs.contains(input), fixture.id)
            }
        }
        let text = "🍊 A orange."
        let finding = GrammarErrorModel(start: 2, end: 3, message: "", severity: .error, category: "Grammar", lintId: "test", suggestions: ["One", "An"])
        let rank = try rank(of: [finding], text: text, repairs: ["🍊 An orange."])
        XCTAssertEqual(rank, 2)
        XCTAssertEqual(self.rank(of: [["C’est prêt\u{202F}?"]], repairs: ["C'est prêt ?"]), 1)
        var score = CorrectionScore()
        score.record(rank: rank, findings: 2, control: false)
        score.record(rank: nil, findings: 0, control: false)
        score.record(rank: nil, findings: 1, control: true)
        XCTAssertEqual(score.extras, 2)
        XCTAssertEqual(score.firstChoice, 0)
        XCTAssertEqual(score.quietControls, 0)
        XCTAssertEqual(score.f1, 0.4, accuracy: 0.001)
    }

    func testEngineComparison() async throws {
        guard let selection = ProcessInfo.processInfo.environment["TEXTWARDEN_GRAMMAR_EVAL"] else {
            throw XCTSkip("Run make grammar-eval to compare grammar engines.")
        }
        let engines = GrammarEngineSelection.allCases.filter { selection == "both" || selection == $0.rawValue }
        XCTAssertFalse(engines.isEmpty, "Choose both, Harper or LanguageTool")
        let suite = "TextWardenTests.engineComparison." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UserPreferences(defaults: defaults)
        preferences.languageToolEndpoint = "http://127.0.0.1:8081"
        preferences.selectedDialect = "American"
        preferences.enableMacOSDictionary = false
        let vocabulary = CustomVocabulary(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let fixtures = try corpus()
        for engine in engines {
            preferences.selectedGrammarEngine = engine
            let reference = try GrammarComparisonReference(engine)
            for group in engine == .harper ? ["en-US"] : ratedLanguages + ["smoke"] {
                let smoke = group == "smoke"
                let cases = fixtures.filter { smoke ? !ratedLanguages.contains($0.language) : $0.language == group }
                for automatic in engine == .harper ? [false] : [false, true] {
                    let label = "\(engine.rawValue) / \(group) / \(automatic ? "automatic" : "explicit")"
                    try await compare(cases, label: label, automatic: automatic, smoke: smoke,
                                      preferences: preferences, vocabulary: vocabulary, reference: reference)
                }
            }
        }
    }

    func testEnglishMemoryFootprint() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let selection = environment["TEXTWARDEN_MEMORY_ENGINE"] else {
            throw XCTSkip("Run make grammar-memory for isolated engine processes.")
        }
        let engine = try XCTUnwrap(GrammarEngineSelection(rawValue: selection))
        let suite = "TextWardenTests.engineMemory." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UserPreferences(defaults: defaults)
        preferences.selectedGrammarEngine = engine
        preferences.selectedDialect = "American"
        preferences.languageToolLanguage = "en-US"
        preferences.enableMacOSDictionary = false
        var serverPID: Int32?
        if engine == .languageTool {
            let port = try XCTUnwrap(environment["TEXTWARDEN_MEMORY_PORT"].flatMap(UInt16.init))
            serverPID = try XCTUnwrap(environment["TEXTWARDEN_MEMORY_PID"].flatMap(Int32.init))
            preferences.languageToolEndpoint = "http://127.0.0.1:\(port)"
        }
        let texts = try corpus().filter { $0.language == "en-US" }.flatMap(\.samples).map(\.text)
        _ = try XCTUnwrap(texts.first, "The English memory workload is empty")
        let filter = GrammarFilterConfig.fromPreferences(preferences)
        let vocabulary = CustomVocabulary(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        func footprint() throws -> (app: Double, server: Double) {
            let app = SystemMetrics.getMemoryUsage()
            XCTAssertGreaterThan(app, 0)
            var usage = rusage_info_v2()
            if let serverPID {
                let status = withUnsafeMutablePointer(to: &usage) { pointer in
                    pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(serverPID, RUSAGE_INFO_V2, $0) }
                }
                guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                XCTAssertGreaterThan(usage.ri_phys_footprint, 0)
            }
            return (Double(app) / 1e6, Double(usage.ri_phys_footprint) / 1e6)
        }
        let baseline = try footprint()
        var appMB: [Double] = [], serverMB: [Double] = [], totalMB: [Double] = []
        for pass in 1 ... 2 {
            for text in texts {
                let result = try await GrammarEngine.analyzeWithSelectedEngine(text, preferences: preferences)
                _ = GrammarErrorFilter.filter(errors: result.errors, sourceText: text, config: filter, customVocabulary: vocabulary)
                if pass == 2 {
                    let sample = try footprint()
                    appMB.append(sample.app)
                    serverMB.append(sample.server)
                    totalMB.append(sample.app + sample.server)
                }
            }
        }
        print("GRAMMAR-MEMORY \(selection) | baseline app/server MB \(format(baseline.app))/\(format(baseline.server)) | warm median app/server MB \(format(percentile(appMB, 0.5)))/\(format(percentile(serverMB, 0.5))) | warm combined median/max MB \(format(percentile(totalMB, 0.5)))/\(format(percentile(totalMB, 1))) | n=\(totalMB.count)")
    }

    private func compare(
        _ fixtures: [GrammarFixture],
        label: String,
        automatic: Bool,
        smoke: Bool,
        preferences: UserPreferences,
        vocabulary: CustomVocabulary,
        reference: GrammarComparisonReference
    ) async throws {
        _ = try XCTUnwrap(fixtures.first, "Missing fixtures for \(label)")
        var adapter = CorrectionScore()
        var visible = CorrectionScore()
        var repairsByCategory: [String: Int] = [:]
        var firstPass: [Double] = []
        var repeated: [Double] = []
        var evidence: [String] = []
        var repairedFixtures = Set<String>()
        let filter = GrammarFilterConfig.fromPreferences(preferences)
        for pass in 0 ... (smoke ? 0 : 1) {
            for fixture in fixtures {
                let language = automatic ? "auto" : fixture.language
                if preferences.languageToolLanguage != language { preferences.languageToolLanguage = language }
                for (text, repairs) in fixture.samples {
                    let started = DispatchTime.now().uptimeNanoseconds
                    let result = try await GrammarEngine.analyzeWithSelectedEngine(text, preferences: preferences)
                    let errors = GrammarErrorFilter.filter(errors: result.errors, sourceText: text, config: filter, customVocabulary: vocabulary)
                    let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
                    if pass > 0 {
                        repeated.append(ms)
                        continue
                    }
                    firstPass.append(ms)
                    let before = try rank(of: result.errors, text: text, repairs: repairs)
                    let after = try rank(of: errors, text: text, repairs: repairs)
                    if after != nil {
                        repairedFixtures.insert(fixture.id)
                        repairsByCategory[fixture.category, default: 0] += 1
                    }
                    adapter.record(rank: before, findings: result.errors.count, control: repairs.isEmpty)
                    visible.record(rank: after, findings: errors.count, control: repairs.isEmpty)
                    let findings = errors.map { "\($0.lintId)@\($0.start)..<\($0.end)=\($0.suggestions.prefix(5))" }.joined(separator: " ")
                    evidence.append("\(fixture.id) \(repairs.isEmpty ? "control" : "error") adapterRank=\(before ?? 0) visibleRank=\(after ?? 0) \(findings)")
                }
            }
        }
        var direct = CorrectionScore()
        var version = ""
        for fixture in fixtures {
            preferences.languageToolLanguage = automatic ? "auto" : fixture.language
            for (text, repairs) in fixture.samples {
                let result = try await reference.edits(for: text, preferences: preferences)
                let directRank = rank(of: result.edits, repairs: repairs)
                direct.record(rank: directRank, findings: result.edits.count, control: repairs.isEmpty)
                if directRank != nil {
                    XCTAssertTrue(repairedFixtures.contains(fixture.id), "\(label) dropped the engine's correction for \(fixture.id)")
                }
                evidence.append("\(fixture.id) \(repairs.isEmpty ? "control" : "error") directRank=\(directRank ?? 0) directFindings=\(result.edits.count)")
                version = result.version
            }
        }
        var fields = [
            label, "repairs \(visible.hits)/\(visible.expected) (first choice \(visible.firstChoice))",
            "extra findings \(visible.extras)", "quiet controls \(visible.quietControls)/\(visible.controls)",
            "before shared filter \(adapter.hits) repairs, \(adapter.extras) extras",
            "direct \(version) \(direct.hits) repairs, \(direct.extras) extras",
        ]
        if !smoke {
            let p95 = percentile(repeated, 0.95)
            let speed = 1 + [10.0, 30.0, 100.0, 300.0].filter { p95 <= $0 }.count
            fields += ["F1 \(format(visible.f1 * 100))% (\(visible.accuracyRating)/5)", "first-pass p95 \(format(percentile(firstPass, 0.95))) ms",
                       "repeat p50/p95 \(format(percentile(repeated, 0.5))) / \(format(p95)) ms (\(speed)/5, n=\(repeated.count))"]
            fields += categories.map { category in
                "\(category) \(repairsByCategory[category, default: 0])/\(fixtures.filter { $0.category == category }.count)"
            }
        }
        let summary = fields.joined(separator: " | ")
        print("GRAMMAR-EVAL \(summary)")
        let attachment = XCTAttachment(string: ([summary] + evidence).joined(separator: "\n"))
        attachment.name = label.replacingOccurrences(of: "/", with: "-")
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func percentile(_ values: [Double], _ quantile: Double) -> Double {
        values.sorted()[Int(ceil(quantile * Double(values.count))) - 1]
    }

    private func format(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}
