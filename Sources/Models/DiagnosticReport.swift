//
//  DiagnosticReport.swift
//  TextWarden
//
//  Diagnostic report model for exporting system diagnostics (Issue #18)
//
//  SECURITY NOTICE:
//  This module MUST NEVER include user text content in exports.
//  Only include metadata (lengths, counts, timings) - never actual text.
//  User text may contain passwords, credentials, and personal information.
//

import AppKit
import CoreGraphics
import Foundation
import KeyboardShortcuts
import LaunchAtLogin

// MARK: - Path Sanitization

/// Utility for anonymizing file paths to protect user privacy
enum PathSanitizer {
    /// Patterns to detect and replace usernames in paths
    private static let userPathPattern: NSRegularExpression? = {
        do {
            return try NSRegularExpression(pattern: "/Users/[^/]+/", options: [])
        } catch {
            Logger.error("Failed to initialize path sanitizer: \(error.localizedDescription)", category: Logger.general)
            return nil
        }
    }()

    /// Anonymize a file path by replacing username with placeholder
    static func anonymize(_ path: String) -> String {
        guard let userPathPattern else { return "<redacted-path>" }

        let range = NSRange(path.startIndex..., in: path)
        return userPathPattern.stringByReplacingMatches(
            in: path,
            options: [],
            range: range,
            withTemplate: "/Users/[REDACTED]/"
        )
    }
}

// MARK: - Log Sanitization

/// Utility for sanitizing log file contents before export
enum LogSanitizer {
    /// Keywords that indicate sensitive content - lines containing these are removed
    private static let sensitiveKeywords = [
        "password", "passwd", "token", "secret", "credential",
        "apikey", "api_key", "api-key", "auth_token", "authtoken",
        "access_token", "accesstoken", "private_key", "privatekey", "authorization", "bearer ", "sk-ant-", "sk-or-", "sk-proj-", "xai-",
    ]

    /// Sanitize log file contents for safe export
    /// - Removes lines containing sensitive keywords
    /// - Anonymizes file paths containing usernames
    /// - Returns the sanitized content
    static func sanitize(_ content: String) -> String {
        let lines = content.components(separatedBy: .newlines)
        var sanitizedLines: [String] = []

        for line in lines {
            let lowercaseLine = line.lowercased()

            // Skip lines containing sensitive keywords
            if sensitiveKeywords.contains(where: { lowercaseLine.contains($0) }) {
                sanitizedLines.append("[LINE REDACTED - SENSITIVE KEYWORD]")
                continue
            }

            // Anonymize any file paths in the line
            let sanitizedLine = PathSanitizer.anonymize(line)
            sanitizedLines.append(sanitizedLine)
        }

        return sanitizedLines.joined(separator: "\n")
    }

    /// Sanitize a log file and write to destination
    /// - Parameters:
    ///   - sourcePath: Path to the original log file
    ///   - destinationURL: URL to write the sanitized log
    /// - Returns: True if successful
    static func sanitizeFile(from sourcePath: String, to destinationURL: URL) -> Bool {
        guard let content = try? String(contentsOfFile: sourcePath, encoding: .utf8) else {
            return false
        }

        let sanitized = sanitize(content)

        do {
            try sanitized.write(to: destinationURL, atomically: true, encoding: .utf8)
            return true
        } catch {
            Logger.warning("Failed to write sanitized log: \(error.localizedDescription)", category: Logger.errors)
            return false
        }
    }
}

#if canImport(FoundationModels)
    import FoundationModels
#endif

// MARK: - Apple Intelligence Style Checking Diagnostics

/// Apple Intelligence style checking diagnostics for export
struct AppleIntelligenceDiagnostics: Codable {
    /// Feature status
    let styleCheckingEnabled: Bool

    // Apple Intelligence availability
    let appleIntelligenceStatus: String
    let appleIntelligenceAvailable: Bool
    let statusMessage: String

    // Settings
    let selectedWritingStyle: String
    let temperaturePreset: String
    let confidenceThreshold: Double

