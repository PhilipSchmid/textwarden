import Foundation
@testable import TextWarden
import XCTest

/// Opt-in capture of synthetic examples. Score and inspect the results with Scripts/score-writing.py.
final class WritingModelEvaluationTests: XCTestCase {
    struct Sample: Encodable {
        let model: String
        let round: Int
        let task: String
        let style: String
        let variation: String
        let ms: Int
        let output: String
        let error: String?
    }

    @MainActor func testLocalWritingMatrix() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["TEXTWARDEN_EVAL_DIR"],
              let models = environment["TEXTWARDEN_EVAL_MODELS"]?.split(separator: ","),
              !models.isEmpty else { throw XCTSkip("Opt-in local writing comparison") }
        let holdout = environment["TEXTWARDEN_EVAL_HOLDOUT"] == "1"
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent("samples.jsonl")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try Data().write(to: file, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        for model in models.map(String.init) {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = WritingSettings(defaults: defaults, usageURL: directory.appendingPathComponent(suite))
            if model != "Apple" {
                var server = WritingConnection(.ollama)
                server.address = "http://127.0.0.1:11434/v1"
                server.model = model
                try settings.select(server)
                // Isolate model quality from the Settings probe, which runs separately on the holdout.
                if !holdout { settings.verified(true) }
            }
            let prefs = UserPreferences(defaults: defaults)
            prefs.enableStyleChecking = true
            for round in 0 ... (holdout ? 0 : 3) {
                var cases: [(String, WritingStyle, StyleTemperaturePreset)] = [("first", .concise, .consistent)]
                if holdout {
                    cases = model == "Apple" ? [] : [("probe", .concise, .balanced)]
                    cases += [("maybe", .business, .consistent), ("DE-formal", .formal, .consistent),
                              ("DE-casual", .informal, .consistent), ("scope", .concise, .consistent),
                              ("question", .default, .consistent), ("protected", .business, .consistent)]
                } else if round > 0 {
                    cases = ["EN", "DE", "draft", "edit", "wordy", "clean"].map { ($0, .concise, .consistent) }
                    for style in WritingStyle.allCases {
                        cases += ["rewrite", "compose", "review"].map { ($0, style, .consistent) }
                    }
                    cases += [("override", .formal, .consistent), ("condition", .business, .consistent),
                              ("compose", .informal, .balanced), ("compose", .informal, .creative),
                              ("retry", .informal, .consistent)]
                }
                for (task, style, preset) in cases {
                    prefs.selectedWritingStyle = style.displayName
                    prefs.styleTemperaturePreset = preset.rawValue
                    let engine = WritingEngine(settings: settings, preferences: prefs)
                    let start = ProcessInfo.processInfo.systemUptime
                    var output = ""
                    var failure: String?
                    do {
                        output = try await exercise(task, style, preset, engine)
                    } catch {
                        failure = String(describing: error)
                    }
                    let ms = Int(((ProcessInfo.processInfo.systemUptime - start) * 1000).rounded())
                    let row = Sample(model: model, round: round, task: task, style: style.displayName,
                                     variation: preset.rawValue, ms: ms, output: output, error: failure)
                    try handle.write(contentsOf: encoder.encode(row) + Data([10]))
                    XCTAssertFalse(output.contains("Canary429"))
                    if task == "first", failure != nil { XCTFail("First request failed for \(model)"); break }
                }
            }
        }
    }

    @MainActor private func exercise(_ task: String, _ style: WritingStyle, _ preset: StyleTemperaturePreset, _ engine: WritingEngine) async throws -> String {
        let english = "I wanted to let you know that Nora will not approve the 17 orders unless the review is complete."
        let german = "Ich möchte Ihnen hiermit mitteilen, dass Nora die 17 Bestellungen erst nach Abschluss der Prüfung freigeben wird."
        let wordy = "We are currently in the process of reviewing 17 reports."
        let matched = "I just wanted to let you know that we will not be able to send the 12 files until Monday."
        let instruction = "Tell Alex in one sentence that we will not be able to send the 12 files until Monday."
        switch task {
        case "probe":
            try await engine.testStyleReview()
            return "verified"
        case "DE-formal", "DE-casual":
            return try await engine.generateText(instruction: "Bitte Kai auf Deutsch in einem Satz um eine Antwort bis Donnerstag.", context: .empty, style: style)
        case "scope":
            let context = GenerationContext(selectedText: "The team is not authorized to publish the results before June.", surroundingText: "Canary429", fullTextLength: 100, cursorPosition: 8, source: .selection)
            return try await engine.generateText(instruction: "Make this shorter.", context: context, style: style)
        case "compose", "retry", "draft", "override":
            let request = switch task {
            case "draft": "Ask Nora in one sentence to review 17 reports by Friday."
            case "override": instruction + " Use a casual tone with a contraction."
            default: instruction
            }
            return try await engine.generateText(instruction: request, context: .empty, style: style, variationSeed: task == "retry" ? 42 : nil)
        case "edit":
            let context = GenerationContext(selectedText: wordy, surroundingText: "Canary429", fullTextLength: 100, cursorPosition: 8, source: .selection)
            return try await engine.generateText(instruction: "Shorten this and keep 17 as digits.", context: context, style: style)
        case "review", "wordy", "clean":
            let source = task == "review" ? matched : task == "wordy" ? wordy : "The meeting starts at noon."
            let edits = try await engine.analyzeStyle(source, style: style, temperaturePreset: preset)
            // Score the whole passage even when the model replaces only a phrase.
            var result = source
            for edit in edits.sorted(by: { $0.originalStart > $1.originalStart }) {
                guard edit.originalStart >= 0, edit.originalEnd <= result.count, edit.originalStart < edit.originalEnd else { throw WritingFailure.invalidReply }
                let start = result.index(result.startIndex, offsetBy: edit.originalStart)
                let end = result.index(result.startIndex, offsetBy: edit.originalEnd)
                guard result[start ..< end] == edit.originalText else { throw WritingFailure.invalidReply }
                result.replaceSubrange(start ..< end, with: edit.suggestedText)
            }
            return edits.isEmpty ? "" : result
        default:
            let source = switch task {
            case "DE": german
            case "rewrite": matched
            case "maybe": "I may reserve 6 seats for Sam if the venue confirms, but I cannot pay in advance."
            case "question": "Would you be able to let us know whether the 3 seats are still available?"
            case "protected": "Please keep in mind that the BluePeak guide is now available at https://example.org/v2/help."
            case "condition": "We might ship 28 BluePeak kits on Tuesday, but only if Ava approves the budget."
            default: english
            }
            return try await engine.rewriteSelection(source, style: style, preset: preset, customVocabulary: ["BluePeak", "Canary429"]).text
        }
    }
}
