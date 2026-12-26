//
//  AnalysisCoordinator+GrammarAnalysis.swift
//  TextWarden
//
//  Grammar analysis functionality extracted from AnalysisCoordinator.
//  Handles text analysis, Harper grammar engine integration, and LLM style analysis dispatch.
//

import AppKit
@preconcurrency import ApplicationServices
import Foundation

/// Immutable identity for one background grammar request.
///
/// AXUIElement is safe to retain for the lifetime of the request. The value is only compared
/// on the main actor after analysis completes; grammar work never accesses it off-main.
struct GrammarAnalysisRequest: @unchecked Sendable {
    let generation: UInt64
    let sourceText: String
    let context: ApplicationContext
    let element: AXUIElement?

    func matches(
        currentGeneration: UInt64,
        currentText: String?,
        currentContext: ApplicationContext?,
        currentElement: AXUIElement?
    ) -> Bool {
        guard generation == currentGeneration,
              let currentText, sourceText.utf8.elementsEqual(currentText.utf8),
              context == currentContext
        else {
            return false
        }

        switch (element, currentElement) {
        case (nil, nil):
            return true
        case let (expected?, current?):
            return CFEqual(expected, current)
        default:
            return false
        }
    }
}

// MARK: - Grammar Analysis

extension AnalysisCoordinator {
    // MARK: - Configuration Capture

    /// Configuration for grammar analysis captured from UserPreferences
    struct GrammarConfig {
        let dialect: String
        let enableInternetAbbrev: Bool
        let enableGenZSlang: Bool
        let enableITTerminology: Bool
        let enableBrandNames: Bool
        let enablePersonNames: Bool
        let enableLastNames: Bool
        let enableLanguageDetection: Bool
        let excludedLanguages: [String]
        let enforceOxfordComma: Bool
        let checkEllipsis: Bool
        let checkUnclosedQuotes: Bool
        let checkDashes: Bool
    }

    /// Capture grammar preferences on main thread before async dispatch
    func captureGrammarConfig() -> GrammarConfig {
        GrammarConfig(
            dialect: userPreferences.selectedDialect,
            enableInternetAbbrev: userPreferences.enableInternetAbbreviations,
            enableGenZSlang: userPreferences.enableGenZSlang,
            enableITTerminology: userPreferences.enableITTerminology,
            enableBrandNames: userPreferences.enableBrandNames,
            enablePersonNames: userPreferences.enablePersonNames,
            enableLastNames: userPreferences.enableLastNames,
            enableLanguageDetection: userPreferences.enableLanguageDetection,
            excludedLanguages: Array(userPreferences.excludedLanguages),
            enforceOxfordComma: userPreferences.enforceOxfordComma,
            checkEllipsis: userPreferences.checkEllipsis,
            checkUnclosedQuotes: userPreferences.checkUnclosedQuotes,
            checkDashes: userPreferences.checkDashes
        )
    }

    /// Invalidate any grammar result that has not reached the main actor yet.
    func invalidateGrammarAnalysis() {
        grammarAnalysisGeneration &+= 1
        pendingHarperAnalysis?.cancel()
        pendingHarperAnalysis = nil
        languageToolTask?.cancel()
        languageToolTask = nil
    }

    /// Create an identity token for a newly dispatched grammar request.
    private func beginGrammarAnalysis(
        text: String,
        context: ApplicationContext,
        element: AXUIElement?
    ) -> GrammarAnalysisRequest {
        invalidateGrammarAnalysis()
        return GrammarAnalysisRequest(
            generation: grammarAnalysisGeneration,
            sourceText: text,
            context: context,
            element: element
        )
    }

    /// Check all mutable inputs that could make a completed result stale.
    private func isCurrentGrammarAnalysis(_ request: GrammarAnalysisRequest) -> Bool {
        request.matches(
            currentGeneration: grammarAnalysisGeneration,
            currentText: currentSegment?.content,
            currentContext: monitoredContext,
            currentElement: textMonitor.monitoredElement
        )
    }

    // MARK: - Main Analysis Entry Points