    @MainActor
    static func current(preferences: UserPreferences) -> AppleIntelligenceDiagnostics {
        // Get Apple Intelligence status if available on macOS 26+
        var status = "Unknown"
        var available = false
        var statusMessage = "Requires macOS 26+"

        if #available(macOS 26.0, *) {
            // Access the shared FoundationModelsEngine to get status
            // Note: We can't easily access the singleton here without dependency injection,
            // so we check availability directly
            #if canImport(FoundationModels)
                let model = SystemLanguageModel.default
                switch model.availability {
                case .available:
                    status = "Available"
                    available = true
                    statusMessage = "Ready"
                case let .unavailable(reason):
                    switch reason {
                    case .appleIntelligenceNotEnabled:
                        status = "NotEnabled"
                        statusMessage = "Apple Intelligence not enabled in System Settings"
                    case .deviceNotEligible:
                        status = "DeviceNotEligible"
                        statusMessage = "Device not eligible (requires Apple Silicon)"
                    case .modelNotReady:
                        status = "ModelNotReady"
                        statusMessage = "Language model not ready yet"
                    @unknown default:
                        status = "Unknown"
                        statusMessage = "Unknown unavailability reason"
                    }
                }
            #endif
        }

        let preset = StyleTemperaturePreset(rawValue: preferences.styleTemperaturePreset) ?? .balanced

        return AppleIntelligenceDiagnostics(
            styleCheckingEnabled: preferences.enableStyleChecking,
            appleIntelligenceStatus: status,
            appleIntelligenceAvailable: available,
            statusMessage: statusMessage,
            selectedWritingStyle: UserPreferences.writingStyles.contains(preferences.selectedWritingStyle) ? preferences.selectedWritingStyle : "unknown",
            temperaturePreset: preset.label,
            confidenceThreshold: preferences.styleConfidenceThreshold
        )
    }
}

// MARK: - Performance Metrics

/// Performance metrics for a specific time range
struct PerformanceMetrics: Codable {
    let meanLatencyMs: Double
    let medianLatencyMs: Double
    let p90LatencyMs: Double
    let p95LatencyMs: Double
    let p99LatencyMs: Double
    let sampleCount: Int
}

/// Statistics for a specific time range
struct TimeRangeStatistics: Codable {
    let timeRange: String
    let errorsFound: Int
    let wordsAnalyzed: Int
    let analysisSessions: Int
    let suggestionsApplied: Int
    let suggestionsDismissed: Int
    let wordsAddedToDictionary: Int
    let improvementRate: Double
    let averageErrorsPer100Words: Double
    let categoryBreakdown: [String: Int]
    let performance: PerformanceMetrics?
    let resourceUsage: ResourceUsageMetrics?

    @MainActor
    static func from(_ stats: UserStatistics, timeRange: TimeRange) -> TimeRangeStatistics {
        let timeRangeName = switch timeRange {
        case .session:
            "Since App Start"
        case .day:
            "Last 24 Hours"
        case .week:
            "Last 7 Days"
        case .month:
            "Last 30 Days"
        case .ninetyDays:
            "Last 90 Days"
        }

        // Get latency samples for this time range
        let latencySamples = stats.latencySamples(in: timeRange)
        let performance: PerformanceMetrics?
        if !latencySamples.isEmpty {
            let sorted = latencySamples.sorted()
            let mean = sorted.reduce(0.0, +) / Double(sorted.count)
            let median = sorted[sorted.count / 2]
            let p90Index = Int(Double(sorted.count) * 0.9)
            let p95Index = Int(Double(sorted.count) * 0.95)
            let p99Index = Int(Double(sorted.count) * 0.99)

            performance = PerformanceMetrics(
                meanLatencyMs: mean,
                medianLatencyMs: median,
                p90LatencyMs: sorted[min(p90Index, sorted.count - 1)],
                p95LatencyMs: sorted[min(p95Index, sorted.count - 1)],
                p99LatencyMs: sorted[min(p99Index, sorted.count - 1)],
                sampleCount: sorted.count
            )
        } else {
            performance = nil
        }

        // Calculate resource usage metrics for this time range
        let resourceUsage = stats.resourceUsageMetrics(in: timeRange)

        return TimeRangeStatistics(
            timeRange: timeRangeName,
            errorsFound: stats.errorsFound(in: timeRange),
            wordsAnalyzed: stats.wordsAnalyzed(in: timeRange),
            analysisSessions: stats.analysisSessions(in: timeRange),
            suggestionsApplied: stats.suggestionsApplied(in: timeRange),
            suggestionsDismissed: stats.suggestionsDismissed(in: timeRange),
            wordsAddedToDictionary: stats.wordsAddedToDictionary(in: timeRange),
            improvementRate: stats.improvementRate(in: timeRange),
            averageErrorsPer100Words: stats.averageErrorsPer100Words(in: timeRange),
            categoryBreakdown: stats.categoryBreakdown(in: timeRange).filter { UserPreferences.allCategories.contains($0.key) },
            performance: performance,
            resourceUsage: resourceUsage
        )
    }
}

