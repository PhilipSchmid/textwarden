// GrammarError.swift
// Swift model for grammar errors

import Foundation

/// Severity level of a grammar error
@objc public enum GrammarErrorSeverity: Int, CustomStringConvertible, Sendable {
    case error
    case warning
    case info

    public var description: String {
        switch self {
        case .error: "Error"
        case .warning: "Warning"
        case .info: "Info"
        }
    }

    /// Convert from FFI ErrorSeverity enum
    init(ffiSeverity: ErrorSeverity) {
        switch ffiSeverity {
        case .Error: self = .error
        case .Warning: self = .warning
        case .Info: self = .info
        }
    }
}

/// Represents a grammar error detected in text by the Rust grammar engine.
///
/// `GrammarErrorModel` provides:
/// - Character range (`start`/`end`) for highlighting
/// - Human-readable `message` explaining the error
/// - `suggestions` array with possible corrections
/// - `category` and `lintId` for filtering and learning
///
/// Thread-safe: All properties are immutable (`@unchecked Sendable`).
@objc public class GrammarErrorModel: NSObject, @unchecked Sendable {
    /// Zero-based character offset where error starts
    @objc public let start: Int

    /// Zero-based character offset where error ends
    @objc public let end: Int

    /// Human-readable error message
    @objc public let message: String

    /// Error severity level (kept for backwards compatibility)
    @objc public let severity: GrammarErrorSeverity

    /// Grammar check category (e.g., "Spelling", "Grammar", "Style")
    @objc public let category: String

    /// Key used by stored ignore preferences.
    @objc public let lintId: String
    let ruleName: String?

    /// Suggested replacements for the error
    @objc public let suggestions: [String]

    /// Initialize from FFI GrammarError (opaque type)
    init(ffiError: GrammarErrorRef) {
        start = Int(ffiError.start())
        end = Int(ffiError.end())
        message = ffiError.message().toString()
        severity = GrammarErrorSeverity(ffiSeverity: ffiError.severity())
        category = ffiError.category().toString()
        lintId = ffiError.lint_id().toString()
        ruleName = ffiError.rule_name().toString()

        // Convert RustVec<RustString> to [String]
        let rustSuggestions = ffiError.suggestions()
        suggestions = rustSuggestions.map { rustStrRef in
            rustStrRef.as_str().toString()
        }

        super.init()
    }

    /// Convenience initializer for testing
    @objc public init(start: Int, end: Int, message: String, severity: GrammarErrorSeverity, category: String, lintId: String, ruleName: String? = nil, suggestions: [String] = []) {
        self.start = start
        self.end = end
        self.message = message
        self.severity = severity
        self.category = category
        self.lintId = lintId
        self.ruleName = ruleName
        self.suggestions = suggestions
        super.init()
    }

    override public var description: String {
        let suggestionsStr = suggestions.isEmpty ? "" : " -> [\(suggestions.joined(separator: ", "))]"
        return "[\(severity)] \(message) (\(lintId)) at \(start):\(end)\(suggestionsStr)"
    }
}

/// Result of analyzing text for grammar errors.
///
/// Returned by `GrammarEngine.analyzeText()` methods. Contains:
/// - `errors`: Array of detected grammar issues
/// - `wordCount`: Number of words analyzed (for statistics)
/// - `analysisTimeMs`: Performance timing for profiling
/// - Memory metrics for resource monitoring
@objc public class GrammarAnalysisResult: NSObject {
    /// List of detected grammar errors
    @objc public let errors: [GrammarErrorModel]

    /// Total number of words analyzed
    @objc public let wordCount: Int

    /// Analysis time in milliseconds
    @objc public let analysisTimeMs: UInt64

    /// Memory usage before analysis (bytes)
    @objc public let memoryBeforeBytes: UInt64

    /// Memory usage after analysis (bytes)
    @objc public let memoryAfterBytes: UInt64

    /// Memory delta (after - before) in bytes
    @objc public let memoryDeltaBytes: Int64

    /// True if document is primarily non-English (>60% excluded language)
    /// Used to skip readability analysis, which is English-specific
    @objc public let isNonEnglishDocument: Bool

    // MARK: - Timing Breakdown for Performance Profiling

    /// Time spent building the merged dictionary with custom wordlists (ms)
    @objc public let dictionaryBuildMs: UInt64

    /// Time spent creating and configuring the Harper linter (ms)
    @objc public let linterSetupMs: UInt64

    /// Time spent parsing text into a Harper Document (ms)
    @objc public let documentParseMs: UInt64

    /// Time spent in Harper's lint() call - the core analysis (ms)
    @objc public let harperLintMs: UInt64

    /// Time spent in post-processing (converting lints, dedup, language filter) (ms)
    @objc public let postProcessMs: UInt64

    /// Initialize from FFI AnalysisResult (opaque type)
    init(ffiResult: AnalysisResultRef) {
        let ffiErrors = ffiResult.errors()
        errors = ffiErrors.map { GrammarErrorModel(ffiError: $0) }
        wordCount = Int(ffiResult.word_count())
        analysisTimeMs = ffiResult.analysis_time_ms()
        memoryBeforeBytes = ffiResult.memory_before_bytes()
        memoryAfterBytes = ffiResult.memory_after_bytes()
        memoryDeltaBytes = ffiResult.memory_delta_bytes()
        isNonEnglishDocument = ffiResult.is_non_english_document()
        dictionaryBuildMs = ffiResult.dictionary_build_ms()
        linterSetupMs = ffiResult.linter_setup_ms()
        documentParseMs = ffiResult.document_parse_ms()
        harperLintMs = ffiResult.harper_lint_ms()
        postProcessMs = ffiResult.post_process_ms()
        super.init()
    }

    /// Convenience initializer for testing
    @objc public init(
        errors: [GrammarErrorModel],
        wordCount: Int,
        analysisTimeMs: UInt64,
        memoryBeforeBytes: UInt64 = 0,
        memoryAfterBytes: UInt64 = 0,
        memoryDeltaBytes: Int64 = 0,
        isNonEnglishDocument: Bool = false,
        dictionaryBuildMs: UInt64 = 0,
        linterSetupMs: UInt64 = 0,
        documentParseMs: UInt64 = 0,
        harperLintMs: UInt64 = 0,
        postProcessMs: UInt64 = 0
    ) {
        self.errors = errors
        self.wordCount = wordCount
        self.analysisTimeMs = analysisTimeMs
        self.memoryBeforeBytes = memoryBeforeBytes
        self.memoryAfterBytes = memoryAfterBytes
        self.memoryDeltaBytes = memoryDeltaBytes
        self.isNonEnglishDocument = isNonEnglishDocument
        self.dictionaryBuildMs = dictionaryBuildMs
        self.linterSetupMs = linterSetupMs
        self.documentParseMs = documentParseMs
        self.harperLintMs = harperLintMs
        self.postProcessMs = postProcessMs
        super.init()
    }

    override public var description: String {
        "Analysis: \(errors.count) errors in \(wordCount) words (\(analysisTimeMs)ms: dict=\(dictionaryBuildMs)ms, linter=\(linterSetupMs)ms, parse=\(documentParseMs)ms, lint=\(harperLintMs)ms, post=\(postProcessMs)ms)"
    }
}