    /// Analyze text with incremental support - internal for extension access
    func analyzeText(_ segment: TextSegment) {
        // Skip analysis if we're actively applying a replacement
        // The text will be re-analyzed after the replacement completes
        if isApplyingReplacement {
            Logger.debug("AnalysisCoordinator: Skipping analysis during replacement", category: Logger.analysis)
            return
        }

        let text = segment.content

        // Check if text has changed significantly
        let hasChanged = !text.utf8.elementsEqual(previousText.utf8)

        guard hasChanged else { return }

        if WritingSettings.shared.connection.provider != .apple,
           let element = textMonitor.monitoredElement, let context = monitoredContext
        {
            remoteReview.observe(owner: reviewID(for: element), text: text, eligible: { [weak self] in
                guard let self else { return false }
                return (!context.isBrowser || browserURL().map { self.userPreferences.isEnabled(forURL: $0) } == true) &&
                    userPreferences.isEnabled && userPreferences.effectivePauseScope(for: context.bundleIdentifier) == nil &&
                    previousText == text && textMonitor.monitoredElement.map { CFEqual($0, element) } == true &&
                    NSWorkspace.shared.frontmostApplication?.processIdentifier == context.processID &&
                    suggestionTracker.shouldRunAutoStyleAnalysis() && textMonitor.isEditableElement(element)
            }, publish: { [weak self] edits in
                guard let self else { return }
                let sensitivity = StyleSensitivity(rawValue: userPreferences.styleSensitivity) ?? .balanced
                let visible = edits.filter {
                    self.suggestionTracker.shouldShowStyleSuggestion(originalText: $0.originalText, confidence: $0.confidence, impact: $0.impact, source: "writingProvider", isManualCheck: false, sensitivity: sensitivity)
                }
                currentStyleSuggestions = filterStyleSuggestionsNotOverlappingGrammarErrors(visible, grammarErrors: currentErrors)
                styleAnalysisSourceText = text
                floatingIndicator.showStyleSuggestionsReady(count: currentStyleSuggestions.count, styleSuggestions: currentStyleSuggestions)
            })
        }
        // Both engines check the whole document. Limit automatic style work on small edits.
        let checkStyle = userPreferences.selectedGrammarEngine == .languageTool || text.count < 1000 || textHasChangedSignificantly(text)
        analyzeFullText(segment, checkStyle: checkStyle)

        previousText = text
    }

    /// Analyze full text with DECOUPLED grammar and style checking
    /// Grammar results are shown immediately; style results are added asynchronously
    func analyzeFullText(_ segment: TextSegment, checkStyle: Bool = true) {
        Logger.debug("AnalysisCoordinator: analyzeFullText called", category: Logger.analysis)

        let capturedElement = textMonitor.monitoredElement
        let segmentContent = segment.content
        let grammarConfig = captureGrammarConfig()
        runGrammarAnalysis(
            segment: segment,
            text: segmentContent,
            config: grammarConfig,
            element: capturedElement
        )

        guard checkStyle else { return }
        let shouldRunStyle = shouldRunAutoStyleChecking()
        if shouldRunStyle {
            runDebouncedStyleAnalysis(text: segmentContent)
        } else {
            styleDebounceTimer?.invalidate()
            styleDebounceTimer = nil
        }
    }