/// Comprehensive statistics snapshot for diagnostic reports
struct StatisticsSnapshot: Codable {
    // Cumulative totals (all-time)
    let errorsFound: Int
    let suggestionsApplied: Int
    let suggestionsDismissed: Int
    let wordsAddedToDictionary: Int
    let wordsAnalyzed: Int
    let analysisSessions: Int
    let sessionCount: Int
    let activeDaysCount: Int
    let currentStreak: Int

    // Milestone card interaction stats (not shown in UI, for analytics)
    let milestoneSupportClicks: Int
    let milestoneDismissClicks: Int
    let milestoneDisableClicks: Int

    // Cumulative metrics
    let improvementRate: Double
    let averageErrorsPer100Words: Double
    let categoryBreakdown: [String: Int]

    // All-time performance metrics
    let meanLatencyMs: Double
    let medianLatencyMs: Double
    let p90LatencyMs: Double
    let p95LatencyMs: Double
    let p99LatencyMs: Double
    let totalLatencySamples: Int

    /// All-time resource usage metrics
    let resourceUsage: ResourceUsageMetrics?

    // App launch tracking (for correlating resource usage with restarts)

    /// Time-filtered statistics (grouped by timeframe for performance insights)
    let timeRangeStatistics: [TimeRangeStatistics]

    @MainActor
    static func from(_ stats: UserStatistics) -> StatisticsSnapshot {
        // Generate statistics for all time ranges
        let timeRanges: [TimeRange] = [.session, .day, .week, .month, .ninetyDays]
        let timeRangeStats = timeRanges.map { TimeRangeStatistics.from(stats, timeRange: $0) }

        // Calculate overall resource usage metrics (all samples)
        let overallResourceUsage = stats.overallResourceUsageMetrics()

        return StatisticsSnapshot(
            errorsFound: stats.errorsFound,
            suggestionsApplied: stats.suggestionsApplied,
            suggestionsDismissed: stats.suggestionsDismissed,
            wordsAddedToDictionary: stats.wordsAddedToDictionary,
            wordsAnalyzed: stats.wordsAnalyzed,
            analysisSessions: stats.analysisSessions,
            sessionCount: stats.sessionCount,
            activeDaysCount: stats.activeDays.count,
            currentStreak: stats.currentStreak,
            milestoneSupportClicks: stats.milestoneSupportClicks,
            milestoneDismissClicks: stats.milestoneDismissClicks,
            milestoneDisableClicks: stats.milestoneDisableClicks,
            improvementRate: stats.improvementRate,
            averageErrorsPer100Words: stats.averageErrorsPer100Words,
            categoryBreakdown: stats.categoryBreakdown.filter { UserPreferences.allCategories.contains($0.key) },
            meanLatencyMs: stats.meanLatencyMs,
            medianLatencyMs: stats.medianLatencyMs,
            p90LatencyMs: stats.p90LatencyMs,
            p95LatencyMs: stats.p95LatencyMs,
            p99LatencyMs: stats.p99LatencyMs,
            totalLatencySamples: stats.latencySamples.count,
            resourceUsage: overallResourceUsage,
            timeRangeStatistics: timeRangeStats
        )
    }
}

/// System information for diagnostic reports
struct SystemInfo: Codable {
    let osVersion: String
    let architecture: String
    let locale: String

    static func current() -> SystemInfo {
        let processInfo = ProcessInfo.processInfo
        return SystemInfo(
            osVersion: processInfo.operatingSystemVersionString,
            architecture: getMachineArchitecture(),
            locale: Locale.availableIdentifiers.contains(Locale.current.identifier) ? Locale.current.identifier : "other"
        )
    }

    private static func getMachineArchitecture() -> String {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var machine = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &machine, &size, nil, 0)
        return String(cString: machine)
    }
}

/// Permissions status for diagnostic reports
struct PermissionsStatus: Codable {
    let accessibilityGranted: Bool
    let lastPermissionCheck: Date

    @MainActor
    static func current() -> PermissionsStatus {
        PermissionsStatus(
            accessibilityGranted: PermissionManager.shared.isPermissionGranted,
            lastPermissionCheck: Date()
        )
    }
}

/// Only counts leave the Mac. Never resolve or include application identifiers.
struct ApplicationState: Codable {
    let currentPauseDuration: String
    let discovered: Int
    let disabled: Int
    let paused: Int
    let timedAppPauses: Int
    let timedWebsitePauses: Int
    let safeTrials: Int
    let declinedTrials: Int

    @MainActor
    static func current(preferences p: UserPreferences) -> Self {
        Self(currentPauseDuration: p.pauseDuration.rawValue,
             discovered: p.discoveredApplications.count, disabled: p.disabledApplications.count,
             paused: p.appPauseDurations.values.filter { $0 != .active }.count,
             timedAppPauses: p.appPausedUntil.count, timedWebsitePauses: p.websitePausedUntil.count,
             safeTrials: p.safeTrialApplications.count, declinedTrials: p.declinedTrialApplications.count)
    }
}

/// Describe configuration without querying Keychain, contacting a server or reading the usage ledger.
struct WritingProviderDiagnostics: Codable {
    let provider: WritingProvider
    let destination: String
    let modelSelected: Bool
    let upstreamSelected: Bool
    let automaticReview: Bool
    let styleVerified: Bool
    let allowanceConfigured: Bool
    let dailyReviewLimit: Int
    let priceAvailable: Bool
    let billingMode: String

    @MainActor
    init(_ settings: WritingSettings) {
        let connection = settings.connection
        provider = connection.provider
        if provider == .apple {
            destination = "system"
        } else if provider.customServer {
            destination = SettingsDump.destination(connection.baseURL?.host)
        } else {
            destination = "provider"
        }
        modelSelected = !connection.model.isEmpty
        upstreamSelected = !connection.upstream.isEmpty
        automaticReview = settings.automatic
        styleVerified = settings.styleVerified
        allowanceConfigured = settings.limit > 0
        dailyReviewLimit = settings.dailyLimit
        priceAvailable = settings.quote?.valid(for: connection) == true
        billingMode = provider == .apple || connection.isLocalOllama ? "local" : settings.userManagedBilling ? "userManaged" : priceAvailable ? "metered" : "unpriced"
    }
}

struct SettingsDump: Codable {
    let displayLanguage: String
    let openInForeground: Bool
    let hasCompletedOnboarding: Bool
    let hasShownMenuBarTooltip: Bool
    let milestonesDisabled: Bool
    let milestonesShown: Int
    let customDictionaryCount: Int
    let ignoredRulesCount: Int
    let ignoredErrorTextsCount: Int
    let selectedGrammarEngine: String
    let languageToolDestination: String
    let languageToolAutomaticLanguage: Bool
    let languageToolCharacterLimit: Int
    let styleSensitivity: String
    let styleMinSentenceWords: Int
    let styleAutoLoadModel: Bool
    let styleInferencePreset: String
    let styleModelSelected: Bool
    let sketchPadCopyFormat: String
    let sketchPadShowLineNumbers: Bool
    let sketchPadHighlightLine: Bool
    let sketchPadShowInvisibles: Bool
    let sketchPadLineWrapping: Bool

    /// Launch
    let autoStart: Bool

    // Language & Grammar
    let selectedDialect: String
    let enabledCategories: [String]
    let enableLanguageDetection: Bool
    let excludedLanguages: [String]

    // Punctuation Rules
    let enforceOxfordComma: Bool
    let checkEllipsis: Bool
    let checkUnclosedQuotes: Bool
    let checkDashes: Bool

    // Predefined Wordlists
    let internetAbbreviationsEnabled: Bool
    let genZSlangEnabled: Bool
    let itTerminologyEnabled: Bool
    let brandNamesEnabled: Bool
    let personNamesEnabled: Bool
    let lastNamesEnabled: Bool
    let macOSDictionaryEnabled: Bool