    /// Run grammar analysis asynchronously
    func runGrammarAnalysis(
        segment: TextSegment,
        text: String,
        config: GrammarConfig,
        element: AXUIElement?
    ) {
        // Capture grammar engine reference before async dispatch
        let grammarEngineRef = grammarEngine
        let request = beginGrammarAnalysis(
            text: text,
            context: segment.context,
            element: element
        )

        if userPreferences.selectedGrammarEngine == .languageTool {
            let profile = LanguageToolProfile(userPreferences)
            if !currentErrors.isEmpty {
                if suggestionPopover.isVisible, suggestionPopover.currentStyleSuggestion == nil { suggestionPopover.hide() }
                applyFilters(to: [], sourceText: text, element: element, recordSuccessfulCheck: false)
            }
            languageToolTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(600))
                    guard let self, isCurrentGrammarAnalysis(request) else { return }
                    let result = try await profile.analyze(text)
                    guard !Task.isCancelled, isCurrentGrammarAnalysis(request) else { return }
                    await handleGrammarResults(result, request: request, segment: segment)
                } catch {
                    guard let self, !Task.isCancelled, isCurrentGrammarAnalysis(request) else { return }
                    let empty = GrammarAnalysisResult(errors: [], wordCount: 0, analysisTimeMs: 0)
                    let tooLong = if case LanguageToolError.textTooLong = error { true } else { false }
                    RuntimeHealthStore.shared.update(state: .limited, reason: tooLong ? .grammarTextLimit : .grammarEngineUnavailable,
                                                     capabilities: capabilities(for: segment.context).subtracting(.grammar),
                                                     context: segment.context, action: .openSettings, grammarFailureDetail: (error as? LanguageToolError)?.checkMessage)
                    await handleGrammarResults(empty, request: request, segment: segment, completedCheck: false)
                }
            }
            return
        }

        let work = DispatchWorkItem { [weak self] in
            guard self != nil else { return }

            Logger.debug("AnalysisCoordinator: Calling Harper grammar engine (langDetect=\(config.enableLanguageDetection), excludedLangs=\(config.excludedLanguages))...", category: Logger.analysis)

            let grammarResult = grammarEngineRef.analyzeText(
                text,
                dialect: config.dialect,
                enableInternetAbbrev: config.enableInternetAbbrev,
                enableGenZSlang: config.enableGenZSlang,
                enableITTerminology: config.enableITTerminology,
                enableBrandNames: config.enableBrandNames,
                enablePersonNames: config.enablePersonNames,
                enableLastNames: config.enableLastNames,
                enableLanguageDetection: config.enableLanguageDetection,
                excludedLanguages: config.excludedLanguages,
                enforceOxfordComma: config.enforceOxfordComma,
                checkEllipsis: config.checkEllipsis,
                checkUnclosedQuotes: config.checkUnclosedQuotes,
                checkDashes: config.checkDashes
            )

            Logger.debug("AnalysisCoordinator: Harper returned \(grammarResult.errors.count) error(s)", category: Logger.analysis)

            Task { @MainActor [weak self] in
                guard let self else { return }
                if grammarAnalysisGeneration == request.generation {
                    pendingHarperAnalysis = nil
                }
                await handleGrammarResults(grammarResult, request: request, segment: segment)
            }
        }
        pendingHarperAnalysis = work
        analysisQueue.async(execute: work)
    }

    /// Process grammar results and update UI
    private func handleGrammarResults(
        _ result: GrammarAnalysisResult,
        request: GrammarAnalysisRequest,
        segment: TextSegment,
        completedCheck: Bool = true
    ) async {
        guard isCurrentGrammarAnalysis(request) else { return }
        let text = request.sourceText
        let element = request.element
        let audience = TargetAudience(fromDisplayName: userPreferences.selectedTargetAudience) ?? .general
        let checkReadability = userPreferences.readabilityEnabled && !result.isNonEnglishDocument
        let errors = result.errors
        let prepared = await Task.detached(priority: .userInitiated) {
            let wordCount = text.split(separator: " ").count
            let categories = errors.reduce(into: [String: Int]()) { counts, error in
                counts[error.category, default: 0] += 1
            }
            let indices = errors.isEmpty ? [:] : TextIndexConverter.stringIndicesByScalarOffset(in: text)
            let listMarkers = errors.isEmpty ? [] : TextPreprocessor.excludeListMarkers(from: text)
            let readability = checkReadability && wordCount >= 30
                ? ReadabilityCalculator.shared.analyzeForTargetAudience(text, targetAudience: audience)
                : nil
            return (wordCount: wordCount, categories: categories, indices: indices, listMarkers: listMarkers, readability: readability)
        }.value

        guard !Task.isCancelled, isCurrentGrammarAnalysis(request), !isInReplacementMode else { return }
        var readability = prepared.readability
        var checkedAudience = audience
        var checkedReadability = checkReadability
        while userPreferences.readabilityEnabled, !result.isNonEnglishDocument, prepared.wordCount >= 30 {
            let currentAudience = TargetAudience(fromDisplayName: userPreferences.selectedTargetAudience) ?? .general
            guard !checkedReadability || checkedAudience != currentAudience else { break }
            checkedReadability = true
            checkedAudience = currentAudience
            readability = await Task.detached(priority: .userInitiated) {
                ReadabilityCalculator.shared.analyzeForTargetAudience(text, targetAudience: currentAudience)
            }.value
            guard !Task.isCancelled, isCurrentGrammarAnalysis(request), !isInReplacementMode else { return }
        }
        lastAnalyzedText = text
        let errorsWithCachedAI = enhanceErrorsWithCachedAI(errors, sourceText: text)
        if completedCheck {
            statistics.recordDetailedAnalysisSession(
                wordsProcessed: prepared.wordCount,
                errorsFound: errors.count,
                bundleIdentifier: monitoredContext?.bundleIdentifier,
                categoryBreakdown: prepared.categories,
                latencyMs: Double(result.analysisTimeMs)
            )
        }

        let currentAudience = TargetAudience(fromDisplayName: userPreferences.selectedTargetAudience) ?? .general
        currentReadabilityAnalysis = userPreferences.readabilityEnabled && checkedAudience == currentAudience ? readability : nil
        currentReadabilityResult = currentReadabilityAnalysis?.overallResult
        cleanupStaleReadabilitySuggestions(currentComplexRanges: currentReadabilityAnalysis?.complexSentences.map(\.range) ?? [])

        applyFilters(to: errorsWithCachedAI, sourceText: text, element: element, recordSuccessfulCheck: completedCheck,
                     indices: prepared.indices, listMarkers: prepared.listMarkers)

        Logger.debug("AnalysisCoordinator: Grammar analysis complete, UI updated", category: Logger.analysis)

        // Enhance readability errors with AI suggestions
        enhanceReadabilityErrorsWithAI(
            errors: errorsWithCachedAI,
            sourceText: text,
            element: element,
            segment: segment
        )
    }

    /// Check if text has changed significantly
    func textHasChangedSignificantly(_ newText: String) -> Bool {
        let oldCount = previousText.count
        let newCount = newText.count

        // Consider significant if >10% change or >100 chars
        let diff = abs(newCount - oldCount)
        return diff > 100 || diff > oldCount / 10
    }

    /// Check if text contains at least one sentence with the minimum word count
    /// Used to gate style analysis - no point running expensive LLM on short snippets
    func containsSentenceWithMinWords(_ text: String, minWords: Int) -> Bool {
        // Split text into sentences using common sentence terminators
        // This handles: "Hello. World!" → ["Hello", " World"]
        let sentenceTerminators = CharacterSet(charactersIn: ".!?")
        let sentences = text.components(separatedBy: sentenceTerminators)

        for sentence in sentences {
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // Count words in this sentence
            let wordCount = trimmed.split(separator: " ").count(where: { !$0.isEmpty })
            if wordCount >= minWords {
                return true
            }
        }

        return false
    }

    // MARK: - Style Analysis Helpers

    /// Check if auto style checking should run
    /// Returns true if style checking is enabled (auto checking is now always on when enabled)
    func shouldRunAutoStyleChecking() -> Bool {
        let styleCheckingEnabled = userPreferences.enableStyleChecking
        Logger.debug("AnalysisCoordinator: Style check eligibility - enabled=\(styleCheckingEnabled)", category: Logger.llm)
        return styleCheckingEnabled && WritingSettings.shared.connection.provider == .apple
    }

    /// Run debounced style analysis after grammar check completes
    /// Uses Apple Intelligence (Foundation Models) with defensive rate limiting
    func runDebouncedStyleAnalysis(text: String) {
        // Cancel any pending style check
        styleDebounceTimer?.invalidate()

        // Schedule new style check with debounce delay
        styleDebounceTimer = Timer.scheduledTimer(withTimeInterval: autoStyleCheckDebounceDelay, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                self?.executeAutoStyleCheck(text: text)
            }
        }
    }

    /// Execute auto style check with defensive rate limiting
    private func executeAutoStyleCheck(text: String) {
        // Guard: Don't run if already in progress
        guard WritingSettings.shared.connection.provider == .apple, !isAutoStyleCheckInProgress else {
            Logger.debug("Auto style check: Skipping - already in progress", category: Logger.llm)
            return
        }

        // Guard: Don't run if manual style check is active
        guard !isManualStyleCheckActive else {
            Logger.debug("Auto style check: Skipping - manual check active", category: Logger.llm)
            return
        }

        // Guard: Don't run if suppressed (user just acted on style suggestions)
        // This prevents the "endless suggestion loop" where applying a suggestion
        // triggers re-analysis that finds new suggestions
        guard suggestionTracker.shouldRunAutoStyleAnalysis() else {
            Logger.debug("Auto style check: Skipping - suppressed until user edit", category: Logger.llm)
            return
        }

        // Guard: Minimum text length
        guard text.count >= autoStyleCheckMinTextLength else {
            Logger.debug("Auto style check: Skipping - text too short (\(text.count) < \(autoStyleCheckMinTextLength))", category: Logger.llm)
            return
        }

        // Guard: Rate limiting - minimum interval between checks
        if let lastCheck = lastAutoStyleCheckTime {
            let elapsed = Date().timeIntervalSince(lastCheck)
            guard elapsed >= autoStyleCheckMinInterval else {
                Logger.debug("Auto style check: Skipping - too soon (\(Int(elapsed))s < \(Int(autoStyleCheckMinInterval))s)", category: Logger.llm)
                return
            }
        }

        // Guard: Text must have changed since last check
        let textHash = text.hashValue
        if let lastHash = lastAutoStyleCheckTextHash, lastHash == textHash {
            Logger.debug("Auto style check: Skipping - text unchanged", category: Logger.llm)
            return
        }

        // Guard: Apple Intelligence must be available (macOS 26+)
        guard #available(macOS 26.0, *) else {
            Logger.debug("Auto style check: Skipping - requires macOS 26+", category: Logger.llm)
            return
        }

        // Guard: Must have monitored element and context
        guard let element = textMonitor.monitoredElement,
              let context = monitoredContext
        else {
            Logger.debug("Auto style check: Skipping - no monitored element", category: Logger.llm)
            return
        }

        // All guards passed - run the style check
        Logger.info("Auto style check: Starting analysis (\(text.count) chars)", category: Logger.llm)

        isAutoStyleCheckInProgress = true
        lastAutoStyleCheckTime = Date()
        lastAutoStyleCheckTextHash = textHash

        // Run the actual style check using Foundation Models
        runAutoStyleCheckWithFM(text: text, element: element, context: context)
    }

    /// Run auto style check using Foundation Models (Apple Intelligence)
    @available(macOS 26.0, *)
    private func runAutoStyleCheckWithFM(text: String, element _: AXUIElement, context _: ApplicationContext) {
        let fmEngine = FoundationModelsEngine()
        fmEngine.checkAvailability()

        guard fmEngine.status.isAvailable else {
            Logger.warning("Auto style check: Apple Intelligence not available - \(fmEngine.status.userMessage)", category: Logger.llm)
            isAutoStyleCheckInProgress = false
            return
        }

        let styleName = userPreferences.selectedWritingStyle
        let style = WritingStyle.allCases.first { $0.displayName == styleName } ?? .default
        let temperaturePresetName = userPreferences.styleTemperaturePreset
        let temperaturePreset = StyleTemperaturePreset(rawValue: temperaturePresetName) ?? .balanced
        let vocabulary = customVocabulary.allWords()

        // Check cache first
        let cacheKey = computeStyleCacheKey(text: text)
        if let cached = styleCache[cacheKey], text == styleAnalysisSourceText {
            // Get style sensitivity from user preferences
            let sensitivityName = userPreferences.styleSensitivity
            let sensitivity = StyleSensitivity(rawValue: sensitivityName) ?? .balanced

            // Filter using SuggestionTracker (unified loop prevention)
            // Auto style check applies impact filtering (unlike manual check)
            var filteredCached = cached.filter { suggestion in
                suggestionTracker.shouldShowStyleSuggestion(
                    originalText: suggestion.originalText,
                    confidence: suggestion.confidence,
                    impact: suggestion.impact,
                    source: "appleIntelligence",
                    isManualCheck: false, // Auto check applies stricter filtering
                    sensitivity: sensitivity
                )
            }
            filteredCached = filterStyleSuggestionsNotOverlappingGrammarErrors(filteredCached, grammarErrors: currentErrors)

            Logger.debug("Auto style check: Cache hit, \(filteredCached.count) suggestion(s)", category: Logger.llm)

            styleCacheMetadata[cacheKey] = StyleCacheMetadata(lastAccessed: Date(), style: styleName)
            currentStyleSuggestions = filteredCached
            styleAnalysisSourceText = text

            floatingIndicator.showStyleSuggestionsReady(count: filteredCached.count, styleSuggestions: filteredCached)
            isAutoStyleCheckInProgress = false
            return
        }

        // Cache miss - run analysis
        Logger.debug("Auto style check: Cache miss, running analysis", category: Logger.llm)

        // Show loading state on indicator
        floatingIndicator.setStyleLoading(true)

        // Capture generation for staleness check
        styleAnalysisGeneration &+= 1
        let capturedGeneration = styleAnalysisGeneration

        // Capture style sensitivity for filtering inside Task
        let sensitivityName = userPreferences.styleSensitivity
        let capturedSensitivity = StyleSensitivity(rawValue: sensitivityName) ?? .balanced

        // Capture readability settings
        let readabilityEnabled = userPreferences.readabilityEnabled
        let targetAudienceName = userPreferences.selectedTargetAudience
        let targetAudience = TargetAudience(fromDisplayName: targetAudienceName) ?? .general
        let readabilityAnalysis = currentReadabilityAnalysis

        Task {
            do {
                let suggestions = try await fmEngine.analyzeStyle(
                    text,
                    style: style,
                    temperaturePreset: temperaturePreset,
                    customVocabulary: vocabulary
                )

                await MainActor.run {
                    // Check if still valid (text may have changed during analysis)
                    guard capturedGeneration == self.styleAnalysisGeneration else {
                        Logger.debug("Auto style check: Stale result, discarding", category: Logger.llm)
                        self.isAutoStyleCheckInProgress = false
                        return
                    }

                    // Filter using SuggestionTracker (unified loop prevention)
                    // Auto style check applies impact filtering (unlike manual check)
                    var filtered = suggestions.filter { suggestion in
                        self.suggestionTracker.shouldShowStyleSuggestion(
                            originalText: suggestion.originalText,
                            confidence: suggestion.confidence,
                            impact: suggestion.impact,
                            source: "appleIntelligence",
                            isManualCheck: false, // Auto check applies stricter filtering
                            sensitivity: capturedSensitivity
                        )
                    }
                    filtered = self.filterStyleSuggestionsNotOverlappingGrammarErrors(filtered, grammarErrors: self.currentErrors)

                    // Update state with style suggestions
                    self.currentStyleSuggestions = filtered
                    self.styleAnalysisSourceText = text
                }

                // Generate readability simplifications for complex sentences (if enabled)
                if readabilityEnabled,
                   let analysis = readabilityAnalysis,
                   !analysis.complexSentences.isEmpty
                {
                    Logger.debug("Auto style check: Generating simplifications for \(analysis.complexSentences.count) complex sentence(s)", category: Logger.llm)

                    for sentence in analysis.complexSentences.prefix(3) {
                        do {
                            let alternatives = try await fmEngine.simplifySentence(
                                sentence.sentence,
                                targetAudience: targetAudience,
                                writingStyle: style
                            )

                            // Only store suggestion if we got a non-empty alternative
                            if let firstAlternative = alternatives.first, !firstAlternative.isEmpty {
                                // Calculate readability score for the SIMPLIFIED text, not the original
                                let simplifiedScore = Int(ReadabilityCalculator.shared.fleschReadingEaseForSentence(firstAlternative) ?? 0)
                                Logger.debug("Auto style check: Simplified text score: \(simplifiedScore) (original: \(sentence.score))", category: Logger.llm)

                                let suggestion = StyleSuggestionModel(
                                    id: "readability-\(sentence.range.location)-0",
                                    originalStart: sentence.range.location,
                                    originalEnd: sentence.range.location + sentence.range.length,
                                    originalText: sentence.sentence,
                                    suggestedText: firstAlternative,
                                    explanation: "Simplified for \(targetAudience.displayName) audience",
                                    confidence: 0.85,
                                    style: style,
                                    isReadabilitySuggestion: true,
                                    readabilityScore: simplifiedScore,
                                    targetAudience: targetAudience.displayName
                                )

                                await MainActor.run {
                                    // Remove any existing suggestion for the same original text range
                                    // This ensures only one suggestion per sentence (better UX)
                                    self.currentStyleSuggestions.removeAll { existing in
                                        existing.originalStart == suggestion.originalStart &&
                                            existing.originalEnd == suggestion.originalEnd
                                    }
                                    self.currentStyleSuggestions.append(suggestion)
                                }
                            }
                        } catch {
                            Logger.warning("Auto style check: Failed to simplify sentence - \(error.localizedDescription)", category: Logger.llm)
                        }
                    }
                }

                await MainActor.run {
                    Logger.info("Auto style check: Complete, \(self.currentStyleSuggestions.count) total suggestion(s)", category: Logger.llm)

                    // Cache combined results (style + readability)
                    self.styleCache[cacheKey] = self.currentStyleSuggestions
                    self.styleCacheMetadata[cacheKey] = StyleCacheMetadata(lastAccessed: Date(), style: styleName)

                    // Update indicator
                    self.floatingIndicator.showStyleSuggestionsReady(count: self.currentStyleSuggestions.count, styleSuggestions: self.currentStyleSuggestions)
                    self.isAutoStyleCheckInProgress = false
                }
            } catch {
                await MainActor.run {
                    Logger.error("Auto style check failed: \(error)", category: Logger.llm)
                    self.floatingIndicator.setStyleLoading(false)
                    self.isAutoStyleCheckInProgress = false
                }
            }
        }
    }

    /// Execute style analysis
    /// Note: This is now a no-op - use FoundationModelsEngine for style analysis
    func executeLLMStyleAnalysis(text _: String, cacheKey _: String, generation _: UInt64) {
        // Style analysis via Rust LLM is removed
        // Use FoundationModelsEngine for Apple Intelligence style analysis
    }

    /// Process style results and update UI
    func handleStyleResults(
        _ result: StyleAnalysisResultModel,
        text: String,
        cacheKey: String,
        generation: UInt64,
        styleName: String,
        confidenceThreshold: Float
    ) {
        guard generation == styleAnalysisGeneration else {
            Logger.debug("AnalysisCoordinator: Discarding stale LLM results (gen=\(generation))", category: Logger.llm)
            return
        }

        guard !result.isError else {
            currentStyleSuggestions = []
            Logger.warning("AnalysisCoordinator: Style analysis error: \(result.error ?? "unknown")", category: Logger.analysis)
            return
        }

        let filteredSuggestions = result.suggestions.filter { $0.confidence >= confidenceThreshold }
        currentStyleSuggestions = filteredSuggestions
        styleAnalysisSourceText = text

        // Cache results
        styleCache[cacheKey] = filteredSuggestions
        styleCacheMetadata[cacheKey] = StyleCacheMetadata(lastAccessed: Date(), style: styleName)
        evictStyleCacheIfNeeded()

        Logger.info("AnalysisCoordinator: \(filteredSuggestions.count) style suggestion(s) above threshold (gen=\(generation))", category: Logger.llm)

        // Update floating indicator
        if !filteredSuggestions.isEmpty, let element = textMonitor.monitoredElement {
            floatingIndicator.update(
                errors: currentErrors,
                styleSuggestions: filteredSuggestions,
                readabilityResult: currentReadabilityResult,
                readabilityAnalysis: currentReadabilityAnalysis,
                element: element,
                context: monitoredContext,
                sourceText: lastAnalyzedText
            )
        }
    }
}