    // Appearance
    let appTheme: String
    let overlayTheme: String
    let suggestionOpacity: Double
    let suggestionTextSize: Double
    let suggestionPosition: String
    let showUnderlines: Bool
    let underlineThickness: Double
    let maxErrorsForUnderlines: Int
    let indicatorPosition: String
    let enableHoverPopover: Bool
    let popoverHoverDelayMs: Int

    // Readability
    let readabilityEnabled: Bool
    let showReadabilityUnderlines: Bool
    let selectedTargetAudience: String

    // Style Checking
    let autoStyleChecking: Bool
    let alwaysShowCapsule: Bool

    // Website & App Overrides (counts only for privacy)
    let disabledWebsitesCount: Int
    let appUnderlinesDisabledCount: Int

    // Logging
    let logLevel: String
    let fileLoggingEnabled: Bool
    let customLogLocation: Bool

    // Debug Overlays
    let debugOverlaysEnabled: Bool
    let showTextFieldBounds: Bool
    let showCGWindowCoords: Bool
    let showCocoaCoords: Bool
    let showCharacterMarkers: Bool

    // Keyboard Shortcuts
    let keyboardShortcutsEnabled: Bool
    let shortcuts: [String: Bool]

    @MainActor
    static func from(_ preferences: UserPreferences) -> SettingsDump {
        SettingsDump(
            displayLanguage: DisplayLanguage.current,
            openInForeground: preferences.openInForeground,
            hasCompletedOnboarding: preferences.hasCompletedOnboarding,
            hasShownMenuBarTooltip: preferences.hasShownMenuBarTooltip,
            milestonesDisabled: preferences.milestonesDisabled,
            milestonesShown: preferences.shownMilestones.count,
            customDictionaryCount: preferences.customDictionary.count,
            ignoredRulesCount: preferences.ignoredRules.count,
            ignoredErrorTextsCount: preferences.ignoredErrorTexts.count,
            selectedGrammarEngine: preferences.selectedGrammarEngine.rawValue,
            languageToolDestination: destination(URLComponents(string: preferences.languageToolEndpoint)?.host),
            languageToolAutomaticLanguage: preferences.languageToolLanguage == "auto",
            languageToolCharacterLimit: preferences.languageToolCharacterLimit,
            styleSensitivity: StyleSensitivity(rawValue: preferences.styleSensitivity)?.rawValue ?? "unknown",
            styleMinSentenceWords: preferences.styleMinSentenceWords,
            styleAutoLoadModel: preferences.styleAutoLoadModel,
            styleInferencePreset: allowed(preferences.styleInferencePreset, ["balanced", "fast", "quality"]),
            styleModelSelected: !preferences.selectedModelId.isEmpty,
            sketchPadCopyFormat: allowed(preferences.sketchPadCopyFormat, ["plainText", "richText", "markdown"]),
            sketchPadShowLineNumbers: preferences.sketchPadShowLineNumbers,
            sketchPadHighlightLine: preferences.sketchPadHighlightLine,
            sketchPadShowInvisibles: preferences.sketchPadShowInvisibles,
            sketchPadLineWrapping: preferences.sketchPadLineWrapping,
            autoStart: LaunchAtLogin.isEnabled,
            selectedDialect: allowed(preferences.selectedDialect, UserPreferences.availableDialects),
            enabledCategories: preferences.enabledCategories.filter { UserPreferences.allCategories.contains($0) }.sorted(),
            enableLanguageDetection: preferences.enableLanguageDetection,
            excludedLanguages: preferences.excludedLanguages
                .filter { code in UserPreferences.availableLanguages.contains { $0.code == code } }
                .map(UserPreferences.languageDiagnosticLabel(for:))
                .sorted(),
            enforceOxfordComma: preferences.enforceOxfordComma,
            checkEllipsis: preferences.checkEllipsis,
            checkUnclosedQuotes: preferences.checkUnclosedQuotes,
            checkDashes: preferences.checkDashes,
            internetAbbreviationsEnabled: preferences.enableInternetAbbreviations,
            genZSlangEnabled: preferences.enableGenZSlang,
            itTerminologyEnabled: preferences.enableITTerminology,
            brandNamesEnabled: preferences.enableBrandNames,
            personNamesEnabled: preferences.enablePersonNames,
            lastNamesEnabled: preferences.enableLastNames,
            macOSDictionaryEnabled: preferences.enableMacOSDictionary,
            appTheme: allowed(preferences.appTheme, UserPreferences.themeOptions),
            overlayTheme: allowed(preferences.overlayTheme, UserPreferences.themeOptions),
            suggestionOpacity: preferences.suggestionOpacity,
            suggestionTextSize: preferences.suggestionTextSize,
            suggestionPosition: allowed(preferences.suggestionPosition, UserPreferences.suggestionPositions),
            showUnderlines: preferences.showUnderlines,
            underlineThickness: preferences.underlineThickness,
            maxErrorsForUnderlines: preferences.maxErrorsForUnderlines,
            indicatorPosition: allowed(preferences.indicatorPosition, UserPreferences.indicatorPositions),
            enableHoverPopover: preferences.enableHoverPopover,
            popoverHoverDelayMs: preferences.popoverHoverDelayMs,
            readabilityEnabled: preferences.readabilityEnabled,
            showReadabilityUnderlines: preferences.showReadabilityUnderlines,
            selectedTargetAudience: allowed(preferences.selectedTargetAudience, UserPreferences.targetAudienceOptions),
            autoStyleChecking: preferences.autoStyleChecking,
            alwaysShowCapsule: preferences.alwaysShowCapsule,
            disabledWebsitesCount: preferences.disabledWebsites.count,
            appUnderlinesDisabledCount: preferences.appUnderlinesDisabled.count,
            logLevel: Logger.minimumLogLevel.rawValue,
            fileLoggingEnabled: Logger.fileLoggingEnabled,
            customLogLocation: Logger.customLogFilePath != nil,
            debugOverlaysEnabled: preferences.showDebugBorderTextFieldBounds ||
                preferences.showDebugBorderCGWindowCoords ||
                preferences.showDebugBorderCocoaCoords ||
                preferences.showDebugCharacterMarkers,
            showTextFieldBounds: preferences.showDebugBorderTextFieldBounds,
            showCGWindowCoords: preferences.showDebugBorderCGWindowCoords,
            showCocoaCoords: preferences.showDebugBorderCocoaCoords,
            showCharacterMarkers: preferences.showDebugCharacterMarkers,
            keyboardShortcutsEnabled: preferences.keyboardShortcutsEnabled,
            shortcuts: collectShortcuts()
        )
    }

    static func destination(_ host: String?) -> String {
        guard let host, !host.isEmpty else { return "invalid" }
        return WritingConnection.loopback(host) ? "loopback" : "remote"
    }

    private static func allowed(_ value: String, _ choices: [String]) -> String {
        choices.contains(value) ? value : "unknown"
    }

    @MainActor
    private static func collectShortcuts() -> [String: Bool] {
        let actions: [KeyboardShortcuts.Name] = [
            .toggleTextWarden, .fixAllObvious, .showGrammarSuggestions, .showStyleSuggestions,
            .showAICompose, .showReadability, .toggleSketchPad, .runStyleCheck, .quickRewrite,
            .acceptSuggestion, .dismissSuggestion, .previousSuggestion, .nextSuggestion, .chooseSuggestionByNumber,
        ] + KeyboardShortcuts.Name.quickApplyShortcuts
        return Dictionary(uniqueKeysWithValues: actions.map { ($0.rawValue, KeyboardShortcuts.getShortcut(for: $0) != nil) })
    }
}

// MARK: - Performance Profiling Diagnostics

/// Diagnostics for OSSignposter-based performance profiling
struct PerformanceProfilingDiagnostics: Codable {
    let operationMetrics: [String: OperationMetricsSnapshot]
    let eventCounts: [String: Int]
    let exportTimestamp: Date

    static func current() -> PerformanceProfilingDiagnostics {
        // Note: SignpostExporter.exportRecentSignposts() is intentionally skipped
        // because OSLogStore queries can take 30+ seconds and block the UI.
        // The in-memory metrics provide the key performance data we need.
        // Signposts can still be viewed in Instruments for detailed analysis.
        PerformanceProfilingDiagnostics(
            operationMetrics: PerformanceProfiler.shared.getMetricsSnapshot(),
            eventCounts: PerformanceProfiler.shared.getEventCounts(),
            exportTimestamp: Date()
        )
    }
}

/// Complete diagnostic report
struct DiagnosticReport: Codable {
    let reportTimestamp: Date
    let reportVersion: String

    // Build & App Info
    let appVersion: String
    let buildNumber: String
    let buildTimestamp: String

    // System Info
    let systemInfo: SystemInfo
    let permissionsStatus: PermissionsStatus
    let applicationState: ApplicationState

    /// Allowlisted configuration
    let settings: SettingsDump
    let writingProvider: WritingProviderDiagnostics

    /// Statistics (comprehensive with time-range breakdown and performance metrics)
    let statistics: StatisticsSnapshot

    /// Apple Intelligence Style Checking
    let appleIntelligence: AppleIntelligenceDiagnostics

    /// Strategy Profiles (auto-detected app capabilities)
    let strategyProfileCount: Int
    let editableProfileCount: Int
    let rangeBoundsProfileCount: Int

    /// Performance Profiling (OSSignposter metrics and signposts)
    let performanceProfiling: PerformanceProfilingDiagnostics

    let crashReportCount: Int
    let sessionErrors: [String: Logger.ErrorSummary]

    @MainActor
    static func generate(
        preferences: UserPreferences,
        crashReportCount: Int = 0,
        writing: WritingSettings? = nil
    ) -> DiagnosticReport {
        let profiles = StrategyProfileCache.shared.allProfiles
        return DiagnosticReport(
            reportTimestamp: Date(),
            reportVersion: "9.0",
            appVersion: BuildInfo.appVersion,
            buildNumber: BuildInfo.buildNumber,
            buildTimestamp: BuildInfo.buildTimestamp,
            systemInfo: SystemInfo.current(),
            permissionsStatus: PermissionsStatus.current(),
            applicationState: ApplicationState.current(preferences: preferences),
            settings: SettingsDump.from(preferences),
            writingProvider: WritingProviderDiagnostics(writing ?? .shared),
            statistics: StatisticsSnapshot.from(UserStatistics.shared),
            appleIntelligence: AppleIntelligenceDiagnostics.current(preferences: preferences),
            strategyProfileCount: profiles.count,
            editableProfileCount: profiles.filter(\.axValueSettable).count,
            rangeBoundsProfileCount: profiles.filter { $0.boundsForRange == .supported }.count,
            performanceProfiling: PerformanceProfilingDiagnostics.current(),
            crashReportCount: crashReportCount,
            sessionErrors: Logger.sessionErrors
        )
    }

    /// Export as JSON string
    func toJSON() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        guard let data = try? encoder.encode(self) else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }

    /// Build a fresh, single-file archive. An existing destination may contain older private attachments.
    @MainActor
    static func exportAsZIP(to destinationURL: URL, preferences: UserPreferences, writing: WritingSettings? = nil) async -> Bool {
        let count = await Task.detached(priority: .utility) {
            let path = NSString(string: "~/Library/Logs/DiagnosticReports").expandingTildeInPath
            let files = try? FileManager.default.contentsOfDirectory(atPath: path)
            return files?.filter {
                $0.hasPrefix("TextWarden") && ($0.hasSuffix(".crash") || $0.hasSuffix(".ips"))
            }.count ?? 0
        }.value
        let report = generate(preferences: preferences, crashReportCount: count, writing: writing)
        return await Task.detached(priority: .utility) {
            let manager = FileManager.default
            let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                defer { try? manager.removeItem(at: directory) }
                guard let json = report.toJSON() else { return false }
                let overview = directory.appendingPathComponent("diagnostic_overview.json")
                try json.write(to: overview, atomically: true, encoding: .utf8)
                let archive = directory.appendingPathComponent("report.zip")
                let zip = Process()
                zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                zip.arguments = ["-q", "-X", "-j", archive.path, overview.path]
                zip.environment = [:]
                try zip.run()
                zip.waitUntilExit()
                guard zip.terminationStatus == 0 else { return false }
                try Data(contentsOf: archive).write(to: destinationURL, options: .atomic)
                return true
            } catch {
                Logger.error("Failed to create diagnostic archive", category: Logger.errors)
                return false
            }
        }.value
    }
}
