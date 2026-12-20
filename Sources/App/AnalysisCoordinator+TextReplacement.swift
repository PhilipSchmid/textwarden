//
//  AnalysisCoordinator+TextReplacement.swift
//  TextWarden
//
//  Text replacement functionality extracted from AnalysisCoordinator
//  Handles applying grammar suggestions to text via accessibility APIs or keyboard simulation
//

import AppKit
@preconcurrency import ApplicationServices
import Foundation

// MARK: - Selection Result Type

/// Result of text selection for replacement
/// Used to differentiate between different failure modes so callers can handle appropriately
enum SelectionResult {
    /// Selection succeeded - safe to proceed with paste
    case success

    /// Selection failed due to root-only element (text with mentions/links)
    /// Caller should offer copy-to-clipboard as fallback
    case failedRootOnlyUnreliable

    /// Selection failed for other reasons (element not found, AX error, etc.)
    case failed
}

private struct PasteSelectionTarget {
    let element: AXUIElement
    let focusedElement: AXUIElement
    let source: String
    let range: NSRange
}

private struct MailTypingTarget {
    let focusedElement: AXUIElement
    let source: String
    let selection: MailContentParser.SelectionSnapshot
}

// MARK: - Text Replacement

extension AnalysisCoordinator {
    /// Remove error from tracking and update UI immediately
    /// Called after successfully applying a suggestion to remove underlines
    /// Also adjusts positions of remaining errors to account for text length change
    /// - Parameters:
    ///   - error: The error that was fixed
    ///   - suggestion: The replacement text that was applied
    ///   - lengthDelta: The change in text length (suggestion.count - errorLength)
    func removeErrorAndUpdateUI(_ error: GrammarErrorModel, suggestion: String, lengthDelta: Int = 0) {
        Logger.debug("removeErrorAndUpdateUI: Removing error at \(error.start)-\(error.end), lengthDelta: \(lengthDelta)", category: Logger.analysis)

        // Capture the canonical source before removing the error. Mail can deliver its AX value
        // change while keyboard replacement is still completing, so currentSegment may already
        // contain the corrected text by the time this method runs.
        let analyzedSourceText = currentErrors.lazy.compactMap { trackedError -> String? in
            let isExactPositionMatch = trackedError.start == error.start && trackedError.end == error.end
            let isContentMatch = trackedError.message == error.message
                && trackedError.lintId == error.lintId
                && trackedError.category == error.category
                && (trackedError.end - trackedError.start) == (error.end - error.start)
            guard isExactPositionMatch || isContentMatch else { return nil }
            return self.currentErrorSourceStore.sourceText(for: trackedError, among: self.currentErrors)
        }.first

        // Remove the error from currentErrors
        // Primary match on position, fallback on message+lintId+category for exact same error
        let beforeCount = currentErrors.count
        currentErrors.removeAll { err in
            // Exact position match
            if err.start == error.start, err.end == error.end {
                Logger.debug("removeErrorAndUpdateUI: MATCH by position \(err.start)-\(err.end)", category: Logger.analysis)
                return true
            }
            // Exact content match (same error type at same position range length)
            // This handles cases where the error was identified by content rather than position
            if err.message == error.message,
               err.lintId == error.lintId,
               err.category == error.category,
               (err.end - err.start) == (error.end - error.start)
            {
                Logger.debug("removeErrorAndUpdateUI: MATCH by content (err at \(err.start)-\(err.end), target at \(error.start)-\(error.end))", category: Logger.analysis)
                return true
            }
            return false
        }
        let removedCount = beforeCount - currentErrors.count
        if removedCount == 0 {
            Logger.warning("removeErrorAndUpdateUI: No match at \(error.start)-\(error.end) (lintId: \(error.lintId), category: \(error.category))", category: Logger.analysis)
        } else {
            Logger.debug("removeErrorAndUpdateUI: Removed \(removedCount) error(s), \(currentErrors.count) remaining", category: Logger.analysis)
        }

        // Update currentSegment with the new text content
        // This is CRITICAL: the underline positions are calculated from currentSegment.content
        // If we don't update it, subsequent errors will have incorrect underline positions
        if let segment = currentSegment {
            switch ReplacementTextMatcher.reconcileSegment(
                currentText: segment.content,
                analyzedText: analyzedSourceText,
                replacing: error.start ..< error.end,
                with: suggestion
            ) {
            case let .updated(newContent):
                currentSegment = segment.with(content: newContent)
                Logger.debug("removeErrorAndUpdateUI: Updated currentSegment content (new length: \(newContent.count))", category: Logger.analysis)

            case .sourceChanged:
                Logger.debug("removeErrorAndUpdateUI: currentSegment already changed - skipping duplicate mutation", category: Logger.analysis)

            case .invalidRange:
                Logger.warning("removeErrorAndUpdateUI: Invalid cached range after successful replacement (error: \(error.start)-\(error.end), scalar count: \(segment.content.unicodeScalars.count)); continuing UI cleanup", category: Logger.analysis)
            }
        }

        if let analyzedSourceText, let updatedSource = currentSegment?.content {
            currentErrorSourceStore.advanceUnchangedErrors(
                currentErrors,
                replacing: error.start ..< error.end,
                in: analyzedSourceText,
                with: suggestion,
                matching: updatedSource
            )
        }

        // Adjust positions of remaining errors that come after the fixed error
        if lengthDelta != 0 {
            Logger.debug("removeErrorAndUpdateUI: Adjusting \(currentErrors.count) remaining errors by delta \(lengthDelta) (errors after position \(error.end))", category: Logger.analysis)
            for (i, err) in currentErrors.enumerated() {
                let willAdjust = err.start >= error.end
                Logger.debug("  [\(i)] \(err.start)-\(err.end) willAdjust=\(willAdjust) (start \(err.start) >= end \(error.end)?)", category: Logger.analysis)
            }
            currentErrors = currentErrors.map { err in
                if err.start >= error.end {
                    let adjusted = GrammarErrorModel(
                        start: err.start + lengthDelta,
                        end: err.end + lengthDelta,
                        message: err.message,
                        severity: err.severity,
                        category: err.category,
                        lintId: err.lintId,
                        ruleName: err.ruleName,
                        suggestions: err.suggestions
                    )
                    Logger.debug("  Adjusted: \(err.start)-\(err.end) -> \(adjusted.start)-\(adjusted.end)", category: Logger.analysis)
                    return adjusted
                }
                return err
            }

            // Also adjust readability analysis sentence positions
            // This prevents readability underlines from shifting after replacement
            if let analysis = currentReadabilityAnalysis {
                let adjustedSentences = analysis.sentenceResults.map { sentence -> SentenceReadabilityResult in
                    // Only adjust sentences that start after or at the replacement point
                    if sentence.range.location >= error.end {
                        let adjustedRange = NSRange(
                            location: sentence.range.location + lengthDelta,
                            length: sentence.range.length
                        )
                        return SentenceReadabilityResult(
                            sentence: sentence.sentence,
                            range: adjustedRange,
                            score: sentence.score,
                            wordCount: sentence.wordCount,
                            isComplex: sentence.isComplex,
                            targetAudience: sentence.targetAudience
                        )
                    }
                    // If replacement happened within this sentence, adjust the length
                    else if sentence.range.location < error.end,
                            sentence.range.location + sentence.range.length > error.start
                    {
                        let adjustedRange = NSRange(
                            location: sentence.range.location,
                            length: sentence.range.length + lengthDelta
                        )
                        return SentenceReadabilityResult(
                            sentence: sentence.sentence,
                            range: adjustedRange,
                            score: sentence.score,
                            wordCount: sentence.wordCount,
                            isComplex: sentence.isComplex,
                            targetAudience: sentence.targetAudience
                        )
                    }
                    return sentence
                }
                currentReadabilityAnalysis = TextReadabilityAnalysis(
                    overallResult: analysis.overallResult,
                    sentenceResults: adjustedSentences,
                    targetAudience: analysis.targetAudience
                )
                Logger.debug("removeErrorAndUpdateUI: Adjusted \(adjustedSentences.count) readability sentence positions", category: Logger.analysis)
            }

            // Also adjust style suggestion positions
            // This prevents style suggestions from selecting wrong text after grammar fixes
            if !currentStyleSuggestions.isEmpty {
                let beforeCount = currentStyleSuggestions.count
                Logger.debug("removeErrorAndUpdateUI: Adjusting \(beforeCount) style suggestions for grammar fix at \(error.start)-\(error.end), delta=\(lengthDelta)", category: Logger.analysis)
                currentStyleSuggestions = currentStyleSuggestions.compactMap { suggestion -> StyleSuggestionModel? in
                    // If suggestion starts after the replacement point, adjust its position
                    if suggestion.originalStart >= error.end {
                        let newStart = suggestion.originalStart + lengthDelta
                        let newEnd = suggestion.originalEnd + lengthDelta
                        Logger.debug("removeErrorAndUpdateUI: Style the passage adjusted from \(suggestion.originalStart)-\(suggestion.originalEnd) to \(newStart)-\(newEnd)", category: Logger.analysis)
                        return StyleSuggestionModel(
                            id: suggestion.id,
                            originalStart: suggestion.originalStart + lengthDelta,
                            originalEnd: suggestion.originalEnd + lengthDelta,
                            originalText: suggestion.originalText,
                            suggestedText: suggestion.suggestedText,
                            explanation: suggestion.explanation,
                            confidence: suggestion.confidence,
                            style: suggestion.style,
                            diff: suggestion.diff,
                            isReadabilitySuggestion: suggestion.isReadabilitySuggestion,
                            readabilityScore: suggestion.readabilityScore,
                            targetAudience: suggestion.targetAudience
                        )
                    }
                    // If replacement happened within this suggestion's span, invalidate it
                    // (the text it refers to has changed)
                    else if suggestion.originalStart < error.end,
                            suggestion.originalEnd > error.start
                    {
                        Logger.debug("removeErrorAndUpdateUI: Invalidating style suggestion at \(suggestion.originalStart)-\(suggestion.originalEnd) (overlaps with replacement)", category: Logger.analysis)
                        return nil
                    }
                    return suggestion
                }
                Logger.debug("removeErrorAndUpdateUI: Adjusted style suggestions (\(beforeCount) -> \(currentStyleSuggestions.count))", category: Logger.analysis)

                // CRITICAL: After adjusting, validate that remaining suggestions' originalText
                // still exists in the document. A grammar fix might change text that's part
                // of a style suggestion's span (e.g., fixing "brwon" in "The quick brwon fox")
                if let element = textMonitor.monitoredElement {
                    var textRef: CFTypeRef?
                    if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &textRef) == .success,
                       let currentText = textRef as? String
                    {
                        let beforeValidation = currentStyleSuggestions.count
                        currentStyleSuggestions.removeAll { suggestion in
                            let textExists = currentText.contains(suggestion.originalText)
                            if !textExists {
                                Logger.debug("removeErrorAndUpdateUI: Invalidating style suggestion - originalText the passage no longer in document", category: Logger.analysis)
                            }
                            return !textExists
                        }
                        let removedByValidation = beforeValidation - currentStyleSuggestions.count
                        if removedByValidation > 0 {
                            Logger.debug("removeErrorAndUpdateUI: Removed \(removedByValidation) stale style suggestions after grammar fix", category: Logger.analysis)
                            // Update popover immediately so it doesn't show stale suggestions
                            suggestionPopover.allStyleSuggestions = currentStyleSuggestions
                        }
                    }
                }
            }
        }

        // Don't hide the popover here - let it manage its own visibility
        // The popover automatically advances to the next error or hides itself

        // Reset typing detector so underlines show immediately after replacement
        // (replacement triggers text changes which set isCurrentlyTyping=true)
        TypingDetector.shared.reset()

        // Update lastAnalyzedText BEFORE applyFilters
        // CRITICAL: applyFilters -> showErrorUnderlines -> showErrorUnderlinesInternal uses lastAnalyzedText
        // for readability underlines. If we update it after applyFilters, the positions in
        // currentReadabilityAnalysis (already adjusted by lengthDelta) won't match the old text,
        // causing bounds calculation to fail and readability underlines to disappear.
        if !lastAnalyzedText.isEmpty,
           let startIndex = TextIndexConverter.scalarIndexToStringIndex(error.start, in: lastAnalyzedText),
           let endIndex = TextIndexConverter.scalarIndexToStringIndex(error.end, in: lastAnalyzedText),
           startIndex <= endIndex
        {
            var updatedText = lastAnalyzedText
            updatedText.replaceSubrange(startIndex ..< endIndex, with: suggestion)
            lastAnalyzedText = updatedText
            Logger.debug("removeErrorAndUpdateUI: Updated lastAnalyzedText to reflect replacement", category: Logger.analysis)
        }

        // CRITICAL: Update the floating indicator IMMEDIATELY before applyFilters
        // For web-based apps, showErrorUnderlines delays the internal update to let DOM stabilize.
        // But the indicator count should update right away so the capsule shows correct state.
        // This prevents race conditions where user clicks capsule during the delay and gets stale errors.
        if let element = textMonitor.monitoredElement, let context = monitoredContext {
            floatingIndicator.update(
                errors: currentErrors,
                styleSuggestions: currentStyleSuggestions,
                readabilityResult: currentReadabilityResult,
                readabilityAnalysis: currentReadabilityAnalysis,
                element: element,
                context: context,
                sourceText: currentSegment?.content ?? lastAnalyzedText
            )
            Logger.debug("removeErrorAndUpdateUI: Immediately updated floating indicator with \(currentErrors.count) errors", category: Logger.analysis)
        }

        // Update the overlay and indicator (may be delayed for web apps)
        // Pass isFromReplacementUI: true so this call isn't skipped during replacement mode
        let sourceText = currentSegment?.content ?? ""
        applyFilters(to: currentErrors, sourceText: sourceText, element: textMonitor.monitoredElement, isFromReplacementUI: true)

        // Sync popover's errors with our updated currentErrors
        // The popover and coordinator adjust positions independently during replacement,
        // which can cause them to get out of sync. This ensures they match.
        suggestionPopover.syncErrorsAfterReplacement(currentErrors)

        // Now re-sync the highlight with the (now correct) popover error
        if let currentPopoverError = suggestionPopover.currentError {
            Logger.debug("removeErrorAndUpdateUI: Setting highlight for error at \(currentPopoverError.start)-\(currentPopoverError.end)", category: Logger.analysis)
            errorOverlay.setLockedHighlight(for: currentPopoverError)
        } else {
            Logger.debug("removeErrorAndUpdateUI: No current popover error to highlight", category: Logger.analysis)
        }

        Logger.debug("removeErrorAndUpdateUI: UI updated, remaining errors: \(currentErrors.count)", category: Logger.analysis)
    }

    // MARK: - New Coordinator-Based Replacement

    /// Apply text replacement using the new TextReplacementCoordinator.
    /// This is the simplified, declarative approach based on app configuration.
    /// Currently used alongside the legacy method for incremental migration.
    @MainActor
    func applyReplacementViaCoordinator(for error: GrammarErrorModel, with suggestion: String) async -> Bool {
        Logger.debug("applyReplacementViaCoordinator called - error range: \(error.start)-\(error.end)", category: Logger.analysis)

        guard let element = textMonitor.monitoredElement else {
            Logger.debug("No monitored element for text replacement", category: Logger.analysis)
            return false
        }

        guard let context = monitoredContext else {
            Logger.debug("No monitored context for text replacement", category: Logger.analysis)
            return false
        }

        // Get current text from element
        var textRef: CFTypeRef?
        let textResult = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &textRef)
        guard textResult == .success, let currentText = textRef as? String else {
            Logger.debug("Could not get current text for replacement", category: Logger.analysis)
            return false
        }

        // Get app configuration
        let appConfig = appRegistry.configuration(for: context.bundleIdentifier)

        // Set replacement flag
        lastReplacementTime = Date()
        isApplyingReplacement = true
        defer { isApplyingReplacement = false }

        // Execute replacement via coordinator
        let result = await textReplacementCoordinator.replace(
            error: error,
            suggestion: suggestion,
            element: element,
            currentText: currentText,
            appConfig: appConfig
        )

        // Handle result
        switch result {
        case .success, .unverified:
            // Record statistics
            statistics.recordSuggestionApplied(category: error.category)

            // Calculate length delta for position adjustment
            let lengthDelta = TextReplacementCoordinator.lengthDelta(for: error, suggestion: suggestion)

            // Update UI and adjust positions
            removeErrorAndUpdateUI(error, suggestion: suggestion, lengthDelta: lengthDelta)

            // Invalidate cache
            invalidateCacheAfterReplacement(at: error.start ..< error.end)

            return true

        case let .failed(error):
            Logger.warning("Replacement via coordinator failed: \(error)", category: Logger.analysis)
            return false
        }
    }

    // MARK: - Legacy Replacement Methods (to be removed after migration)

    /// Apply text replacement for error (async version)
    @MainActor
    func applyTextReplacementAsync(for error: GrammarErrorModel, with suggestion: String) async {
        Logger.debug("applyTextReplacementAsync called - error range: \(error.start)-\(error.end)", category: Logger.analysis)

        guard let element = textMonitor.monitoredElement else {
            Logger.debug("No monitored element for text replacement", category: Logger.analysis)
            return
        }

        guard let analyzedText = currentErrorSourceStore.sourceText(for: error, among: currentErrors) else {
            Logger.warning("Replacement error is no longer part of the current analysis, aborting", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
            triggerImmediateReanalysis()
            return
        }

        Logger.debug("Have monitored element, context: \(monitoredContext?.applicationName ?? "nil")", category: Logger.analysis)

        lastReplacementTime = Date()
        isApplyingReplacement = true
        defer { isApplyingReplacement = false }

        // Apple Mail: use WebKit-specific AXReplaceRangeWithText API
        // Check this BEFORE keyboard replacement since Mail has both quirks
        if let context = monitoredContext {
            let appBehavior = AppBehaviorRegistry.shared.behavior(for: context.bundleIdentifier)
            if appBehavior.knownQuirks.contains(.usesMailReplaceRangeAPI) {
                Logger.debug("Detected Mail-style app - using WebKit-specific text replacement", category: Logger.analysis)
                guard let parser = contentParserFactory.parser(for: context.bundleIdentifier) as? MailContentParser,
                      let currentText = parser.extractText(from: element)
                else {
                    Logger.warning("Mail replacement: Could not read current text for validation, aborting", category: Logger.analysis)
                    SuggestionPopover.shared.showStatusMessage("Text unavailable - re-analyzing...")
                    triggerImmediateReanalysis()
                    return
                }

                let resolvedRange: Range<Int>
                switch ReplacementTextMatcher.resolveRange(in: currentText, analyzedText: analyzedText, for: error) {
                case let .matched(range):
                    resolvedRange = range
                case let .ambiguous(matches):
                    Logger.warning("Mail replacement: Position drift is ambiguous near \(error.start) (\(matches.count) matches), aborting", category: Logger.analysis)
                    SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
                    triggerImmediateReanalysis()
                    return
                case .notFound, .unavailable:
                    Logger.warning("Mail replacement: Could not verify the analyzed text near \(error.start), aborting", category: Logger.analysis)
                    SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
                    triggerImmediateReanalysis()
                    return
                }

                guard let utf16Range = TextIndexConverter.scalarRangeToUTF16CFRange(
                    start: resolvedRange.lowerBound,
                    end: resolvedRange.upperBound,
                    in: currentText
                ) else {
                    Logger.warning("Mail replacement: Could not convert the validated range to UTF-16, aborting", category: Logger.analysis)
                    SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
                    triggerImmediateReanalysis()
                    return
                }

                await applyMailTextReplacementAsync(
                    for: error,
                    with: suggestion,
                    element: element,
                    resolvedRange: resolvedRange,
                    utf16Range: utf16Range
                )
                return
            }
        }

        // Use keyboard automation directly for known Electron apps
        if let context = monitoredContext, context.requiresKeyboardReplacement {
            Logger.debug("Detected Electron app (\(context.applicationName)) - using keyboard automation directly", category: Logger.analysis)
            await applyTextReplacementViaKeyboardAsync(for: error, with: suggestion, element: element)
            return
        }

        // Check if app config requires browser-style replacement (e.g., Pages, Word)
        // Some native apps report AX API success but don't actually change the text
        if let context = monitoredContext {
            let appConfig = appRegistry.configuration(for: context.bundleIdentifier)
            if appConfig.features.textReplacementMethod == .browserStyle {
                Logger.debug("App config requires browser-style replacement for \(context.applicationName)", category: Logger.analysis)
                await applyTextReplacementViaKeyboardAsync(for: error, with: suggestion, element: element)
                return
            }
        }

        // For native macOS apps, try AX API first (it's faster and preserves formatting)
        var textRef: CFTypeRef?
        let textResult = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &textRef)
        guard textResult == .success, let currentText = textRef as? String else {
            Logger.warning("Could not read current text to validate replacement, aborting", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text unavailable - re-analyzing...")
            triggerImmediateReanalysis()
            return
        }

        // Track potentially corrected positions
        var correctedStart = error.start
        var correctedEnd = error.end

        // CRITICAL: Validate error positions against current text before proceeding
        // If positions are stale (e.g., text changed since analysis), abort to prevent wrong replacements
        let scalarCount = currentText.unicodeScalars.count
        if error.end > scalarCount {
            Logger.warning("Stale error positions detected: error range \(error.start)-\(error.end) exceeds current text length \(scalarCount)", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text has changed - re-analyzing...")

            // Trigger immediate re-analysis to restore overlays with updated errors
            // Without this, overlays remain hidden after a failed replacement attempt
            triggerImmediateReanalysis()
            return
        }

        switch ReplacementTextMatcher.resolveRange(in: currentText, analyzedText: analyzedText, for: error) {
        case let .matched(range):
            correctedStart = range.lowerBound
            correctedEnd = range.upperBound
            if range != error.start ..< error.end {
                Logger.info("Position drift corrected: \(error.start)-\(error.end) -> \(range.lowerBound)-\(range.upperBound)", category: Logger.analysis)
            }

        case let .ambiguous(matches):
            Logger.warning("Position drift is ambiguous near \(error.start) (\(matches.count) matches), aborting replacement", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
            triggerImmediateReanalysis()
            return

        case .notFound:
            Logger.warning("Could not verify the expected text near position \(error.start), aborting replacement", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Position mismatch - re-analyzing...")
            triggerImmediateReanalysis()
            return

        case .unavailable:
            Logger.warning("Could not validate the analyzed text at position \(error.start), aborting replacement", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
            triggerImmediateReanalysis()
            return
        }

        // Use corrected positions for the actual replacement (handles position drift)
        let utf16Location: Int
        let utf16Length: Int
        guard let utf16Range = TextIndexConverter.scalarRangeToUTF16CFRange(
            start: correctedStart,
            end: correctedEnd,
            in: currentText
        ) else {
            Logger.warning("Could not convert replacement range to UTF-16, aborting replacement", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
            triggerImmediateReanalysis()
            return
        }
        utf16Location = utf16Range.location
        utf16Length = utf16Range.length

        var errorRange = CFRange(location: utf16Location, length: utf16Length)
        guard let rangeValue = AXValueCreate(.cfRange, &errorRange) else {
            Logger.debug("AXValueCreate failed, using keyboard fallback", category: Logger.analysis)
            await applyTextReplacementViaKeyboardAsync(for: error, with: suggestion, element: element)
            return
        }

        let selectError = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, rangeValue)
        if selectError != .success {
            Logger.debug("AX API selection failed (\(selectError.rawValue)), using keyboard fallback", category: Logger.analysis)
            await applyTextReplacementViaKeyboardAsync(for: error, with: suggestion, element: element)
            return
        }

        let replaceError = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, suggestion as CFTypeRef)
        if replaceError == .success {
            statistics.recordSuggestionApplied(category: error.category)
            invalidateCacheAfterReplacement(at: correctedStart ..< correctedEnd)

            var newPosition = CFRange(location: correctedStart + suggestion.count, length: 0)
            if let newRangeValue = AXValueCreate(.cfRange, &newPosition) {
                _ = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, newRangeValue)
            }

            // Use original error positions for lengthDelta since removeErrorAndUpdateUI expects the error's stored positions
            let lengthDelta = suggestion.count - (error.end - error.start)
            removeErrorAndUpdateUI(error, suggestion: suggestion, lengthDelta: lengthDelta)
        } else {
            Logger.debug("AX API replacement failed (\(replaceError.rawValue)), trying keyboard fallback", category: Logger.analysis)
            await applyTextReplacementViaKeyboardAsync(for: error, with: suggestion, element: element)
        }
    }

    /// Apply text replacement for a style suggestion
    /// Similar to applyTextReplacement but uses StyleSuggestionModel's positions and suggested text
    func applyStyleTextReplacement(for suggestion: StyleSuggestionModel) {
        guard let element = textMonitor.monitoredElement else {
            Logger.debug("Style replacement: No monitored element", category: Logger.analysis)
            return
        }

        // Set replacement flag to prevent text change handler from clearing style suggestions
        lastReplacementTime = Date()
        isApplyingReplacement = true
        defer { isApplyingReplacement = false }

        // Notify unified SuggestionTracker that this suggestion was accepted
        // This tracks the accepted text to prevent re-suggestion and suppresses
        // auto style analysis until the user makes a genuine edit
        suggestionTracker.markSuggestionAccepted(
            originalText: suggestion.originalText,
            newText: suggestion.suggestedText,
            isReadability: suggestion.isReadabilitySuggestion
        )

        // Check app behavior for replacement strategy
        let appBehavior: AppBehavior? = monitoredContext.map { AppBehaviorRegistry.shared.behavior(for: $0.bundleIdentifier) }
        let usesWebKitTextAPI = appBehavior?.knownQuirks.contains(.usesMailReplaceRangeAPI) ?? false

        // Use keyboard automation for Electron apps (but not WebKit-based apps like Mail)
        if let context = monitoredContext, context.requiresKeyboardReplacement, !usesWebKitTextAPI {
            Logger.debug("Detected Electron app (\(context.applicationName)) - using keyboard automation for style replacement", category: Logger.analysis)
            applyStyleReplacementViaKeyboard(for: suggestion, element: element)
            return
        }

        // Get current text - method depends on app quirks
        // Mail needs exact WebKit text; other apps expose AXValue.
        var currentText: String?

        if usesWebKitTextAPI {
            currentText = MailContentParser.exactText(from: element)
        } else {
            // Standard apps: use kAXValueAttribute
            var currentTextRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &currentTextRef) == .success,
               let text = currentTextRef as? String
            {
                currentText = text
            }
        }

        guard let currentText else {
            Logger.debug("Could not get current text for style replacement, using keyboard fallback", category: Logger.analysis)
            applyStyleReplacementViaKeyboard(for: suggestion, element: element)
            return
        }

        // Find the actual position of the original text in the current content
        guard let range = currentText.range(of: suggestion.originalText) else {
            Logger.debug("Style replacement: original text not found in current content - text has changed, triggering re-analysis", category: Logger.analysis)
            removeSuggestionFromTracking(suggestion)

            // Text has changed - trigger re-analysis to restore overlays with updated errors
            // Without this, overlays remain hidden after a failed replacement attempt
            schedulePostStyleReplacementAnalysis()
            return
        }

        // CRITICAL: Handle punctuation consistency to avoid double-punctuation issues
        // If original text doesn't end with punctuation but suggested text does,
        // check if there's trailing punctuation in the current text that should be included
        var adjustedRange = range
        let sentenceEndingPunctuation = CharacterSet(charactersIn: ".!?")

        if let originalLastChar = suggestion.originalText.last,
           let suggestedLastChar = suggestion.suggestedText.last,
           !originalLastChar.unicodeScalars.allSatisfy({ sentenceEndingPunctuation.contains($0) }),
           suggestedLastChar.unicodeScalars.allSatisfy({ sentenceEndingPunctuation.contains($0) })
        {
            // Original doesn't end with punctuation, but suggestion does
            // Check if there's punctuation immediately after the match
            if adjustedRange.upperBound < currentText.endIndex {
                let nextChar = currentText[adjustedRange.upperBound]
                if nextChar.unicodeScalars.allSatisfy({ sentenceEndingPunctuation.contains($0) }) {
                    // Include the trailing punctuation in the replacement range
                    let newUpperBound = currentText.index(after: adjustedRange.upperBound)
                    adjustedRange = adjustedRange.lowerBound ..< newUpperBound
                    Logger.debug("Style replacement: Extended range to include trailing '\(nextChar)' to prevent double punctuation", category: Logger.analysis)
                }
            }
        }

        // Convert Swift range to character indices for AX API
        let startIndex = currentText.distance(from: currentText.startIndex, to: adjustedRange.lowerBound)
        let length = currentText.distance(from: adjustedRange.lowerBound, to: adjustedRange.upperBound)

        Logger.trace("Style replacement at position \(startIndex)-\(startIndex + length)", category: Logger.analysis)

        // WebKit apps need async replacement with keyboard typing
        if usesWebKitTextAPI {
            Task { @MainActor in
                await applyWebKitStyleReplacementAsync(
                    for: suggestion,
                    element: element,
                    currentText: currentText,
                    adjustedRange: adjustedRange,
                    startIndex: startIndex,
                    length: length
                )
            }
            return
        }

        // Standard AX API replacement for native apps
        // Step 1: Save current selection
        var originalSelection: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &originalSelection
        )

        // Step 2: Set selection to the found text range
        var suggestionRange = CFRange(location: startIndex, length: length)
        guard let rangeValue = AXValueCreate(.cfRange, &suggestionRange) else {
            Logger.debug("AXValueCreate failed for style replacement, using keyboard fallback", category: Logger.analysis)
            applyStyleReplacementViaKeyboard(for: suggestion, element: element)
            return
        }

        let selectError = AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            rangeValue
        )

        if selectError != .success {
            Logger.debug("AX API selection failed for style replacement (\(selectError.rawValue)), using keyboard fallback", category: Logger.analysis)
            applyStyleReplacementViaKeyboard(for: suggestion, element: element)
            return
        }

        // Step 3: Replace selected text with suggested text
        let replaceError = AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            suggestion.suggestedText as CFTypeRef
        )

        if replaceError == .success {
            Logger.debug("Style replacement successful via AX API", category: Logger.analysis)

            // Clear manual style check flag to allow indicator updates
            isManualStyleCheckActive = false

            // Clear grammar errors - their positions are now invalid after text replacement
            // They'll be recalculated on the next text change event
            currentErrors.removeAll()
            positionResolver.clearCache()

            // Adjust readability analysis positions (preserves analysis, just shifts positions for OTHER sentences)
            let replacementEnd = startIndex + length
            let lengthDelta = suggestion.suggestedText.count - length
            adjustReadabilityPositionsAfterReplacement(
                replacementStart: startIndex,
                replacementEnd: replacementEnd,
                lengthDelta: lengthDelta
            )

            // CRITICAL: Remove the applied suggestion from tracking BEFORE redrawing underlines.
            // This ensures the replaced sentence is removed from currentReadabilityAnalysis
            // before we redraw. The position-based overlap check can fail due to coordinate
            // system mismatches, so we also remove by text matching which is always reliable.
            removeSuggestionFromTracking(suggestion)

            // Redraw underlines at adjusted positions (grammar is empty, readability is updated)
            redrawUnderlinesAfterStyleReplacement(element: element)

            // Invalidate style cache since text changed
            styleCache.removeAll()
            styleCacheMetadata.removeAll()

            // Update styleAnalysisSourceText to reflect the new text after replacement
            // This prevents remaining style suggestions from being cleared on next text change
            let newText = currentText.replacingCharacters(
                in: range,
                with: suggestion.suggestedText
            )
            styleAnalysisSourceText = newText

            // Move cursor after replacement
            var newPosition = CFRange(location: startIndex + suggestion.suggestedText.count, length: 0)
            if let newRangeValue = AXValueCreate(.cfRange, &newPosition) {
                _ = AXUIElementSetAttributeValue(
                    element,
                    kAXSelectedTextRangeAttribute as CFString,
                    newRangeValue
                )
            }

            // Schedule re-analysis after grace period to restore grammar underlines
            schedulePostStyleReplacementAnalysis()
        } else {
            Logger.debug("AX API replacement failed for style (\(replaceError.rawValue)), trying keyboard fallback", category: Logger.analysis)
            applyStyleReplacementViaKeyboard(for: suggestion, element: element)
        }
    }

    /// Apply style replacement via keyboard simulation (for Electron apps and fallback)
    func applyStyleReplacementViaKeyboard(for suggestion: StyleSuggestionModel, element: AXUIElement) {
        guard let context = monitoredContext else {
            Logger.debug("No context available for style keyboard replacement", category: Logger.analysis)
            return
        }

        Logger.debug("Using keyboard simulation for style replacement (app: \(context.applicationName))", category: Logger.analysis)

        // For browsers and apps requiring browser-style replacement, use the browser-specific approach
        // These apps require child element traversal for proper text selection
        let appBehavior = AppBehaviorRegistry.shared.behavior(for: context.bundleIdentifier)
        if context.isBrowser || appBehavior.knownQuirks.contains(.requiresBrowserStyleReplacement) {
            applyStyleBrowserReplacement(for: suggestion, element: element, context: context)
            return
        }

        // Get current text and find the ACTUAL position of the original text
        // The positions from Rust are byte offsets which don't match macOS character indices
        var currentTextRef: CFTypeRef?
        let textResult = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &currentTextRef)

        guard textResult == .success,
              let currentText = currentTextRef as? String
        else {
            Logger.debug("Could not get current text for style keyboard replacement", category: Logger.analysis)
            return
        }

        // Find the actual position of the original text in the current content
        guard let range = currentText.range(of: suggestion.originalText) else {
            Logger.debug("Could not find original text in current content for keyboard replacement", category: Logger.analysis)
            removeSuggestionFromTracking(suggestion)
            return
        }

        // CRITICAL: Handle punctuation consistency to avoid double-punctuation issues
        var adjustedRange = range
        let sentenceEndingPunctuation = CharacterSet(charactersIn: ".!?")

        if let originalLastChar = suggestion.originalText.last,
           let suggestedLastChar = suggestion.suggestedText.last,
           !originalLastChar.unicodeScalars.allSatisfy({ sentenceEndingPunctuation.contains($0) }),
           suggestedLastChar.unicodeScalars.allSatisfy({ sentenceEndingPunctuation.contains($0) })
        {
            // Original doesn't end with punctuation, but suggestion does
            // Check if there's punctuation immediately after the match
            if adjustedRange.upperBound < currentText.endIndex {
                let nextChar = currentText[adjustedRange.upperBound]
                if nextChar.unicodeScalars.allSatisfy({ sentenceEndingPunctuation.contains($0) }) {
                    // Include the trailing punctuation in the replacement range
                    let newUpperBound = currentText.index(after: adjustedRange.upperBound)
                    adjustedRange = adjustedRange.lowerBound ..< newUpperBound
                    Logger.debug("Style keyboard replacement: Extended range to include trailing '\(nextChar)'", category: Logger.analysis)
                }
            }
        }

        // Convert Swift range to character indices for AX API
        let startIndex = currentText.distance(from: currentText.startIndex, to: adjustedRange.lowerBound)
        let length = currentText.distance(from: adjustedRange.lowerBound, to: adjustedRange.upperBound)

        // Standard keyboard approach: select range, paste replacement
        // Step 1: Try to select the range using AX API
        var suggestionRange = CFRange(location: startIndex, length: length)
        guard let rangeValue = AXValueCreate(.cfRange, &suggestionRange) else {
            Logger.debug("AXValueCreate failed for style keyboard replacement", category: Logger.analysis)
            return
        }

        let selectResult = AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            rangeValue
        )

        if selectResult != .success {
            Logger.debug("Could not select text range for style replacement (error: \(selectResult.rawValue))", category: Logger.analysis)
            return
        }
        guard let pasteTarget = makePasteSelectionTarget(
            element: element,
            source: currentText,
            range: NSRange(location: startIndex, length: length),
            context: context
        ) else {
            suggestionPopover.showCopyFallback(textToCopy: suggestion.suggestedText)
            return
        }

        // Step 2: Copy suggestion to clipboard
        let pasteboard = NSPasteboard.general
        let originalString = pasteboard.string(forType: .string)

        pasteboard.clearContents()
        pasteboard.setString(suggestion.suggestedText, forType: .string)

        // Capture position info for readability adjustment
        let replacementEnd = startIndex + length
        let lengthDelta = suggestion.suggestedText.count - length

        // Step 3: Simulate paste
        let delay = context.keyboardOperationDelay
        let expectedText = suggestion.suggestedText // Capture for verification
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            // CRITICAL: Verify clipboard still contains our text before pasting
            // This guards against race conditions where another process modifies clipboard
            let currentClipboard = pasteboard.string(forType: .string)
            guard currentClipboard == expectedText,
                  self.matchesStylePasteTarget(element, selection: pasteTarget, context: context)
            else {
                Logger.error("Style replacement ABORTED: Clipboard or target changed", category: Logger.analysis)
                // Restore original clipboard since we're not pasting
                if let original = originalString {
                    pasteboard.clearContents()
                    pasteboard.setString(original, forType: .string)
                }
                return
            }

            self.pressKey(key: VirtualKeyCode.v, flags: .maskCommand, targetPID: context.processID)

            // Restore original clipboard after a short delay
            DispatchQueue.main.asyncAfter(deadline: .now() + TimingConstants.hoverDelay) {
                if let original = originalString {
                    pasteboard.clearContents()
                    pasteboard.setString(original, forType: .string)
                }
            }

            // Clear manual style check flag to allow indicator updates
            self.isManualStyleCheckActive = false

            // Clear grammar errors - their positions are now invalid after text replacement
            self.currentErrors.removeAll()
            self.positionResolver.clearCache()

            // Adjust readability positions (preserves analysis, just shifts positions for OTHER sentences)
            self.adjustReadabilityPositionsAfterReplacement(
                replacementStart: startIndex,
                replacementEnd: replacementEnd,
                lengthDelta: lengthDelta
            )

            // CRITICAL: Remove the applied suggestion from tracking BEFORE redrawing underlines.
            // This ensures the replaced sentence is removed from currentReadabilityAnalysis
            // before we redraw. The position-based overlap check can fail due to coordinate
            // system mismatches, so we also remove by text matching which is always reliable.
            self.removeSuggestionFromTracking(suggestion)

            // Redraw underlines at adjusted positions (grammar is empty, readability is updated)
            if let element = self.textMonitor.monitoredElement {
                self.redrawUnderlinesAfterStyleReplacement(element: element)
            }

            // Invalidate style cache since text changed
            self.styleCache.removeAll()
            self.styleCacheMetadata.removeAll()

            // Update styleAnalysisSourceText to the current text after replacement
            // This prevents remaining style suggestions from being cleared on next text change
            if let element = self.textMonitor.monitoredElement {
                var textRef: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &textRef)
                if result == .success, let newText = textRef as? String {
                    self.styleAnalysisSourceText = newText

                    // Store hash of the ACTUAL text at the replacement position.
                    // This is critical because if there was a selection offset error,
                    // the actual text differs from the intended replacement text.
                    let replacementLength = suggestion.suggestedText.count
                    if startIndex >= 0,
                       let startIdx = newText.index(newText.startIndex, offsetBy: startIndex, limitedBy: newText.endIndex),
                       let endIdx = newText.index(startIdx, offsetBy: replacementLength, limitedBy: newText.endIndex)
                    {
                        let actualReplacedText = String(newText[startIdx ..< endIdx])
                        self.suggestionTracker.addActualReplacementText(actualReplacedText)
                        Logger.debug("Style replace: Stored actual replacement text (keyboard): the passage", category: Logger.analysis)
                    }
                }
            }

            // Schedule re-analysis after grace period to restore grammar underlines
            self.schedulePostStyleReplacementAnalysis()
        }
    }

    /// Apply style replacement for browsers
    func applyStyleBrowserReplacement(for suggestion: StyleSuggestionModel, element: AXUIElement, context: ApplicationContext) {
        Logger.debug("Browser style replacement for \(context.applicationName)", category: Logger.analysis)
        let verifiesDraft = AppBehaviorRegistry.shared.behavior(for: context.bundleIdentifier).requiresUnchangedTextBeforePaste
        let attempt = lastReplacementTime

        Logger.debug("Style replace: suggestion.originalStart=\(suggestion.originalStart), originalEnd=\(suggestion.originalEnd)", category: Logger.analysis)

        // Get current text to find position for readability adjustment
        var currentTextRef: CFTypeRef?
        let textResult = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &currentTextRef)
        let currentText = (textResult == .success) ? (currentTextRef as? String) : nil

        // Log current text length and special character analysis
        if let text = currentText {
            Logger.debug("Style replace: currentText.count=\(text.count), utf16.count=\((text as NSString).length)", category: Logger.analysis)

            // CRITICAL: Check if originalText even exists in current document
            // This detects stale suggestions where the text has been modified
            if let range = text.range(of: suggestion.originalText) {
                let actualPosition = text.distance(from: text.startIndex, to: range.lowerBound)
                Logger.debug("Style replace: originalText FOUND at position \(actualPosition) (suggestion says \(suggestion.originalStart))", category: Logger.analysis)

                // Check if position matches what suggestion expects
                let positionDrift = actualPosition - suggestion.originalStart
                if positionDrift != 0 {
                    Logger.warning("Style replace: Position drift - text moved by \(positionDrift) chars (expected \(suggestion.originalStart), actual \(actualPosition))", category: Logger.analysis)
                    Logger.debug("Style replace: This suggests document changed since suggestion was generated", category: Logger.analysis)
                }

                // Check for grapheme/UTF-16 mismatch in the prefix before the target
                let graphemeStart = actualPosition
                let utf16Start = (String(text[..<range.lowerBound]) as NSString).length
                if graphemeStart != utf16Start {
                    Logger.warning("Style replace: Grapheme/UTF-16 mismatch - graphemeStart=\(graphemeStart) vs utf16Start=\(utf16Start) (diff: \(utf16Start - graphemeStart))", category: Logger.analysis)
                }
            } else {
                // CRITICAL: The original text no longer exists in the document!
                Logger.error("Style replace: originalText NOT FOUND in current document!", category: Logger.analysis)
                Logger.error("Style replace: Suggestion is STALE - text was modified. This should have been caught earlier!", category: Logger.analysis)
            }
        } else {
            Logger.warning("Style replace: Could not get currentText from element", category: Logger.analysis)
        }

        // CRITICAL: Handle punctuation consistency to avoid double-punctuation issues
        // If original text doesn't end with punctuation but suggested text does,
        // we need to extend the selection to include any trailing punctuation
        var targetText = suggestion.originalText
        let sentenceEndingPunctuation = CharacterSet(charactersIn: ".!?")

        if let text = currentText,
           let range = text.range(of: suggestion.originalText),
           let originalLastChar = suggestion.originalText.last,
           let suggestedLastChar = suggestion.suggestedText.last,
           !originalLastChar.unicodeScalars.allSatisfy({ sentenceEndingPunctuation.contains($0) }),
           suggestedLastChar.unicodeScalars.allSatisfy({ sentenceEndingPunctuation.contains($0) })
        {
            // Original doesn't end with punctuation, but suggestion does
            // Check if there's punctuation immediately after the match
            if range.upperBound < text.endIndex {
                let nextChar = text[range.upperBound]
                if nextChar.unicodeScalars.allSatisfy({ sentenceEndingPunctuation.contains($0) }) {
                    // Extend target text to include the trailing punctuation
                    targetText = suggestion.originalText + String(nextChar)
                    Logger.debug("Browser style replacement: Extended target to include trailing punctuation", category: Logger.analysis)
                }
            }
        }

        // Find position of original text for readability adjustment
        var replacementStart = 0
        var replacementEnd = targetText.count
        if let text = currentText, let range = text.range(of: targetText) {
            replacementStart = text.distance(from: text.startIndex, to: range.lowerBound)
            replacementEnd = replacementStart + targetText.count
        }
        let lengthDelta = suggestion.suggestedText.count - targetText.count

        let pasteTarget: PasteSelectionTarget?
        let selectionResult: SelectionResult
        if verifiesDraft {
            guard let currentText,
                  currentText.utf16.elementsEqual(styleAnalysisSourceText.utf16),
                  let target = ReplacementTextMatcher.uniqueLiteralRange(of: targetText, in: currentText),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == context.processID,
                  AccessibilityBridge.isFocusedElement(element, in: context) == true
            else {
                suggestionPopover.showCopyFallback(textToCopy: suggestion.suggestedText)
                return
            }
            let expectedRange = NSRange(target, in: currentText)
            selectionResult = AccessibilityBridge.setSelectedTextRange(
                element,
                location: expectedRange.location,
                length: expectedRange.length
            )
                ? .success : .failedRootOnlyUnreliable
            pasteTarget = makePasteSelectionTarget(
                element: element,
                source: currentText,
                range: expectedRange,
                context: context
            )
        } else {
            var selectedTarget: PasteSelectionTarget?
            selectionResult = selectTextForReplacement(
                targetText: targetText,
                fallbackRange: nil,
                element: element,
                context: context,
                pasteTarget: &selectedTarget
            )
            pasteTarget = selectedTarget
        }

        switch selectionResult {
        case .failedRootOnlyUnreliable:
            // Text contains mentions/links that prevent reliable automatic replacement
            // Show copy fallback UI so user can manually copy and paste
            Logger.info("Style replacement: Root-only selection unreliable - showing copy fallback UI", category: Logger.analysis)

            // Show the copy fallback UI in the popover
            SuggestionPopover.shared.showCopyFallback(textToCopy: suggestion.suggestedText)

            // Mark as dismissed so we don't re-suggest (will be removed when user clicks copy or skip)
            suggestionTracker.markSuggestionDismissed(originalText: suggestion.originalText)
            return

        case .failed:
            Logger.debug("Failed to select text for style replacement", category: Logger.analysis)
            removeSuggestionFromTracking(suggestion)
            SuggestionPopover.shared.moveToNextStyleSuggestion()
            return

        case .success:
            break // Continue with paste
        }

        guard let pasteTarget else {
            suggestionPopover.showCopyFallback(textToCopy: suggestion.suggestedText)
            return
        }

        let clipboard = ClipboardManager.setForReplacement(suggestion.suggestedText, savedState: ClipboardManager.save())

        if !verifiesDraft {
            NSRunningApplication(processIdentifier: context.processID)?.activate()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + TimingConstants.longDelay) { [weak self] in
            guard let self else {
                ClipboardManager.restore(clipboard)
                return
            }

            @MainActor
            func canPaste() -> Bool {
                guard ClipboardManager.currentText() == suggestion.suggestedText else { return false }
                guard lastReplacementTime == attempt else { return false }
                return self.matchesStylePasteTarget(
                    element,
                    selection: pasteTarget,
                    context: context
                )
            }

            guard canPaste() else {
                Logger.warning("Style paste cancelled because the target or clipboard changed", category: Logger.analysis)
                ClipboardManager.restore(clipboard)
                suggestionPopover.showStatusMessage("Selection changed - please try again")
                return
            }

            var pasteSucceeded = false

            // Try menu action first
            let appElement = AXUIElementCreateApplication(context.processID)
            if let pasteMenuItem = findPasteMenuItem(in: appElement), canPaste() {
                let pressResult = AXUIElementPerformAction(pasteMenuItem, kAXPressAction as CFString)
                if pressResult == .success {
                    pasteSucceeded = true
                    Logger.debug("Style pasted via menu action", category: Logger.analysis)
                }
            }

            // Fallback to keyboard if menu failed
            if !pasteSucceeded {
                guard canPaste() else {
                    Logger.warning("Style paste cancelled because the target or clipboard changed", category: Logger.analysis)
                    ClipboardManager.restore(clipboard)
                    suggestionPopover.showStatusMessage("Selection changed - please try again")
                    return
                }
                pressKey(key: VirtualKeyCode.v, flags: .maskCommand, targetPID: context.processID)
                Logger.debug("Style pasted via keyboard simulation", category: Logger.analysis)
            }

            // Restore original clipboard
            ClipboardManager.restoreAfterDelay(clipboard, delay: TimingConstants.hoverDelay)

            // Clear manual style check flag to allow indicator updates
            isManualStyleCheckActive = false

            // Clear grammar errors - their positions are now invalid after text replacement
            currentErrors.removeAll()
            positionResolver.clearCache()

            // Adjust readability positions (preserves analysis, just shifts positions for OTHER sentences)
            adjustReadabilityPositionsAfterReplacement(
                replacementStart: replacementStart,
                replacementEnd: replacementEnd,
                lengthDelta: lengthDelta
            )

            // CRITICAL: Remove the applied suggestion from tracking BEFORE redrawing underlines.
            // This ensures the replaced sentence is removed from currentReadabilityAnalysis
            // before we redraw. The position-based overlap check in adjustReadabilityPositionsAfterReplacement
            // can fail due to coordinate system mismatches (grapheme clusters vs UTF-16 offsets),
            // so we also remove by text matching which is always reliable.
            removeSuggestionFromTracking(suggestion)

            // Redraw underlines at adjusted positions (grammar is empty, readability is updated)
            if let element = textMonitor.monitoredElement {
                redrawUnderlinesAfterStyleReplacement(element: element)
            }

            // Invalidate style cache since text changed
            styleCache.removeAll()
            styleCacheMetadata.removeAll()

            // Update styleAnalysisSourceText to the current text after replacement
            // This prevents remaining style suggestions from being cleared on next text change
            if let element = textMonitor.monitoredElement {
                var textRef: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &textRef)
                if result == .success, let newText = textRef as? String {
                    styleAnalysisSourceText = newText

                    // Store hash of the ACTUAL text at the replacement position.
                    // This is critical because if there was a selection offset error,
                    // the actual text differs from the intended replacement text.
                    let replacementLength = suggestion.suggestedText.count
                    if replacementStart >= 0,
                       let startIdx = newText.index(newText.startIndex, offsetBy: replacementStart, limitedBy: newText.endIndex),
                       let endIdx = newText.index(startIdx, offsetBy: replacementLength, limitedBy: newText.endIndex)
                    {
                        let actualReplacedText = String(newText[startIdx ..< endIdx])
                        suggestionTracker.addActualReplacementText(actualReplacedText)
                    }
                }
            }

            // Schedule re-analysis after grace period to restore grammar underlines
            schedulePostStyleReplacementAnalysis()

            // Move popover to next suggestion (since we removed auto-move from acceptStyleSuggestion)
            SuggestionPopover.shared.moveToNextStyleSuggestion()
        }
    }

    /// Remove an applied style suggestion from tracking and update UI
    func removeSuggestionFromTracking(_ suggestion: StyleSuggestionModel) {
        // Notify unified SuggestionTracker that this suggestion was dismissed/handled
        // This adds to dismissed set and suppresses auto analysis until user edit
        suggestionTracker.markSuggestionDismissed(originalText: suggestion.originalText)

        // If this is a readability suggestion, remove the corresponding underline via state manager
        // and update the analysis data to prevent stale underlines from being redrawn
        if suggestion.isReadabilitySuggestion {
            // Remove the specific underline via state manager (preserves other readability underlines)
            let removed = errorOverlay.removeReadabilityUnderline(forSentence: suggestion.originalText)
            if removed {
                Logger.debug("Removed readability underline for applied suggestion via state manager", category: Logger.analysis)
            }

            // Also update the analysis data to prevent re-drawing on next update
            // Use flexible text matching to handle whitespace/encoding variations
            if let analysis = currentReadabilityAnalysis {
                let normalizedOriginal = suggestion.originalText.trimmingCharacters(in: .whitespacesAndNewlines)

                let updatedSentenceResults = analysis.sentenceResults.filter { sentenceResult in
                    let normalizedSentence = sentenceResult.sentence.trimmingCharacters(in: .whitespacesAndNewlines)
                    // Match if texts are equal OR if one contains the other (handles minor variations)
                    let exactMatch = normalizedSentence == normalizedOriginal
                    let containsMatch = normalizedSentence.contains(normalizedOriginal) || normalizedOriginal.contains(normalizedSentence)
                    let shouldRemove = exactMatch || (containsMatch && abs(normalizedSentence.count - normalizedOriginal.count) < 10)

                    if shouldRemove {
                        Logger.debug("Removing readability sentence: the passage (matched original)", category: Logger.analysis)
                    }
                    return !shouldRemove
                }

                if updatedSentenceResults.count < analysis.sentenceResults.count {
                    Logger.debug("Removed \(analysis.sentenceResults.count - updatedSentenceResults.count) complex sentence(s) from readability analysis", category: Logger.analysis)
                    currentReadabilityAnalysis = TextReadabilityAnalysis(
                        overallResult: analysis.overallResult,
                        sentenceResults: updatedSentenceResults,
                        targetAudience: analysis.targetAudience
                    )

                    // If no more complex sentences remain, clear all readability underlines immediately
                    if currentReadabilityAnalysis?.complexSentences.isEmpty == true {
                        Logger.debug("No more complex sentences - clearing all readability underlines", category: Logger.analysis)
                        errorOverlay.clearReadabilityUnderlines()
                    }
                } else {
                    // Text matching failed - this can happen if the sentence text differs slightly
                    // (e.g., different whitespace handling between analysis and suggestion creation).
                    // Don't clear the entire analysis - the underline was already removed via state manager
                    // and the scheduled re-analysis will create fresh data with correct positions.
                    Logger.warning("Could not find matching sentence to remove from analysis. Original: the passage - underline already cleared via state manager", category: Logger.analysis)
                }
            }
        }

        // Remove from current suggestions
        let countBefore = currentStyleSuggestions.count
        currentStyleSuggestions.removeAll { $0.id == suggestion.id }

        // Also validate and remove any stale suggestions whose original text no longer exists
        // This handles the case where text changed and other suggestions became invalid
        if let element = textMonitor.monitoredElement {
            var currentTextRef: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &currentTextRef)
            if result == .success, let currentText = currentTextRef as? String, !currentText.isEmpty {
                let staleSuggestions = currentStyleSuggestions.filter { !currentText.contains($0.originalText) }
                if !staleSuggestions.isEmpty {
                    Logger.debug("Removing \(staleSuggestions.count) stale suggestions whose text no longer exists", category: Logger.analysis)
                    currentStyleSuggestions.removeAll { suggestion in
                        !currentText.contains(suggestion.originalText)
                    }
                }
                // Update the source text to current
                styleAnalysisSourceText = currentText
            }
        }
        let countAfter = currentStyleSuggestions.count

        // Update popover's allStyleSuggestions
        suggestionPopover.allStyleSuggestions = currentStyleSuggestions

        Logger.debug("Removed style suggestion '\(suggestion.id)' from tracking, before: \(countBefore), after: \(countAfter) (validated against current text)", category: Logger.analysis)

        // Update the floating indicator with remaining suggestions
        if currentStyleSuggestions.isEmpty, currentErrors.isEmpty {
            // No more suggestions or errors - hide indicator
            Logger.debug("AnalysisCoordinator: No remaining suggestions/errors, hiding indicator", category: Logger.analysis)
            floatingIndicator.hide()
        } else {
            // Update indicator with remaining count
            Logger.debug("AnalysisCoordinator: \(currentStyleSuggestions.count) style suggestions, \(currentErrors.count) errors remaining", category: Logger.analysis)
            if let element = textMonitor.monitoredElement {
                floatingIndicator.update(
                    errors: currentErrors,
                    styleSuggestions: currentStyleSuggestions,
                    readabilityResult: currentReadabilityResult,
                    readabilityAnalysis: currentReadabilityAnalysis,
                    element: element,
                    context: monitoredContext,
                    sourceText: lastAnalyzedText
                )
            } else {
                // Element not available - update style count directly
                Logger.debug("AnalysisCoordinator: No element, updating style count directly", category: Logger.analysis)
                floatingIndicator.updateStyleSuggestions(currentStyleSuggestions)
            }
        }
    }

    /// Adjust readability analysis positions after text replacement.
    /// This preserves the analysis while shifting positions for text changes BEFORE readability sentences.
    /// Sentences that overlap with the replacement are invalidated (removed).
    /// - Parameters:
    ///   - replacementStart: The start position where text was replaced
    ///   - replacementEnd: The end position where text was replaced (original text end)
    ///   - lengthDelta: The change in text length (new length - old length)
    private func adjustReadabilityPositionsAfterReplacement(
        replacementStart: Int,
        replacementEnd: Int,
        lengthDelta: Int
    ) {
        guard let analysis = currentReadabilityAnalysis else { return }

        let adjustedSentences = analysis.sentenceResults.compactMap { sentence -> SentenceReadabilityResult? in
            let sentenceEnd = sentence.range.location + sentence.range.length

            // Case 1: Sentence starts after the replacement - shift by delta
            if sentence.range.location >= replacementEnd {
                let adjustedRange = NSRange(
                    location: sentence.range.location + lengthDelta,
                    length: sentence.range.length
                )
                return SentenceReadabilityResult(
                    sentence: sentence.sentence,
                    range: adjustedRange,
                    score: sentence.score,
                    wordCount: sentence.wordCount,
                    isComplex: sentence.isComplex,
                    targetAudience: sentence.targetAudience
                )
            }

            // Case 2: Sentence ends before the replacement - unchanged
            if sentenceEnd <= replacementStart {
                return sentence
            }

            // Case 3: Sentence overlaps with replacement - invalidate (text content changed)
            // The sentence text itself was modified, so the analysis is no longer valid
            Logger.debug("Invalidating readability sentence that overlaps with replacement at \(replacementStart)-\(replacementEnd)", category: Logger.analysis)
            return nil
        }

        currentReadabilityAnalysis = TextReadabilityAnalysis(
            overallResult: analysis.overallResult,
            sentenceResults: adjustedSentences,
            targetAudience: analysis.targetAudience
        )

        Logger.debug("Adjusted readability positions: \(analysis.sentenceResults.count) -> \(adjustedSentences.count) sentences (delta: \(lengthDelta))", category: Logger.analysis)
    }

    /// Clear underlines after style replacement.
    /// We don't try to redraw readability underlines immediately because:
    /// 1. The applied sentence was already removed from the analysis (by removeSuggestionFromTracking)
    /// 2. Other sentences' positions may be incorrect due to coordinate system mismatches
    ///    (UTF-16 vs grapheme clusters) after the text shift
    /// 3. The scheduled re-analysis will create fresh underlines with correct positions
    /// - Parameter element: The AX element containing the text
    private func redrawUnderlinesAfterStyleReplacement(element _: AXUIElement) {
        // After style replacement, clear underlines and let re-analysis recreate them
        // This avoids coordinate system bugs when trying to adjust existing positions
        Logger.debug("redrawUnderlinesAfterStyleReplacement: Clearing underlines, will recreate on re-analysis", category: Logger.analysis)

        // Clear grammar underlines (already empty after style replacement)
        errorOverlay.clearGrammarUnderlines()

        // Clear readability underlines - let re-analysis recreate with correct positions
        // NOTE: We do NOT clear currentReadabilityAnalysis here because:
        // 1. removeSuggestionFromTracking already removed the applied sentence from the analysis
        // 2. The remaining complex sentences are still valid (just need fresh position calculation)
        // 3. Clearing the analysis would break readability detection until re-analysis completes
        errorOverlay.clearReadabilityUnderlines()
    }

    /// Schedule re-analysis after the replacement grace period ends.
    /// Called after style replacements to restore grammar underlines with correct positions.
    func schedulePostStyleReplacementAnalysis() {
        // Wait for the replacement grace period to end, plus a small buffer
        let delay = TimingConstants.replacementGracePeriod + 0.1

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            guard let element = textMonitor.monitoredElement else {
                Logger.debug("Post-style replacement analysis: no monitored element", category: Logger.analysis)
                return
            }

            // Extract current text and trigger analysis
            if let text = extractTextSynchronously(from: element) {
                Logger.debug("Post-style replacement analysis: triggering re-analysis (\(text.count) chars)", category: Logger.analysis)

                // Clear previousText to force re-analysis (otherwise analyzeText skips if text matches)
                previousText = ""

                let segment = TextSegment(
                    content: text,
                    startIndex: 0,
                    endIndex: text.count,
                    context: monitoredContext ?? ApplicationContext(bundleIdentifier: "", processID: 0, applicationName: "")
                )
                currentSegment = segment
                analyzeText(segment)
            }
        }
    }

    /// Refresh the original editor after replacement finishes.
    func triggerImmediateReanalysis(keepingCurrentErrors: Bool = false) {
        guard let context = monitoredContext, let editor = textMonitor.monitoredElement else { return }
        let attempt = lastReplacementTime
        // Use a very short delay to allow UI updates to process first
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, !isApplyingReplacement, lastReplacementTime == attempt,
                  monitoredContext == context, let element = textMonitor.monitoredElement, CFEqual(editor, element),
                  userPreferences.isEnabled, context.shouldCheck(),
                  let text = extractTextSynchronously(from: element)
            else { return }
            Logger.debug("Immediate re-analysis: triggering (\(text.count) chars)", category: Logger.analysis)

            // A fresh read of the editor supersedes the optimistic replacement state.
            lastReplacementTime = nil
            if !keepingCurrentErrors || text.isEmpty {
                currentErrors.removeAll()
                positionResolver.clearCache()
            }

            let segment = TextSegment(content: text, startIndex: 0, endIndex: text.count, context: context)
            currentSegment = segment
            previousText = text
            analyzeFullText(segment)
        }
    }

    /// Schedule delayed re-analysis after text replacement for apps with focus bounce behavior.
    /// WebKit/Electron apps may fire AXFocusedUIElementChanged during paste, clearing the monitored element.
    /// This waits for focus to settle, then restarts monitoring to find the composition element.
    func scheduleDelayedReanalysis(startTime: Date) {
        guard let context = monitoredContext else { return }
        let appConfig = appRegistry.configuration(for: context.bundleIdentifier)
        guard appConfig.features.focusBouncesDuringPaste else { return }

        Logger.trace("Focus bounce reanalysis: T=\(Int(Date().timeIntervalSince(startTime) * 1000))ms scheduling", category: Logger.analysis)

        // Wait 300ms for focus to settle after focus bounce
        DispatchQueue.main.asyncAfter(deadline: .now() + TimingConstants.hoverDelay) { [weak self] in
            guard let self else { return }
            guard let context = monitoredContext else { return }

            let appConfig = appRegistry.configuration(for: context.bundleIdentifier)
            guard appConfig.features.focusBouncesDuringPaste else {
                Logger.trace("Focus bounce reanalysis: skipping - app no longer has focus bounce", category: Logger.analysis)
                return
            }

            Logger.trace("Focus bounce reanalysis: T=\(Int(Date().timeIntervalSince(startTime) * 1000))ms starting", category: Logger.analysis)

            // If we have a monitored element and remaining errors, just refresh the overlay
            if textMonitor.monitoredElement != nil, !currentErrors.isEmpty {
                Logger.trace("Focus bounce reanalysis: have element and errors, refreshing overlay", category: Logger.analysis)
                if let element = textMonitor.monitoredElement {
                    showErrorUnderlines(currentErrors, element: element)
                }
                return
            }

            // No monitored element - restart monitoring to re-acquire the composition element
            Logger.trace("Focus bounce reanalysis: no element, restarting monitoring", category: Logger.analysis)

            textMonitor.stopMonitoring()
            textMonitor.startMonitoring(
                processID: context.processID,
                bundleIdentifier: context.bundleIdentifier,
                appName: context.applicationName
            )

            // After monitoring restarts, extract text to trigger analysis
            DispatchQueue.main.asyncAfter(deadline: .now() + TimingConstants.mediumDelay) { [weak self] in
                guard let self else { return }
                Logger.trace("Focus bounce reanalysis: T=\(Int(Date().timeIntervalSince(startTime) * 1000))ms extracting text", category: Logger.analysis)

                if let element = textMonitor.monitoredElement {
                    textMonitor.extractText(from: element)
                } else {
                    Logger.debug("Focus bounce reanalysis: still no element after restart", category: Logger.analysis)
                }
            }
        }
    }

    /// Find the Paste menu item in the application's menu bar
    /// Returns the AXUIElement for the Paste menu item, or nil if not found
    func findPasteMenuItem(in appElement: AXUIElement) -> AXUIElement? {
        // Try to get the menu bar
        var menuBarValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &menuBarValue) == .success,
              let menuBarRef = menuBarValue,
              CFGetTypeID(menuBarRef) == AXUIElementGetTypeID()
        else {
            return nil
        }
        // Safe: type verified by CFGetTypeID check above
        let menuBar = unsafeBitCast(menuBarRef, to: AXUIElement.self)

        // Try to find "Edit" menu
        var childrenValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBar, kAXChildrenAttribute as CFString, &childrenValue) == .success,
              let childrenArray = childrenValue as? [AXUIElement]
        else {
            return nil
        }

        let children = childrenArray

        for child in children {
            var titleValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(child, kAXTitleAttribute as CFString, &titleValue) == .success,
               let title = titleValue as? String,
               title.lowercased().contains("edit")
            {
                // Found Edit menu, now look for Paste
                var menuChildrenValue: CFTypeRef?
                if AXUIElementCopyAttributeValue(child, kAXChildrenAttribute as CFString, &menuChildrenValue) == .success,
                   let menuChildren = menuChildrenValue as? [AXUIElement]
                {
                    for menuChild in menuChildren {
                        var itemChildrenValue: CFTypeRef?
                        if AXUIElementCopyAttributeValue(menuChild, kAXChildrenAttribute as CFString, &itemChildrenValue) == .success,
                           let items = itemChildrenValue as? [AXUIElement]
                        {
                            for item in items {
                                var itemTitleValue: CFTypeRef?
                                if AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &itemTitleValue) == .success,
                                   let itemTitle = itemTitleValue as? String,
                                   itemTitle.lowercased().contains("paste")
                                {
                                    return item
                                }
                            }
                        }
                    }
                }
            }
        }

        return nil
    }

    /// Select text in an AX element for replacement
    /// Handles Electron/WebKit apps using app configuration features
    /// Returns the selection result and the exact AX target when it can be revalidated before paste.
    private func selectTextForReplacement(
        targetText: String,
        fallbackRange: CFRange?,
        element: AXUIElement,
        context: ApplicationContext,
        pasteTarget: inout PasteSelectionTarget?
    ) -> SelectionResult {
        // Get app configuration for feature-based decisions
        let appConfig = AppRegistry.shared.effectiveConfiguration(for: context.bundleIdentifier)
        let appName = appConfig.displayName

        // WebKit-based apps (Mail): use TextMarker APIs for text selection
        if appConfig.features.usesWebKitMarkerSelection {
            Logger.debug("\(appName): Using WebKit-specific text selection", category: Logger.analysis)

            if let range = fallbackRange {
                let nsRange = NSRange(location: range.location, length: range.length)
                let success = MailContentParser.selectTextForReplacement(range: nsRange, in: element)
                if success {
                    Logger.debug("\(appName): WebKit selection succeeded", category: Logger.analysis)
                } else {
                    Logger.debug("\(appName): WebKit selection failed", category: Logger.analysis)
                }
                let source = success ? extractCurrentText(from: element) : nil
                let target = source.flatMap {
                    makePasteSelectionTarget(element: element, source: $0, range: nsRange, context: context)
                }
                pasteTarget = target
                return success ? .success : .failed
            } else {
                // Try to find the text position
                if let currentText = extractCurrentText(from: element),
                   let textRange = currentText.range(of: targetText)
                {
                    let start = currentText.distance(from: currentText.startIndex, to: textRange.lowerBound)
                    let nsRange = NSRange(location: start, length: targetText.count)
                    let success = MailContentParser.selectTextForReplacement(range: nsRange, in: element)
                    Logger.debug("\(appName): Text search + selection \(success ? "succeeded" : "failed")", category: Logger.analysis)
                    pasteTarget = success ? makePasteSelectionTarget(
                        element: element,
                        source: currentText,
                        range: nsRange,
                        context: context
                    ) : nil
                    return success ? .success : .failed
                }
                Logger.debug("\(appName): Could not find text to select", category: Logger.analysis)
                return .failed
            }
        }

        // Electron apps with child element traversal (Slack, Teams, Notion, Claude, etc.)
        if appConfig.features.childElementTraversal, !context.isBrowser {
            Logger.trace("\(appName): Looking for text to select (\(targetText.count) chars)", category: Logger.analysis)

            // For single-character whitespace/punctuation errors, searching for just " " is ambiguous.
            // Instead, search for expanded context (e.g., "7 day") but only select the single character.
            let cachedText = lastAnalyzedText.isEmpty ? (currentSegment?.content ?? previousText) : lastAnalyzedText
            var searchText = targetText
            var singleCharOffsetInContext: Int?

            if targetText.count == 1, let char = targetText.first, char.isWhitespace || char.isPunctuation {
                // Get the fallback range position to find context
                if let range = fallbackRange {
                    let dummyError = GrammarErrorModel(
                        start: range.location,
                        end: range.location + range.length,
                        message: "", severity: .info, category: "", lintId: ""
                    )
                    if let context = findSingleCharErrorContext(error: dummyError, in: cachedText) {
                        searchText = context.context
                        singleCharOffsetInContext = context.offset
                        Logger.debug("\(appName): Using context '\(searchText)' for single-char selection (offset: \(context.offset))", category: Logger.analysis)
                    }
                }
            }

            // Try to find child element containing the text and select within it
            // Pass the expected position for disambiguation when there are multiple occurrences
            let expectedPosition = fallbackRange?.location
            Logger.debug("Selection: Looking for the passage in element, expectedPosition=\(expectedPosition ?? -1)", category: Logger.analysis)

            if let result = findChildElementContainingText(searchText, in: element, expectedPosition: expectedPosition) {
                let childElement = result.element
                let offsetInChild = result.offset
                let isRootOnly = result.isRootOnly

                // If text only exists at root level (contains mentions/links), selection is
                // known to be unreliable on Electron apps. Abort and offer copy-to-clipboard.
                if isRootOnly {
                    Logger.info("Selection: Root-only text detected (likely contains mentions/links) - offering manual paste", category: Logger.analysis)
                    return .failedRootOnlyUnreliable
                }

                // Get the child element's text for UTF-16 conversion
                // Slack/Notion use Chromium which expects UTF-16 indices, not grapheme clusters
                var childTextRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(childElement, kAXValueAttribute as CFString, &childTextRef) == .success,
                      let childText = childTextRef as? String
                else {
                    Logger.debug("\(appName): Could not get child element text for UTF-16 conversion", category: Logger.analysis)
                    return isRootOnly ? .failedRootOnlyUnreliable : .failed
                }

                // Log child element text details
                Logger.debug("Selection: childText.count=\(childText.count), utf16.count=\((childText as NSString).length)", category: Logger.analysis)
                Logger.debug("Selection: offsetInChild=\(offsetInChild) (grapheme clusters)", category: Logger.analysis)

                // Calculate the actual selection range
                // For single-char errors with context, adjust to select only the character
                let selectionOffset: Int
                let selectionLength: Int
                if let singleCharOffset = singleCharOffsetInContext {
                    // Select only the single character within the found context
                    selectionOffset = offsetInChild + singleCharOffset
                    selectionLength = 1
                    Logger.trace("\(appName): Adjusted selection to single char at offset \(selectionOffset)", category: Logger.analysis)
                } else {
                    selectionOffset = offsetInChild
                    selectionLength = searchText.count
                }

                // Check for grapheme/UTF-16 mismatch in prefix of child text
                if selectionOffset > 0, selectionOffset <= childText.count {
                    let prefixEndIdx = childText.index(childText.startIndex, offsetBy: min(selectionOffset, childText.count))
                    let prefixGraphemes = selectionOffset
                    let prefixUTF16 = (String(childText[..<prefixEndIdx]) as NSString).length
                    if prefixGraphemes != prefixUTF16 {
                        Logger.warning("Selection: Prefix mismatch - graphemes=\(prefixGraphemes) vs utf16=\(prefixUTF16) (diff: \(prefixUTF16 - prefixGraphemes))", category: Logger.analysis)
                    }
                }

                // Convert grapheme indices to UTF-16 indices
                let utf16Range = TextIndexConverter.graphemeToUTF16Range(
                    NSRange(location: selectionOffset, length: selectionLength),
                    in: childText
                )
                var childRange = CFRange(location: utf16Range.location, length: utf16Range.length)

                // Enhanced logging for UTF-16 conversion
                Logger.debug("Selection: UTF-16 conversion: grapheme[\(selectionOffset), len=\(selectionLength)] -> utf16[\(utf16Range.location), len=\(utf16Range.length)]", category: Logger.analysis)
                if utf16Range.location != selectionOffset || utf16Range.length != selectionLength {
                    Logger.warning("Selection: UTF-16 conversion changed values (multi-byte chars in prefix)", category: Logger.analysis)
                }

                guard let childRangeValue = AXValueCreate(.cfRange, &childRange) else {
                    Logger.debug("\(appName): Failed to create AXValue for child range", category: Logger.analysis)
                    return isRootOnly ? .failedRootOnlyUnreliable : .failed
                }

                let childSelectResult = AXUIElementSetAttributeValue(
                    childElement,
                    kAXSelectedTextRangeAttribute as CFString,
                    childRangeValue
                )

                if childSelectResult != .success {
                    Logger.debug("\(appName): Child selection failed (\(childSelectResult.rawValue)) - aborting", category: Logger.analysis)
                    return isRootOnly ? .failedRootOnlyUnreliable : .failed
                }

                // Verify what was actually selected
                var selectedTextRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(childElement, kAXSelectedTextAttribute as CFString, &selectedTextRef) == .success,
                   let selectedText = selectedTextRef as? String
                {
                    Logger.debug("Selection: Verification - selectedText=the passage (\(selectedText.count) chars)", category: Logger.analysis)

                    if selectedText.isEmpty {
                        // Empty could mean "can't read back" rather than "selection failed"
                        if isRootOnly {
                            // Root-only selection on Electron apps (text with mentions) is known to be unreliable
                            // Abort to prevent document corruption - caller should offer copy-to-clipboard instead
                            Logger.warning("Selection: Root-only with empty verification - aborting (text has mentions/links)", category: Logger.analysis)
                            return .failedRootOnlyUnreliable
                        }
                        // For child elements, empty verification might just mean "can't read back"
                        Logger.debug("Selection: Verification returned empty - proceeding (may not support read-back)", category: Logger.analysis)
                    } else if selectedText != searchText {
                        // Selection got wrong text - this would corrupt the document
                        Logger.warning("Selection: Mismatch - expected the passage but got the passage", category: Logger.analysis)
                        Logger.debug("Selection: Expected \(searchText.count) chars, got \(selectedText.count) chars", category: Logger.analysis)

                        // Detailed diff to find exactly where mismatch occurs
                        let maxChars = min(searchText.count, selectedText.count, 50)
                        var firstDiffIdx: Int?
                        for i in 0 ..< maxChars {
                            let expectedIdx = searchText.index(searchText.startIndex, offsetBy: i)
                            let actualIdx = selectedText.index(selectedText.startIndex, offsetBy: i)
                            if searchText[expectedIdx] != selectedText[actualIdx] {
                                firstDiffIdx = i
                                break
                            }
                        }

                        if let diffIdx = firstDiffIdx {
                            Logger.warning("Selection: First diff at char \(diffIdx)", category: Logger.analysis)
                            // Show context around the diff
                            let contextStart = max(0, diffIdx - 5)
                            let contextEnd = min(maxChars, diffIdx + 10)
                            let expectedCtxStart = searchText.index(searchText.startIndex, offsetBy: contextStart)
                            let expectedCtxEnd = searchText.index(searchText.startIndex, offsetBy: contextEnd)
                            let actualCtxStart = selectedText.index(selectedText.startIndex, offsetBy: contextStart)
                            let actualCtxEnd = selectedText.index(selectedText.startIndex, offsetBy: contextEnd)
                            Logger.warning("Selection:   Expected[\(contextStart)-\(contextEnd)]: '\(searchText[expectedCtxStart ..< expectedCtxEnd])'", category: Logger.analysis)
                            Logger.warning("Selection:   Actual[\(contextStart)-\(contextEnd)]:   '\(selectedText[actualCtxStart ..< actualCtxEnd])'", category: Logger.analysis)
                        } else if searchText.count != selectedText.count {
                            Logger.warning("Selection: Content same for first \(maxChars) chars but lengths differ", category: Logger.analysis)
                        }
                        return isRootOnly ? .failedRootOnlyUnreliable : .failed
                    } else {
                        Logger.debug("Selection: Selection verified correct", category: Logger.analysis)
                    }
                } else {
                    // Can't verify selection
                    if isRootOnly {
                        // Root-only selection on Electron apps is known to be unreliable
                        Logger.warning("Selection: Root-only cannot be verified - aborting to prevent corruption", category: Logger.analysis)
                        return .failedRootOnlyUnreliable
                    }
                    // For child elements, some apps don't support AXSelectedText - proceed with caution
                    Logger.debug("Selection: Could not verify (AXSelectedText unavailable) - proceeding", category: Logger.analysis)
                }

                pasteTarget = makePasteSelectionTarget(
                    element: childElement,
                    source: childText,
                    range: NSRange(location: childRange.location, length: childRange.length),
                    context: context
                )
                return .success
            } else {
                Logger.debug("\(appName): Could not find child element containing text - selection failed", category: Logger.analysis)
                return .failed
            }
        } else {
            // Standard browser / Mac Catalyst: try AX API selection directly
            // This may silently fail, but it's fast and works sometimes
            //
            // All apps using UTF-16 indices need conversion (Mac Catalyst, Chromium browsers, etc.)
            // Emojis and other multi-codepoint characters cause offset issues without this.

            // Get the current text content (needed for UTF-16 conversion)
            var currentTextRef: CFTypeRef?
            let textResult = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &currentTextRef)
            let currentText = (textResult == .success) ? (currentTextRef as? String) : nil

            guard var range = fallbackRange else {
                // Need to find text in current element content
                guard let currentText else {
                    Logger.debug("Could not get current text for browser replacement", category: Logger.analysis)
                    return .failed
                }

                guard let textRange = currentText.range(of: targetText) else {
                    Logger.debug("Could not find target text in current content", category: Logger.analysis)
                    return .failed
                }

                // Convert grapheme indices to UTF-16 indices for AX selection
                // Required for: Mac Catalyst apps, Chromium-based browsers, and any app using UTF-16 offsets
                // Emojis and other multi-codepoint characters cause offset issues without this conversion
                // Skip for apps that use grapheme indices (like native macOS and Microsoft Office apps)
                let appBehavior = AppBehaviorRegistry.shared.behavior(for: context.bundleIdentifier)
                let startIndex = currentText.distance(from: currentText.startIndex, to: textRange.lowerBound)
                var calculatedRange: CFRange
                if !appBehavior.usesUTF16TextIndices {
                    calculatedRange = CFRange(location: startIndex, length: targetText.count)
                    Logger.debug("Grapheme app selection: Using grapheme range [\(startIndex), \(targetText.count)]", category: Logger.analysis)
                } else {
                    let utf16Range = TextIndexConverter.graphemeToUTF16Range(NSRange(location: startIndex, length: targetText.count), in: currentText)
                    calculatedRange = CFRange(location: utf16Range.location, length: utf16Range.length)
                    Logger.debug("Browser selection: Converted range from grapheme [\(startIndex), \(targetText.count)] to UTF-16 [\(utf16Range.location), \(utf16Range.length)]", category: Logger.analysis)
                }

                guard let rangeValue = AXValueCreate(.cfRange, &calculatedRange) else {
                    Logger.debug("Failed to create AXValue for range", category: Logger.analysis)
                    return .failed
                }

                let selectResult = AXUIElementSetAttributeValue(
                    element,
                    kAXSelectedTextRangeAttribute as CFString,
                    rangeValue
                )

                if selectResult == .success {
                    Logger.debug("AX API accepted selection for browser", category: Logger.analysis)
                } else {
                    Logger.debug("AX API selection failed (\(selectResult.rawValue))", category: Logger.analysis)
                }
                pasteTarget = selectResult == .success ? makePasteSelectionTarget(
                    element: element,
                    source: currentText,
                    range: NSRange(location: calculatedRange.location, length: calculatedRange.length),
                    context: context
                ) : nil
                return selectResult == .success ? .success : .failed
            }

            // Grammar suggestions supply Unicode-scalar offsets. Convert directly to the
            // editor's UTF-16 units so a compound grapheme doesn't shift the selection.
            let appBehaviorForFallback = AppBehaviorRegistry.shared.behavior(for: context.bundleIdentifier)
            if appBehaviorForFallback.usesUTF16TextIndices {
                guard let text = currentText,
                      let utf16Range = TextIndexConverter.scalarRangeToUTF16CFRange(
                          start: range.location,
                          end: range.location + range.length,
                          in: text
                      )
                else { return .failed }
                range = utf16Range
            }

            guard let rangeValue = AXValueCreate(.cfRange, &range) else {
                Logger.debug("Failed to create AXValue for fallback range", category: Logger.analysis)
                return .failed
            }

            let selectResult = AXUIElementSetAttributeValue(
                element,
                kAXSelectedTextRangeAttribute as CFString,
                rangeValue
            )

            if selectResult == .success {
                Logger.debug("AX API accepted selection (range: \(range.location)-\(range.location + range.length))", category: Logger.analysis)
            } else {
                Logger.debug("AX API selection failed (\(selectResult.rawValue))", category: Logger.analysis)
            }
            if selectResult == .success, let currentText {
                pasteTarget = makePasteSelectionTarget(
                    element: element,
                    source: currentText,
                    range: NSRange(location: range.location, length: range.length),
                    context: context
                )
            }
            return selectResult == .success ? .success : .failed
        }
    }

    /// Type text directly using CGEvent keyboard events with Unicode strings.
    /// This bypasses the clipboard entirely, which is needed for Mac Catalyst apps
    /// where clipboard paste operations are unreliable.
    /// Based on the Force-Paste approach: https://github.com/EugeneDae/Force-Paste
    /// See Apple docs: https://developer.apple.com/documentation/coregraphics/1456028-cgeventkeyboardsetunicodestring
    func typeTextDirectly(_ text: String) {
        Logger.debug("Typing text directly (\(text.count) chars)", category: Logger.analysis)

        let source = CGEventSource(stateID: .hidSystemState)

        // Convert the entire text to UTF-16 for CGEventKeyboardSetUnicodeString
        var utf16Chars = Array(text.utf16)

        // Create key down event with the Unicode string
        // Virtual key 0 is 'a', but the Unicode string overrides it
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
        else {
            Logger.error("Failed to create CGEvent for typing", category: Logger.analysis)
            return
        }

        // Set the Unicode string on the key down event
        // This tells the system to input these exact characters regardless of keyboard layout
        keyDown.keyboardSetUnicodeString(stringLength: utf16Chars.count, unicodeString: &utf16Chars)

        // Post the events to simulate typing
        // Using .cghidEventTap posts to the HID system, which is more reliable
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)

        Logger.debug("Posted keyboard events for direct typing", category: Logger.analysis)
    }

    /// Extract current text from an element (for text search during replacement)
    /// Handles Mail's WebKit-based elements that need child traversal
    func extractCurrentText(from element: AXUIElement) -> String? {
        // First try standard AXValue
        var valueRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
           let text = valueRef as? String,
           !text.isEmpty
        {
            return text
        }

        // For Mail/WebKit: use MailContentParser's extraction
        if let parser = contentParserFactory.parser(for: "com.apple.mail") as? MailContentParser {
            return parser.extractText(from: element)
        }

        return nil
    }

    /// Find the child element containing the target text and return the offset within that element
    /// Used for Notion and other Electron apps where document-level offsets don't work
    /// - Parameters:
    ///   - targetText: The text to find
    ///   - element: The root element to search in
    ///   - expectedPosition: Optional position in the full text for disambiguation when multiple occurrences exist
    /// - Returns: Tuple of (element, offset, isRootOnly) where isRootOnly indicates we're using root element
    ///           because no child elements contain the text (e.g., text with mentions)
    func findChildElementContainingText(
        _ targetText: String,
        in element: AXUIElement,
        expectedPosition: Int? = nil
    ) -> (element: AXUIElement, offset: Int, isRootOnly: Bool)? {
        Logger.debug("Find child: Looking for the passage (\(targetText.count) chars), expectedPosition=\(expectedPosition ?? -1)", category: Logger.analysis)

        // Log special characters that might cause matching issues (mentions, links, emoji)
        let specialChars = targetText.filter { $0 == "@" || $0 == "#" || $0.unicodeScalars.first?.value ?? 0 > 127 }
        if !specialChars.isEmpty {
            Logger.debug("Find child: Target contains special chars: '\(specialChars)' - may cause child element mismatch", category: Logger.analysis)
        }

        var candidates: [(element: AXUIElement, text: String, offset: Int, depth: Int)] = []
        collectTextElements(in: element, depth: 0, maxDepth: 10, candidates: &candidates, targetText: targetText)

        Logger.debug("Find child: Found \(candidates.count) candidate elements", category: Logger.analysis)

        // Check if the only candidate is the root element (depth=0)
        // Electron apps (Slack, Notion, etc.) sometimes don't reliably support selection on root AXTextArea
        // However, text with mentions (@user, #channel) only exists at root level, so we need to allow it
        // Selection verification will catch off-by-one issues and abort if needed
        let hasChildCandidate = candidates.contains { $0.depth > 0 }
        if !candidates.isEmpty, !hasChildCandidate {
            Logger.debug("Find child: Only root element (depth=0) contains target text", category: Logger.analysis)
            Logger.debug("Find child: Text likely contains mentions/links - using root element with verification", category: Logger.analysis)
            // Fall through to use root element - selection verification will catch issues
        }

        // Prefer child candidates, but allow root element as fallback for text with mentions
        let childCandidates = candidates.filter { $0.depth > 0 }
        let isRootOnly = childCandidates.isEmpty && !candidates.isEmpty
        let candidatesToUse = childCandidates.isEmpty ? candidates : childCandidates

        // Sort by text length ascending to prefer most specific (smallest) element
        // Parent elements contain child text, so smaller = more specific
        let sortedCandidates = candidatesToUse.sorted { $0.text.count < $1.text.count }

        for candidate in sortedCandidates {
            // Find ALL occurrences of the target text in this candidate
            var searchRange = candidate.text.startIndex ..< candidate.text.endIndex
            var occurrences: [Range<String.Index>] = []

            while let range = candidate.text.range(of: targetText, range: searchRange) {
                occurrences.append(range)
                searchRange = range.upperBound ..< candidate.text.endIndex
            }

            guard !occurrences.isEmpty else { continue }

            Logger.debug("Find child: Candidate element (size \(candidate.text.count)) has \(occurrences.count) occurrence(s)", category: Logger.analysis)

            // If there's only one occurrence, use it
            if occurrences.count == 1 {
                let offset = candidate.text.distance(from: candidate.text.startIndex, to: occurrences[0].lowerBound)
                Logger.trace("Found target text in child element (size \(candidate.text.count)) at offset \(offset)", category: Logger.analysis)

                // Check grapheme vs UTF-16 for the prefix
                let prefixEndIdx = occurrences[0].lowerBound
                let prefixText = String(candidate.text[..<prefixEndIdx])
                let graphemeCount = offset
                let utf16Count = (prefixText as NSString).length

                // ALWAYS log prefix analysis for debugging one-char-off issues
                Logger.debug("Find child: Prefix analysis - graphemes=\(graphemeCount), utf16=\(utf16Count), diff=\(utf16Count - graphemeCount)", category: Logger.analysis)

                // Show last 20 chars of prefix with hex codes to detect invisible chars
                let lastCharsCount = min(20, prefixText.count)
                if lastCharsCount > 0 {
                    let startIdx = prefixText.index(prefixText.endIndex, offsetBy: -lastCharsCount)
                    let lastChars = String(prefixText[startIdx...])
                    let hexCodes = lastChars.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
                    Logger.debug("Find child: Prefix last \(lastCharsCount) chars: '\(lastChars.replacingOccurrences(of: "\n", with: "\\n"))' hex=[\(hexCodes)]", category: Logger.analysis)
                }

                if graphemeCount != utf16Count {
                    Logger.warning("Find child: Prefix grapheme/UTF-16 mismatch! grapheme=\(graphemeCount) vs utf16=\(utf16Count) (diff: \(utf16Count - graphemeCount))", category: Logger.analysis)
                    // Find which characters cause the mismatch
                    for (idx, char) in prefixText.enumerated() {
                        let charUtf16 = String(char).utf16.count
                        if charUtf16 > 1 {
                            Logger.trace("Find child: Multi-UTF16 char at \(idx): '\(char)' (utf16=\(charUtf16))", category: Logger.analysis)
                        }
                    }
                }

                return (element: candidate.element, offset: offset, isRootOnly: isRootOnly)
            }

            // Multiple occurrences: use expectedPosition to disambiguate
            if let expectedPos = expectedPosition {
                // Find the occurrence closest to the expected position
                // We need to find where this child element starts in the overall text
                // For simplicity, check if any occurrence's offset matches expected position
                // or find the occurrence where expected position falls within the child element
                for range in occurrences {
                    let offset = candidate.text.distance(from: candidate.text.startIndex, to: range.lowerBound)
                    // If the expected position could reasonably map to this offset, use it
                    // This is a heuristic: for short texts, the expected position should be close to the offset
                    if expectedPos == offset || (candidate.text.count < 500 && abs(expectedPos - offset) < 5) {
                        Logger.trace("Disambiguated: Found target at offset \(offset) (expected ~\(expectedPos))", category: Logger.analysis)
                        return (element: candidate.element, offset: offset, isRootOnly: isRootOnly)
                    }
                }
                // If no exact match, find closest occurrence
                let closestRange = occurrences.min { range1, range2 in
                    let offset1 = candidate.text.distance(from: candidate.text.startIndex, to: range1.lowerBound)
                    let offset2 = candidate.text.distance(from: candidate.text.startIndex, to: range2.lowerBound)
                    return abs(expectedPos - offset1) < abs(expectedPos - offset2)
                }!
                let offset = candidate.text.distance(from: candidate.text.startIndex, to: closestRange.lowerBound)
                Logger.trace("Closest match: Found target at offset \(offset) (expected \(expectedPos))", category: Logger.analysis)
                return (element: candidate.element, offset: offset, isRootOnly: isRootOnly)
            }

            // No expected position provided, fall back to first occurrence
            let offset = candidate.text.distance(from: candidate.text.startIndex, to: occurrences[0].lowerBound)
            Logger.trace("No position hint, using first occurrence at offset \(offset)", category: Logger.analysis)
            return (element: candidate.element, offset: offset, isRootOnly: isRootOnly)
        }

        // No child element contains the target text.
        // This can happen if text spans multiple child elements (e.g., sentence crosses paragraph boundary).
        // We don't fall back to root element because it doesn't work for Electron apps -
        // they only support selection on individual child text nodes, not the root AXTextArea.
        Logger.debug("Find child: No child element contains the full target text - cannot select", category: Logger.analysis)
        Logger.debug("Find child: Text may span multiple elements or document structure changed", category: Logger.analysis)
        return nil
    }

    /// Collect child text elements for element tree traversal
    /// Now includes depth in candidates to detect root-only scenarios
    func collectTextElements(
        in element: AXUIElement,
        depth: Int,
        maxDepth: Int,
        candidates: inout [(element: AXUIElement, text: String, offset: Int, depth: Int)],
        targetText: String
    ) {
        guard depth < maxDepth else { return }

        var textValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &textValue) == .success,
           let text = textValue as? String
        {
            // Get element role for logging
            var roleRef: CFTypeRef?
            let role: String = if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
                                  let r = roleRef as? String { r } else { "unknown" }

            if text.contains(targetText) {
                // Accept all elements that contain the target text.
                // The caller sorts candidates by text length (smallest first) to prefer
                // the most specific element.
                candidates.append((element: element, text: text, offset: 0, depth: depth))
                Logger.trace("Collect: depth=\(depth), role=\(role), textLen=\(text.count) - ACCEPTED (contains target)", category: Logger.analysis)
            } else if depth > 0, text.count > 50 {
                // Log child elements that DON'T contain the target - helps debug why no match
                // Only log substantial text elements (>50 chars) to reduce noise
                let preview = text.prefix(80).replacingOccurrences(of: "\n", with: "\\n")
                Logger.trace("Collect: depth=\(depth), role=\(role), textLen=\(text.count) - NO MATCH, preview: '\(preview)...'", category: Logger.analysis)
            }
        }

        var childrenValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenValue) == .success,
           let children = childrenValue as? [AXUIElement]
        {
            for child in children.prefix(100) {
                collectTextElements(in: child, depth: depth + 1, maxDepth: maxDepth, candidates: &candidates, targetText: targetText)
            }
        }
    }

    /// Apply text replacement using keyboard simulation (for Electron apps and Terminals)
    /// Flattened async/await implementation for better readability
    @MainActor
    func applyTextReplacementViaKeyboardAsync(for error: GrammarErrorModel, with suggestion: String, element: AXUIElement) async {
        guard let context = monitoredContext else {
            Logger.debug("No context available for keyboard replacement", category: Logger.analysis)
            return
        }

        Logger.debug("Using keyboard simulation for text replacement (app: \(context.applicationName), isBrowser: \(context.isBrowser))", category: Logger.analysis)

        guard let analyzedText = currentErrorSourceStore.sourceText(for: error, among: currentErrors) else {
            Logger.warning("Keyboard replacement: Error is no longer part of the current analysis, aborting", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
            triggerImmediateReanalysis()
            return
        }

        // CRITICAL: Validate error positions against current text before proceeding
        // This catches stale positions that would cause wrong text to be replaced
        var currentTextRef: CFTypeRef?
        let currentTextResult = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &currentTextRef)

        // Track potentially corrected positions for position drift handling
        var correctedStart = error.start
        var correctedEnd = error.end

        guard currentTextResult == .success, let currentText = currentTextRef as? String else {
            Logger.warning("Keyboard replacement: Could not read current text for validation, aborting", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text unavailable - re-analyzing...")
            triggerImmediateReanalysis()
            return
        }

        let appBehavior = AppBehaviorRegistry.shared.behavior(for: context.bundleIdentifier)
        if appBehavior.requiresUnchangedTextBeforePaste,
           !currentText.utf16.elementsEqual(analyzedText.utf16)
        {
            SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
            triggerImmediateReanalysis()
            return
        }

        let scalarCount = currentText.unicodeScalars.count
        if error.end > scalarCount {
            Logger.warning("Keyboard replacement: Stale error positions \(error.start)-\(error.end) exceed text length \(scalarCount)", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text has changed - re-analyzing...")

            // Trigger immediate re-analysis to restore overlays with updated errors
            triggerImmediateReanalysis()
            return
        }

        switch ReplacementTextMatcher.resolveRange(in: currentText, analyzedText: analyzedText, for: error) {
        case let .matched(range):
            correctedStart = range.lowerBound
            correctedEnd = range.upperBound
            if range != error.start ..< error.end {
                Logger.info("Keyboard replacement: Position drift corrected: \(error.start)-\(error.end) -> \(range.lowerBound)-\(range.upperBound)", category: Logger.analysis)
            }

        case let .ambiguous(matches):
            Logger.warning("Keyboard replacement: Position drift is ambiguous near \(error.start) (\(matches.count) matches), aborting", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
            triggerImmediateReanalysis()
            return

        case .notFound:
            Logger.warning("Keyboard replacement: Could not verify the expected text near position \(error.start), aborting", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Selection error - please try again")
            triggerImmediateReanalysis()
            return

        case .unavailable:
            Logger.warning("Keyboard replacement: Could not validate the analyzed text at position \(error.start), aborting", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
            triggerImmediateReanalysis()
            return
        }

        // Select the validated occurrence when the same word appears twice in an iWork editor.
        if appBehavior.knownQuirks.contains(.requiresDocumentLayoutAncestor) {
            _ = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            guard let range = TextIndexConverter.scalarRangeToUTF16CFRange(
                start: correctedStart, end: correctedEnd, in: currentText
            ), AccessibilityBridge.setSelectedTextRange(element, location: range.location, length: range.length) else {
                triggerImmediateReanalysis()
                return
            }
            await performClipboardReplacement(
                suggestion: suggestion, currentError: error, context: context, usesFocusPasteReplacement: true
            ) {
                !Task.isCancelled && self.matchesPasteTarget(
                    element, context: context, source: currentText,
                    range: NSRange(location: range.location, length: range.length)
                )
            }
            return
        }

        // SPECIAL HANDLING FOR APPLE MAIL (uses WebKit's AXReplaceRangeWithText API)
        if appBehavior.knownQuirks.contains(.usesMailReplaceRangeAPI) {
            guard let utf16Range = TextIndexConverter.scalarRangeToUTF16CFRange(
                start: correctedStart,
                end: correctedEnd,
                in: currentText
            ) else {
                Logger.warning("Mail replacement: Could not convert the validated range to UTF-16, aborting", category: Logger.analysis)
                SuggestionPopover.shared.showStatusMessage("Text changed - re-analyzing...")
                triggerImmediateReanalysis()
                return
            }
            await applyMailTextReplacementAsync(
                for: error,
                with: suggestion,
                element: element,
                resolvedRange: correctedStart ..< correctedEnd,
                utf16Range: utf16Range
            )
            return
        }

        // SLACK: Try format-preserving replacement first (preserves bold, italic, code, etc.)
        if appBehavior.knownQuirks.contains(.hasSlackFormatPreservingReplacement) {
            if let slackParser = contentParserFactory.parser(for: context.bundleIdentifier) as? SlackContentParser {
                // Get current text for the replacement
                var textRef: CFTypeRef?
                let textResult = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &textRef)
                let currentText = (textResult == .success) ? (textRef as? String) ?? "" : ""

                // Log if using corrected positions
                if correctedStart != error.start || correctedEnd != error.end {
                    Logger.info("Slack: Using drift-corrected positions \(correctedStart)-\(correctedEnd) (original: \(error.start)-\(error.end))", category: Logger.analysis)
                }
                Logger.info("Slack: Attempting format-preserving replacement (\(suggestion.count) chars)", category: Logger.analysis)

                // Use corrected positions for the replacement
                let result = await slackParser.applyFormatPreservingReplacement(
                    errorStart: correctedStart,
                    errorEnd: correctedEnd,
                    originalText: currentText,
                    suggestion: suggestion,
                    element: element
                )

                switch result {
                case .success:
                    Logger.info("Slack: Format-preserving replacement succeeded", category: Logger.analysis)
                    statistics.recordSuggestionApplied(category: error.category)
                    // For format-preserving replacement, we know exactly what changed.
                    // Don't do full re-analysis - just clear position cache and adjust errors.
                    // Full re-analysis would clear currentErrors and break popover/highlight sync.
                    positionResolver.clearCache()
                    let lengthDelta = suggestion.count - (correctedEnd - correctedStart)
                    // CRITICAL: Set lastReplacementTime to enable grace period
                    // Without this, isInReplacementMode returns false after isApplyingReplacement clears,
                    // allowing AX notifications to trigger re-analysis with stale error positions
                    lastReplacementTime = Date()
                    // Reset typing detector so underlines show immediately after replacement
                    // (paste triggers text change which sets isCurrentlyTyping=true)
                    TypingDetector.shared.reset()
                    // Create corrected error model for removeErrorAndUpdateUI if positions were adjusted
                    let correctedError = (correctedStart != error.start || correctedEnd != error.end)
                        ? GrammarErrorModel(
                            start: correctedStart,
                            end: correctedEnd,
                            message: error.message,
                            severity: error.severity,
                            category: error.category,
                            lintId: error.lintId,
                            ruleName: error.ruleName,
                            suggestions: error.suggestions
                        )
                        : error
                    removeErrorAndUpdateUI(correctedError, suggestion: suggestion, lengthDelta: lengthDelta)
                    replacementCompletedAt = Date()
                    // Schedule delayed reanalysis to catch any issues, but don't force immediate re-analysis
                    scheduleDelayedReanalysis(startTime: Date())
                    return

                case .fallbackToPlainText:
                    Logger.info("Slack: Format-preserving failed, falling back to plain text replacement", category: Logger.analysis)
                    // Continue to browser replacement below

                case let .failed(reason):
                    Logger.warning("Slack: Format-preserving failed: \(reason), falling back to plain text", category: Logger.analysis)
                    // Continue to browser replacement below
                }
            }
        }

        // Check if app requires browser-style replacement (via quirk or AppRegistry config)
        let appConfig = appRegistry.configuration(for: context.bundleIdentifier)
        let usesBrowserStyleFromConfig = appConfig.features.textReplacementMethod == .browserStyle
        let usesBrowserStyleFromQuirk = appBehavior.knownQuirks.contains(.requiresBrowserStyleReplacement)

        if usesBrowserStyleFromQuirk || usesBrowserStyleFromConfig || context.isBrowser || context.isMacCatalystApp {
            await applyBrowserTextReplacementAsync(for: error, with: suggestion, element: element, context: context)
            return
        }

        // Use standard keyboard navigation for remaining apps
        await applyStandardKeyboardReplacementAsync(for: error, with: suggestion, element: element, context: context)
    }

    /// Apply text replacement for Apple Mail (async version)
    @MainActor
    func applyMailTextReplacementAsync(
        for error: GrammarErrorModel,
        with suggestion: String,
        element: AXUIElement,
        resolvedRange: Range<Int>,
        utf16Range: CFRange
    ) async {
        Logger.debug("Mail text replacement using AXReplaceRangeWithText (async)", category: Logger.analysis)

        lastReplacementTime = Date()

        let currentError = GrammarErrorModel(
            start: resolvedRange.lowerBound,
            end: resolvedRange.upperBound,
            message: error.message,
            severity: error.severity,
            category: error.category,
            lintId: error.lintId,
            ruleName: error.ruleName,
            suggestions: error.suggestions
        )

        let lengthDelta = suggestion.unicodeScalars.count - resolvedRange.count

        // Try the proper WebKit API first
        if MailContentParser.replaceText(
            range: NSRange(location: utf16Range.location, length: utf16Range.length),
            with: suggestion,
            in: element
        ) {
            Logger.info("Mail: AXReplaceRangeWithText succeeded", category: Logger.analysis)
            statistics.recordSuggestionApplied(category: currentError.category)
            invalidateCacheAfterReplacement(at: currentError.start ..< currentError.end)
            removeErrorAndUpdateUI(currentError, suggestion: suggestion, lengthDelta: lengthDelta)
            return
        }

        // Fallback: selection + keyboard typing (preserves formatting)
        // Using keyboard typing instead of paste preserves the formatting of the selected text
        Logger.debug("Mail: AXReplaceRangeWithText failed, falling back to selection + keyboard typing", category: Logger.analysis)
        guard MailContentParser.selectTextForReplacement(utf16Range: utf16Range, in: element) else {
            Logger.warning("Mail: Could not select the validated replacement range, aborting", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Selection unavailable - re-analyzing...")
            triggerImmediateReanalysis()
            return
        }
        guard let context = monitoredContext,
              let source = MailContentParser.exactText(from: element),
              let selection = MailContentParser.selectionSnapshot(in: element),
              let capturedFocus = focusedElement(in: context)
        else {
            SuggestionPopover.shared.showStatusMessage("Selection unavailable - re-analyzing...")
            triggerImmediateReanalysis()
            return
        }
        let typingTarget = MailTypingTarget(
            focusedElement: capturedFocus,
            source: source,
            selection: selection
        )

        // Activate Mail
        if let mailApp = NSRunningApplication(processIdentifier: context.processID),
           mailApp.bundleIdentifier == context.bundleIdentifier
        {
            mailApp.activate()
        }

        try? await Task.sleep(nanoseconds: UInt64(TimingConstants.shortDelay * 1_000_000_000))

        // Type the replacement text directly - this inherits the formatting from the selection
        guard matchesMailTypingTarget(element, target: typingTarget, context: context) else {
            SuggestionPopover.shared.showStatusMessage("Selection changed - please try again")
            triggerImmediateReanalysis()
            return
        }
        typeTextDirectly(suggestion)

        // Wait for typing to complete (longer for longer text)
        let typingDelay = Double(suggestion.count) * 0.01 + 0.1
        try? await Task.sleep(nanoseconds: UInt64(typingDelay * 1_000_000_000))

        statistics.recordSuggestionApplied(category: currentError.category)
        // Follow Slack's pattern: clear cache, reset typing detector, then update UI
        // This ensures underlines and highlight remain visible for the next error
        positionResolver.clearCache()
        TypingDetector.shared.reset()
        removeErrorAndUpdateUI(currentError, suggestion: suggestion, lengthDelta: lengthDelta)

        replacementCompletedAt = Date()
        scheduleDelayedReanalysis(startTime: Date())
    }

    /// Apply style replacement for WebKit-based apps (async version)
    /// Uses MailContentParser for text selection + keyboard typing
    @MainActor
    func applyWebKitStyleReplacementAsync(
        for suggestion: StyleSuggestionModel,
        element: AXUIElement,
        currentText: String,
        adjustedRange: Range<String.Index>,
        startIndex: Int,
        length: Int
    ) async {
        Logger.debug("WebKit style replacement using selection + keyboard", category: Logger.analysis)

        let nsRange = NSRange(location: startIndex, length: length)
        Logger.debug("WebKit style: Selecting range \(nsRange.location)-\(nsRange.location + nsRange.length)", category: Logger.analysis)

        // Select the text using WebKit-compatible selection
        guard MailContentParser.selectTextForReplacement(range: nsRange, in: element),
              let context = monitoredContext,
              let source = MailContentParser.exactText(from: element),
              let selection = MailContentParser.selectionSnapshot(in: element),
              let capturedFocus = focusedElement(in: context)
        else {
            suggestionPopover.showCopyFallback(textToCopy: suggestion.suggestedText)
            return
        }
        let typingTarget = MailTypingTarget(
            focusedElement: capturedFocus,
            source: source,
            selection: selection
        )

        // Activate target app
        if let targetApp = NSRunningApplication(processIdentifier: context.processID),
           targetApp.bundleIdentifier == context.bundleIdentifier
        {
            targetApp.activate()
        }

        try? await Task.sleep(nanoseconds: UInt64(TimingConstants.shortDelay * 1_000_000_000))

        // Type the replacement text
        guard matchesMailTypingTarget(element, target: typingTarget, context: context) else {
            suggestionPopover.showStatusMessage("Selection changed - please try again")
            triggerImmediateReanalysis()
            return
        }
        typeTextDirectly(suggestion.suggestedText)

        // Wait for typing to complete
        let typingDelay = Double(suggestion.suggestedText.count) * 0.01 + 0.1
        try? await Task.sleep(nanoseconds: UInt64(typingDelay * 1_000_000_000))

        Logger.info("WebKit style replacement completed", category: Logger.analysis)

        // Clear manual style check flag
        isManualStyleCheckActive = false

        // Clear grammar errors - positions are now invalid
        currentErrors.removeAll()
        positionResolver.clearCache()

        // Adjust readability positions
        let lengthDelta = suggestion.suggestedText.count - length
        adjustReadabilityPositionsAfterReplacement(
            replacementStart: startIndex,
            replacementEnd: startIndex + length,
            lengthDelta: lengthDelta
        )

        // Remove the applied suggestion
        removeSuggestionFromTracking(suggestion)

        // Redraw underlines
        redrawUnderlinesAfterStyleReplacement(element: element)

        // Invalidate style cache
        styleCache.removeAll()
        styleCacheMetadata.removeAll()

        // Update style analysis source text
        let newText = currentText.replacingCharacters(in: adjustedRange, with: suggestion.suggestedText)
        styleAnalysisSourceText = newText

        // Schedule re-analysis
        schedulePostStyleReplacementAnalysis()
    }

    /// Apply text replacement for browsers, Office, and Catalyst apps (async version)
    @MainActor
    func applyBrowserTextReplacementAsync(for error: GrammarErrorModel, with suggestion: String, element: AXUIElement, context: ApplicationContext) async {
        Logger.debug("Browser text replacement (async) for \(context.applicationName)", category: Logger.analysis)

        lastReplacementTime = Date()

        // Check if app requires focus+paste replacement (Office, Pages, etc.)
        let appBehaviorForReplacement = AppBehaviorRegistry.shared.behavior(for: context.bundleIdentifier)
        let usesOfficeStyleReplacement = appBehaviorForReplacement.knownQuirks.contains(.requiresFocusPasteReplacement)

        // Find error text and position based on app type
        let (errorText, fallbackRange, currentError) = usesOfficeStyleReplacement
            ? findOfficeErrorPosition(error: error, suggestion: suggestion, element: element)
            : findBrowserErrorPosition(error: error)

        let targetText = errorText.isEmpty ? suggestion : errorText

        // Microsoft Office and Pages: use clipboard paste with explicit element focus
        // Direct AX replacement (AXSelectedText) reports success but doesn't actually work
        // We need to: 1) Focus the element, 2) Set selection, 3) Activate app, 4) Paste via keyboard
        if usesOfficeStyleReplacement, let range = fallbackRange {
            Logger.debug("Office-style: Using focused clipboard replacement at \(range.location)-\(range.location + range.length) for \(context.applicationName)", category: Logger.analysis)

            // Step 1: Focus the specific element (Notes area in PowerPoint, document in Word)
            let focusResult = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            if focusResult != .success {
                Logger.debug("Office: Could not focus element (\(focusResult.rawValue))", category: Logger.analysis)
            }

            // Step 2: Set selection range on the element
            var selectionRange = CFRange(location: range.location, length: range.length)
            guard let rangeValue = AXValueCreate(.cfRange, &selectionRange),
                  AXUIElementSetAttributeValue(
                      element,
                      kAXSelectedTextRangeAttribute as CFString,
                      rangeValue
                  ) == .success,
                  let source = extractCurrentText(from: element),
                  let pasteTarget = makePasteSelectionTarget(
                      element: element,
                      source: source,
                      range: NSRange(location: range.location, length: range.length),
                      context: context
                  )
            else {
                Logger.debug("Office: Selection could not be captured for validation", category: Logger.analysis)
                SuggestionPopover.shared.showStatusMessage("Selection changed - please try again")
                return
            }
            Logger.debug("Office: Selection set successfully", category: Logger.analysis)

            // Step 3: Prepare clipboard
            let pasteboard = NSPasteboard.general
            let originalString = pasteboard.string(forType: .string)
            pasteboard.clearContents()
            pasteboard.setString(suggestion, forType: .string)

            // Step 4: Activate the Office app so Cmd+V goes to the right window
            if let targetApp = NSRunningApplication(processIdentifier: context.processID),
               targetApp.bundleIdentifier == context.bundleIdentifier
            {
                targetApp.activate()
                Logger.debug("Office: Activated \(context.applicationName)", category: Logger.analysis)
            }

            // Small delay for activation and selection to take effect
            try? await Task.sleep(nanoseconds: 100_000_000) // 100ms

            // CRITICAL: Verify clipboard still contains our text before pasting
            let currentClipboard = pasteboard.string(forType: .string)
            guard currentClipboard == suggestion,
                  matchesStylePasteTarget(element, selection: pasteTarget, context: context)
            else {
                Logger.error("Office replacement ABORTED: Clipboard or target changed", category: Logger.analysis)
                if let original = originalString {
                    pasteboard.clearContents()
                    pasteboard.setString(original, forType: .string)
                }
                return
            }

            // Step 5: Paste via keyboard
            pressKey(key: VirtualKeyCode.v, flags: .maskCommand, targetPID: context.processID)
            Logger.debug("Office: Pasted via Cmd+V", category: Logger.analysis)

            // Restore clipboard
            try? await Task.sleep(nanoseconds: 100_000_000) // 100ms
            if let original = originalString {
                pasteboard.clearContents()
                pasteboard.setString(original, forType: .string)
            }

            statistics.recordSuggestionApplied(category: currentError.category)
            positionResolver.clearCache()
            let lengthDelta = suggestion.count - (currentError.end - currentError.start)
            removeErrorAndUpdateUI(currentError, suggestion: suggestion, lengthDelta: lengthDelta)
            return
        }

        // Browser editors can stop exposing their focused element while TextWarden's
        // non-activating popover handles the click. Restore host focus before selection.
        if let targetApp = NSRunningApplication(processIdentifier: context.processID),
           targetApp.bundleIdentifier == context.bundleIdentifier
        {
            targetApp.activate()
            _ = AXUIElementSetAttributeValue(
                element,
                kAXFocusedAttribute as CFString,
                kCFBooleanTrue
            )
            let appElement = AXUIElementCreateApplication(context.processID)
            for _ in 0 ..< 10 {
                var focusedElement: CFTypeRef?
                if AXUIElementCopyAttributeValue(
                    appElement,
                    kAXFocusedUIElementAttribute as CFString,
                    &focusedElement
                ) == .success, focusedElement != nil {
                    break
                }
                try? await Task.sleep(
                    nanoseconds: UInt64(TimingConstants.shortDelay * 1_000_000_000)
                )
            }
        }

        var pasteTarget: PasteSelectionTarget?
        let selectionResult = selectTextForReplacement(
            targetText: targetText,
            fallbackRange: fallbackRange,
            element: element,
            context: context,
            pasteTarget: &pasteTarget
        )

        // Handle selection result
        switch selectionResult {
        case .failedRootOnlyUnreliable:
            // Text contains mentions/links that prevent reliable automatic replacement
            // Show copy fallback UI so user can manually copy and paste
            Logger.info("Grammar replacement: Root-only selection unreliable - showing copy fallback UI", category: Logger.analysis)
            SuggestionPopover.shared.showCopyFallback(textToCopy: suggestion)
            return

        case .failed:
            Logger.warning("Selection failed - aborting replacement to prevent text corruption", category: Logger.analysis)
            SuggestionPopover.shared.showStatusMessage("Could not select text - try clicking on the error first")
            return

        case .success:
            break // Continue with paste
        }

        // CRITICAL: ALWAYS validate selection before paste to prevent text corruption
        // This catches position mismatches that would otherwise corrupt the document
        if !targetText.isEmpty {
            // Small delay for selection to take effect
            try? await Task.sleep(nanoseconds: 50_000_000) // 50ms

            // Check if selection matches expected text
            var selectedTextRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedTextRef) == .success,
               let selectedText = selectedTextRef as? String
            {
                if selectedText != targetText {
                    Logger.warning("Selection mismatch at offsets \(currentError.start)–\(currentError.end) (selected length: \(selectedText.utf16.count), expected length: \(targetText.utf16.count))", category: Logger.analysis)

                    // POSITION DRIFT RETRY: Slack and similar apps may have position drift after replacements
                    // where the read API (kAXValueAttribute) and selection API (AXSelectedTextRange) disagree.
                    // Try searching for the target text at nearby positions and retry selection.
                    var retrySucceeded = false
                    let appConfig = AppRegistry.shared.effectiveConfiguration(for: context.bundleIdentifier)

                    if appConfig.features.childElementTraversal {
                        // Get current text and search for targetText
                        var currentTextRef: CFTypeRef?
                        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &currentTextRef) == .success,
                           let currentText = currentTextRef as? String
                        {
                            // Find all occurrences of targetText
                            var searchRange = currentText.startIndex ..< currentText.endIndex
                            var occurrences: [(offset: Int, utf16Offset: Int)] = []

                            while let range = currentText.range(of: targetText, range: searchRange) {
                                let graphemeOffset = currentText.distance(from: currentText.startIndex, to: range.lowerBound)
                                let utf16Range = TextIndexConverter.graphemeToUTF16Range(
                                    NSRange(location: graphemeOffset, length: targetText.count),
                                    in: currentText
                                )
                                occurrences.append((offset: graphemeOffset, utf16Offset: utf16Range.location))
                                searchRange = range.upperBound ..< currentText.endIndex
                            }

                            Logger.debug("Position drift retry: Found \(occurrences.count) occurrence(s)", category: Logger.analysis)

                            // Try each occurrence with offset adjustment
                            for (idx, occurrence) in occurrences.enumerated() {
                                // Try positions around each occurrence (the mismatch is usually ±1-2)
                                for offsetAdjust in [-2, -1, 1, 2, 0] {
                                    let tryOffset = occurrence.utf16Offset + offsetAdjust
                                    guard tryOffset >= 0 else { continue }

                                    var tryRange = CFRange(location: tryOffset, length: targetText.utf16.count)
                                    guard let tryRangeValue = AXValueCreate(.cfRange, &tryRange) else { continue }

                                    let selectResult = AXUIElementSetAttributeValue(
                                        element,
                                        kAXSelectedTextRangeAttribute as CFString,
                                        tryRangeValue
                                    )

                                    if selectResult == .success {
                                        // Check if this selection is correct
                                        try? await Task.sleep(nanoseconds: 30_000_000) // 30ms
                                        var retrySelectedRef: CFTypeRef?
                                        if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &retrySelectedRef) == .success,
                                           let retrySelectedText = retrySelectedRef as? String,
                                           retrySelectedText == targetText
                                        {
                                            Logger.info("Position drift retry SUCCEEDED: occurrence \(idx), offset adjust \(offsetAdjust), UTF-16 position \(tryOffset)", category: Logger.analysis)
                                            retrySucceeded = true
                                            break
                                        }
                                    }
                                }
                                if retrySucceeded { break }
                            }
                        }
                    }

                    if !retrySucceeded {
                        Logger.error("Paste cancelled after selection verification failed", category: Logger.analysis)
                        SuggestionPopover.shared.showStatusMessage("Selection error - please try again")
                        triggerImmediateReanalysis()
                        return
                    }
                } else {
                    Logger.debug("Selection validated (\(targetText.utf16.count) UTF-16 units)", category: Logger.analysis)
                }
            } else {
                // For apps that don't support AXSelectedText, only abort if they have the quirk
                if appBehaviorForReplacement.knownQuirks.contains(.requiresSelectionValidationBeforePaste) ||
                    appBehaviorForReplacement.knownQuirks.contains(.requiresBrowserStyleReplacement)
                {
                    Logger.warning("Could not validate selection - aborting to prevent wrong placement", category: Logger.analysis)
                    SuggestionPopover.shared.showStatusMessage("Scroll to see this error first")
                    return
                }
                Logger.debug("Selection validation skipped (AXSelectedText not available)", category: Logger.analysis)
            }
        }

        await performClipboardReplacement(
            suggestion: suggestion,
            currentError: currentError,
            context: context,
            usesFocusPasteReplacement: usesOfficeStyleReplacement,
            validateSelection: {
                guard !Task.isCancelled, let target = pasteTarget else { return false }
                return matchesStylePasteTarget(element, selection: target, context: context)
            }
        )
    }

    private func matchesPasteTarget(
        _ element: AXUIElement,
        context: ApplicationContext,
        source: String,
        range: NSRange
    ) -> Bool {
        guard monitoredContext == context, let editor = textMonitor.monitoredElement, CFEqual(editor, element),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == context.processID,
              let liveText = extractTextSynchronously(from: element), liveText.utf16.elementsEqual(source.utf16),
              let selection = AccessibilityBridge.getSelectedTextRange(element),
              selection.location == range.location, selection.length == range.length,
              AccessibilityBridge.isFocusedElement(element, in: context) == true
        else { return false }
        guard monitoredContext == context,
              let finalEditor = textMonitor.monitoredElement, CFEqual(finalEditor, element),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == context.processID
        else { return false }
        return AccessibilityBridge.isFocusedElement(element, in: context) == true
    }

    private func makePasteSelectionTarget(
        element: AXUIElement,
        source: String,
        range: NSRange,
        context: ApplicationContext
    ) -> PasteSelectionTarget? {
        guard let capturedFocus = focusedElement(in: context) else { return nil }
        return PasteSelectionTarget(
            element: element,
            focusedElement: capturedFocus,
            source: source,
            range: range
        )
    }

    private func focusedElement(in context: ApplicationContext) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(context.processID)
        var focusedElementRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
                  appElement,
                  kAXFocusedUIElementAttribute as CFString,
                  &focusedElementRef
              ) == .success,
              let focusedElementRef,
              CFGetTypeID(focusedElementRef) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeBitCast(focusedElementRef, to: AXUIElement.self)
    }

    private func matchesStylePasteTarget(
        _ monitoredElement: AXUIElement,
        selection: PasteSelectionTarget,
        context: ApplicationContext
    ) -> Bool {
        let appElement = AXUIElementCreateApplication(context.processID)
        var focusedElementRef: CFTypeRef?
        var liveTextRef: CFTypeRef?
        guard monitoredContext == context,
              let editor = textMonitor.monitoredElement, CFEqual(editor, monitoredElement),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == context.processID,
              AXUIElementCopyAttributeValue(
                  appElement,
                  kAXFocusedUIElementAttribute as CFString,
                  &focusedElementRef
              ) == .success,
              let focusedElementRef,
              CFGetTypeID(focusedElementRef) == AXUIElementGetTypeID(),
              CFEqual(unsafeBitCast(focusedElementRef, to: AXUIElement.self), selection.focusedElement),
              AXUIElementCopyAttributeValue(
                  selection.element,
                  kAXValueAttribute as CFString,
                  &liveTextRef
              ) == .success,
              let liveText = liveTextRef as? String,
              liveText.utf16.elementsEqual(selection.source.utf16),
              let liveRange = AccessibilityBridge.getSelectedTextRange(selection.element),
              liveRange.location == selection.range.location,
              liveRange.length == selection.range.length
        else { return false }
        guard monitoredContext == context,
              let finalEditor = textMonitor.monitoredElement, CFEqual(finalEditor, monitoredElement),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == context.processID,
              let liveFocus = focusedElement(in: context)
        else { return false }
        return CFEqual(liveFocus, selection.focusedElement)
    }

    private func matchesMailTypingTarget(
        _ element: AXUIElement,
        target: MailTypingTarget,
        context: ApplicationContext
    ) -> Bool {
        guard monitoredContext == context,
              let editor = textMonitor.monitoredElement, CFEqual(editor, element),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == context.processID,
              let liveFocus = focusedElement(in: context), CFEqual(liveFocus, target.focusedElement),
              let liveSource = MailContentParser.exactText(from: element),
              liveSource.utf16.elementsEqual(target.source.utf16),
              let liveSelection = MailContentParser.selectionSnapshot(in: element),
              target.selection.matches(liveSelection)
        else { return false }
        guard monitoredContext == context,
              let finalEditor = textMonitor.monitoredElement, CFEqual(finalEditor, element),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == context.processID,
              let finalFocus = focusedElement(in: context)
        else { return false }
        return CFEqual(finalFocus, target.focusedElement)
    }

    /// Find error position in Microsoft Office documents using UTF-16 search
    private func findOfficeErrorPosition(error: GrammarErrorModel, suggestion: String, element: AXUIElement) -> (errorText: String, fallbackRange: CFRange?, currentError: GrammarErrorModel) {
        // Get live text from document
        var liveTextRef: CFTypeRef?
        var liveText = ""
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &liveTextRef) == .success,
           let text = liveTextRef as? String
        {
            liveText = text
        }

        // Primary strategy: Extract exact error text from cached content using Harper's positions
        // This is the most reliable approach because it uses the precise error location
        let cachedText = lastAnalyzedText.isEmpty ? (currentSegment?.content ?? "") : lastAnalyzedText
        let scalarCount = cachedText.unicodeScalars.count

        if !cachedText.isEmpty, error.start < scalarCount, error.end <= scalarCount,
           let startIdx = TextIndexConverter.scalarIndexToStringIndex(error.start, in: cachedText),
           let endIdx = TextIndexConverter.scalarIndexToStringIndex(error.end, in: cachedText)
        {
            let errorText = String(cachedText[startIdx ..< endIdx])
            Logger.debug("Office: Looking for error text (\(errorText.count) chars) in live document", category: Logger.analysis)

            // Find this exact error text in the live document
            if let exactRange = liveText.range(of: errorText) {
                let start = utf16Offset(of: exactRange.lowerBound, in: liveText)
                let range = CFRange(location: start, length: errorText.utf16.count)
                Logger.debug("Office: Found error at UTF-16 position \(start)", category: Logger.analysis)
                return (errorText, range, error)
            }
        }

        // Fallback: use error positions directly (may be inaccurate if text changed)
        Logger.debug("Office: Falling back to direct position \(error.start)-\(error.end)", category: Logger.analysis)
        return (suggestion, CFRange(location: error.start, length: error.end - error.start), error)
    }

    /// Find error position for browsers and standard apps
    /// Returns: (errorText, fallbackRange, currentError)
    /// - errorText: The actual error text to replace
    /// - fallbackRange: Position of error (always provided for single-char errors to enable context lookup)
    private func findBrowserErrorPosition(error: GrammarErrorModel) -> (errorText: String, fallbackRange: CFRange?, currentError: GrammarErrorModel) {
        // Match by position first (most reliable), then fall back to message/lintId matching
        let currentError = currentErrors.first { err in
            err.start == error.start && err.end == error.end
        } ?? currentErrors.first { err in
            err.message == error.message && err.lintId == error.lintId && err.category == error.category
        } ?? error

        // CRITICAL: Get CURRENT text from the element, not cached text
        // The cached lastAnalyzedText can become stale when re-analysis runs during replacement mode
        // (lastAnalyzedText is updated but currentErrors is not, causing position mismatch)
        var currentTextFromElement: String?
        if let element = textMonitor.monitoredElement {
            var textRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &textRef) == .success,
               let text = textRef as? String
            {
                currentTextFromElement = text
            }
        }

        // Use current text if available, otherwise fall back to cached
        let cachedText = lastAnalyzedText.isEmpty ? (currentSegment?.content ?? previousText) : lastAnalyzedText
        let textForExtraction = currentTextFromElement ?? cachedText

        // CRITICAL: Detect stale positions by comparing current text length with error bounds
        // If error positions are out of bounds for current text, the errors are stale
        let scalarCount = textForExtraction.unicodeScalars.count
        if currentError.end > scalarCount {
            Logger.warning("Browser position: Error positions (\(currentError.start)-\(currentError.end)) exceed current text length (\(scalarCount)) - positions are stale", category: Logger.analysis)
            // Return empty text to signal that selection should search for text instead
            let fallbackRange = CFRange(location: currentError.start, length: currentError.end - currentError.start)
            return ("", fallbackRange, currentError)
        }

        if !textForExtraction.isEmpty, currentError.start < scalarCount, currentError.end <= scalarCount,
           let startIdx = TextIndexConverter.scalarIndexToStringIndex(currentError.start, in: textForExtraction),
           let endIdx = TextIndexConverter.scalarIndexToStringIndex(currentError.end, in: textForExtraction)
        {
            let errorText = String(textForExtraction[startIdx ..< endIdx])

            // CRITICAL: Validate extracted text looks reasonable
            // If the extracted text is significantly different from expected (wrong length or garbage),
            // positions may be stale due to text changes during replacement mode
            let expectedLength = currentError.end - currentError.start
            if errorText.unicodeScalars.count != expectedLength {
                Logger.warning("Browser position: Extracted text length (\(errorText.unicodeScalars.count)) doesn't match expected (\(expectedLength)) - positions may be stale", category: Logger.analysis)
            }

            // ALWAYS provide the fallback range with the error's position
            // This is critical for disambiguation when there are multiple occurrences of the same text
            let fallbackRange = CFRange(location: currentError.start, length: currentError.end - currentError.start)
            Logger.debug("Browser position: Error at position \(currentError.start)-\(currentError.end)", category: Logger.analysis)
            return (errorText, fallbackRange, currentError)
        } else {
            let fallbackRange = CFRange(location: currentError.start, length: currentError.end - currentError.start)
            return ("", fallbackRange, currentError)
        }
    }

    /// For single-character errors, find expanded context for disambiguation but return offset within that context
    /// Returns: (contextText, offsetWithinContext) or nil if not applicable
    private func findSingleCharErrorContext(error: GrammarErrorModel, in text: String) -> (context: String, offset: Int)? {
        let errorLength = error.end - error.start
        guard errorLength == 1 else { return nil }

        let scalarCount = text.unicodeScalars.count
        guard error.start < scalarCount, error.end <= scalarCount else {
            Logger.debug("findSingleCharErrorContext: Error position \(error.start)-\(error.end) outside text bounds (\(scalarCount) scalars)", category: Logger.analysis)
            return nil
        }

        guard let errorIdx = TextIndexConverter.scalarIndexToStringIndex(error.start, in: text) else {
            Logger.debug("findSingleCharErrorContext: Failed to convert scalar index \(error.start) to string index", category: Logger.analysis)
            return nil
        }

        let char = text[errorIdx]
        guard char.isWhitespace || char.isPunctuation else { return nil }

        // Find word boundaries around the error
        var expandedStart = error.start
        var expandedEnd = error.end

        // Scan backward for word start
        if expandedStart > 0 {
            guard let idx = TextIndexConverter.scalarIndexToStringIndex(expandedStart - 1, in: text) else {
                Logger.debug("findSingleCharErrorContext: Failed to convert backward scan index \(expandedStart - 1)", category: Logger.analysis)
                return nil
            }
            var searchIdx = idx
            while searchIdx >= text.startIndex {
                let c = text[searchIdx]
                if c.isWhitespace || c.isNewline {
                    let nextIdx = text.index(after: searchIdx)
                    expandedStart = text.distance(from: text.startIndex, to: nextIdx)
                    break
                }
                expandedStart = text.distance(from: text.startIndex, to: searchIdx)
                if searchIdx == text.startIndex { break }
                searchIdx = text.index(before: searchIdx)
            }
        }

        // Scan forward for word end
        if expandedEnd < scalarCount {
            guard let idx = TextIndexConverter.scalarIndexToStringIndex(expandedEnd, in: text) else {
                Logger.debug("findSingleCharErrorContext: Failed to convert forward scan index \(expandedEnd)", category: Logger.analysis)
                return nil
            }
            var searchIdx = idx
            while searchIdx < text.endIndex {
                let c = text[searchIdx]
                if c.isWhitespace || c.isNewline {
                    expandedEnd = text.distance(from: text.startIndex, to: searchIdx)
                    break
                }
                searchIdx = text.index(after: searchIdx)
                expandedEnd = text.distance(from: text.startIndex, to: searchIdx)
            }
        }

        // Extract context and calculate offset
        guard let startIdx = TextIndexConverter.scalarIndexToStringIndex(expandedStart, in: text),
              let endIdx = TextIndexConverter.scalarIndexToStringIndex(expandedEnd, in: text),
              startIdx < endIdx
        else {
            Logger.debug("findSingleCharErrorContext: Failed to extract context at \(expandedStart)-\(expandedEnd)", category: Logger.analysis)
            return nil
        }

        let contextText = String(text[startIdx ..< endIdx])
        let offsetWithinContext = error.start - expandedStart

        // Only return if we actually expanded
        guard contextText.count > 1 else { return nil }

        return (contextText, offsetWithinContext)
    }

    /// Perform clipboard-based text replacement with activation, paste, and restore
    @MainActor
    private func performClipboardReplacement(
        suggestion: String,
        currentError: GrammarErrorModel,
        context: ApplicationContext,
        usesFocusPasteReplacement: Bool,
        validateSelection: () -> Bool
    ) async {
        // Activate target app
        let targetApp = NSRunningApplication(processIdentifier: context.processID)
        guard targetApp?.bundleIdentifier == context.bundleIdentifier else {
            SuggestionPopover.shared.showStatusMessage("Selection changed - please try again")
            triggerImmediateReanalysis()
            return
        }
        targetApp?.activate()

        try? await Task.sleep(nanoseconds: UInt64(TimingConstants.longDelay * 1_000_000_000))

        // Apps with position 0 paragraph creation bug: use direct typing to avoid it
        // Some Chromium contenteditable apps create new paragraphs when pasting at position 0
        let appBehavior = AppBehaviorRegistry.shared.behavior(for: context.bundleIdentifier)
        if appBehavior.knownQuirks.contains(.requiresDirectTypingAtPosition0), currentError.start == 0 {
            guard validateSelection() else {
                SuggestionPopover.shared.showStatusMessage("Selection changed - please try again")
                triggerImmediateReanalysis()
                return
            }
            Logger.debug("Position 0: Using direct typing to avoid paragraph bug", category: Logger.analysis)
            await performDirectTyping(suggestion: suggestion, currentError: currentError)
            return
        }

        let savedClipboard = ClipboardManager.save()
        let replacementClipboard = ClipboardManager.setForReplacement(suggestion, savedState: savedClipboard)
        defer { ClipboardManager.restore(replacementClipboard) }

        // Try menu paste first (unless skipped for Catalyst/focus-paste apps)
        var pasteSucceeded = false
        let skipMenuPaste = context.isBrowser || context.isMacCatalystApp || usesFocusPasteReplacement

        if !skipMenuPaste {
            let appElement = AXUIElementCreateApplication(context.processID)
            if let pasteMenuItem = findPasteMenuItem(in: appElement) {
                guard validateSelection(), ClipboardManager.currentText() == suggestion else {
                    SuggestionPopover.shared.showStatusMessage("Selection changed - please try again")
                    triggerImmediateReanalysis()
                    return
                }
                if AXUIElementPerformAction(pasteMenuItem, kAXPressAction as CFString) == .success {
                    pasteSucceeded = true
                    Logger.debug("Pasted via menu action", category: Logger.analysis)
                }
            }
        }

        // Keyboard fallback if menu failed
        let delay = context.keyboardOperationDelay
        let pasteCompleteDelay: TimeInterval
        if !pasteSucceeded {
            pasteCompleteDelay = delay + 0.1
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))

            // CRITICAL: Verify clipboard still contains our text before pasting
            guard validateSelection(), ClipboardManager.currentText() == suggestion else {
                SuggestionPopover.shared.showStatusMessage("Selection changed - please try again")
                triggerImmediateReanalysis()
                return
            }

            pressKey(key: VirtualKeyCode.v, flags: .maskCommand, targetPID: context.processID)
            Logger.debug("Pasted via Cmd+V fallback", category: Logger.analysis)
        } else {
            pasteCompleteDelay = 0.1
        }

        try? await Task.sleep(nanoseconds: UInt64((pasteCompleteDelay + 0.15) * 1_000_000_000))

        statistics.recordSuggestionApplied(category: currentError.category)
        if usesFocusPasteReplacement {
            // Re-read the cell or document so identical findings elsewhere keep their underlines.
            positionResolver.clearCache()
            triggerImmediateReanalysis(keepingCurrentErrors: true)
        } else {
            let lengthDelta = suggestion.count - (currentError.end - currentError.start)
            removeErrorAndUpdateUI(currentError, suggestion: suggestion, lengthDelta: lengthDelta)
            invalidateCacheAfterReplacement(at: currentError.start ..< currentError.end)
        }

        Logger.debug("Browser text replacement complete", category: Logger.analysis)
    }

    /// Handle apps that explicitly require direct keyboard typing instead of clipboard paste.
    @MainActor
    private func performDirectTyping(suggestion: String, currentError: GrammarErrorModel) async {
        Logger.debug("Using direct keyboard typing", category: Logger.analysis)
        typeTextDirectly(suggestion)

        let typingDelay = Double(suggestion.count) * 0.01 + 0.1
        try? await Task.sleep(nanoseconds: UInt64(typingDelay * 1_000_000_000))

        statistics.recordSuggestionApplied(category: currentError.category)
        invalidateCacheAfterReplacement(at: currentError.start ..< currentError.end)
        let lengthDelta = suggestion.count - (currentError.end - currentError.start)
        removeErrorAndUpdateUI(currentError, suggestion: suggestion, lengthDelta: lengthDelta)
    }

    /// Convert String.Index to UTF-16 offset
    private func utf16Offset(of index: String.Index, in string: String) -> Int {
        string.utf16.distance(from: string.utf16.startIndex, to: index)
    }

    /// Standard keyboard-based text replacement (async version)
    @MainActor
    private func applyStandardKeyboardReplacementAsync(for error: GrammarErrorModel, with suggestion: String, element: AXUIElement, context: ApplicationContext) async {
        guard let app = NSRunningApplication(processIdentifier: context.processID),
              let initialFocus = focusedElement(in: context)
        else { return }
        app.activate()

        func stillFocused() -> Bool {
            guard !Task.isCancelled, monitoredContext == context,
                  let editor = textMonitor.monitoredElement, CFEqual(editor, element),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == context.processID,
                  let focus = focusedElement(in: context)
            else { return false }
            return CFEqual(focus, initialFocus)
        }

        let delay = context.keyboardOperationDelay
        try? await Task.sleep(nanoseconds: UInt64(TimingConstants.keyboardActivationDelay * 1_000_000_000))
        guard stillFocused() else { return }
        pressKey(key: 123, flags: .maskCommand, targetPID: context.processID)
        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))

        for (count, flags) in [(error.start, CGEventFlags()), (error.end - error.start, CGEventFlags.maskShift)] {
            for _ in 0 ..< max(0, count) {
                guard stillFocused() else { return }
                pressKey(key: 124, flags: flags, targetPID: context.processID)
                try? await Task.sleep(nanoseconds: UInt64(TimingConstants.arrowKeyDelay * 1_000_000_000))
            }
        }

        guard stillFocused() else { return }
        let clipboard = ClipboardManager.setForReplacement(suggestion, savedState: ClipboardManager.save())
        guard stillFocused(), ClipboardManager.currentText() == suggestion else {
            ClipboardManager.restore(clipboard)
            return
        }
        pressKey(key: VirtualKeyCode.v, flags: .maskCommand, targetPID: context.processID)
        ClipboardManager.restoreAfterDelay(clipboard, delay: TimingConstants.hoverDelay)

        Logger.debug("Keyboard-based text replacement complete", category: Logger.analysis)

        // Record statistics and update UI
        statistics.recordSuggestionApplied(category: error.category)
        invalidateCacheAfterReplacement(at: error.start ..< error.end)
        let lengthDelta = suggestion.count - (error.end - error.start)
        removeErrorAndUpdateUI(error, suggestion: suggestion, lengthDelta: lengthDelta)
    }

    /// Try to replace text using AX API selection (for Terminal)
    /// Returns true if successful, false if needs to fall back to keyboard simulation
    func tryAXSelectionReplacement(element: AXUIElement, start: Int, end: Int, suggestion: String, error _: GrammarErrorModel) -> Bool {
        Logger.debug("Attempting AX API selection-based replacement for range \(start)-\(end)", category: Logger.analysis)

        // Read the original text before modification (verify we can access the element)
        var textValue: CFTypeRef?
        let getTextResult = AXUIElementCopyAttributeValue(
            element,
            kAXValueAttribute as CFString,
            &textValue
        )

        if getTextResult != .success || textValue as? String == nil {
            Logger.debug("Failed to read original text for verification", category: Logger.analysis)
            return false
        }

        // Step 1: Set the selection range to the error range
        var selectionRange = CFRange(location: start, length: end - start)
        guard let rangeValue = AXValueCreate(.cfRange, &selectionRange) else {
            Logger.debug("AXValueCreate failed for selection range", category: Logger.analysis)
            return false
        }

        let setRangeResult = AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            rangeValue
        )

        if setRangeResult != .success {
            Logger.debug("Failed to set AXSelectedTextRange: error \(setRangeResult.rawValue)", category: Logger.analysis)
            return false
        }

        Logger.debug("AX API accepted selection range \(start)-\(end)", category: Logger.analysis)

        // Step 2: Replace the selected text with the suggestion
        let setTextResult = AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            suggestion as CFTypeRef
        )

        if setTextResult != .success {
            Logger.debug("Failed to set AXSelectedText: error \(setTextResult.rawValue)", category: Logger.analysis)
            return false
        }

        // DON'T try to set the text via AX API - Terminal.app's implementation is broken
        // Selection worked - caller will handle paste after activating Terminal
        Logger.debug("AX API selection successful at \(start)-\(end), returning for paste", category: Logger.analysis)

        return true // Success - selection is set, caller will paste
    }

    /// Send multiple arrow keys with delay between each (async version)
    func sendArrowKeysAsync(count: Int, keyCode: CGKeyCode, flags: CGEventFlags, delay: TimeInterval) async {
        guard count > 0 else { return }

        for i in 0 ..< count {
            pressKey(key: keyCode, flags: flags)

            // Add delay between keys (except after the last one)
            if i < count - 1 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    /// Send multiple arrow keys with delay between each (legacy completion handler)
    func sendArrowKeys(count: Int, keyCode: CGKeyCode, flags: CGEventFlags, delay: TimeInterval, completion: @escaping () -> Void) {
        Task { @MainActor in
            await self.sendArrowKeysAsync(count: count, keyCode: keyCode, flags: flags, delay: delay)
            completion()
        }
    }

    /// Simulate a key press event via CGEventPost
    ///
    /// This function sends keyboard events to the frontmost application using the
    /// CoreGraphics event system. Requires Accessibility permission.
    ///
    /// - Parameters:
    ///   - key: Virtual key code (use VirtualKeyCode constants)
    ///   - flags: Modifier flags (e.g., .maskControl, .maskCommand)
    ///
    /// - Important: macOS has a bug where Control modifier doesn't work unless
    ///   SecondaryFn flag is also set. This function applies the workaround automatically.
    ///
    /// - Note: This method should only be called after ensuring the target application
    ///   is frontmost, as CGEventPost sends events to the active application.
    func pressKey(key: CGKeyCode, flags: CGEventFlags, withDelay: Bool = true, targetPID: pid_t? = nil) {
        guard let eventSource = CGEventSource(stateID: .hidSystemState) else {
            Logger.debug("Failed to create CGEventSource for key press", category: Logger.analysis)
            return
        }

        // Apply macOS Control modifier bug workaround
        // The Control modifier flag doesn't work in CGEventPost unless you also
        // add SecondaryFn flag. This is a documented macOS bug.
        // Reference: https://stackoverflow.com/questions/27484330/simulate-keypress-using-swift
        var adjustedFlags = flags
        if flags.contains(.maskControl) {
            adjustedFlags.insert(.maskSecondaryFn)
        }

        func post(_ event: CGEvent) {
            if let targetPID {
                event.postToPid(targetPID)
            } else {
                event.post(tap: .cghidEventTap)
            }
        }

        if let keyDown = CGEvent(keyboardEventSource: eventSource, virtualKey: key, keyDown: true) {
            keyDown.flags = adjustedFlags
            post(keyDown)
        }

        if let keyUp = CGEvent(keyboardEventSource: eventSource, virtualKey: key, keyDown: false) {
            keyUp.flags = adjustedFlags
            post(keyUp)
        }

        // Small delay between key events (prevents event ordering issues)
        // Can be disabled for rapid repeated keys (like arrow navigation)
        if withDelay {
            // Keep run loop responsive instead of blocking the thread
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    /// Invalidate cache after text replacement
    func invalidateCacheAfterReplacement(at range: Range<Int>) {
        // Clear position cache - geometry is now stale since text positions shifted
        positionResolver.clearCache()

        let bundleID = monitoredContext?.bundleIdentifier ?? ""
        let appConfig = appRegistry.configuration(for: bundleID)

        // Check if this app requires full re-analysis (Electron, WebKit, browsers)
        // These apps have fragile byte offsets that become invalid when text shifts
        if appConfig.features.requiresFullReanalysisAfterReplacement {
            // IMPORTANT: If we're in replacement mode, removeErrorAndUpdateUI has already:
            // - Removed the fixed error
            // - Adjusted positions of remaining errors
            // - Updated the popover and locked highlight
            // Don't undo that work! Just schedule delayed re-analysis to verify.
            if isInReplacementMode {
                Logger.trace("Cache invalidation: in replacement mode, scheduling delayed re-analysis", category: Logger.analysis)
                if appConfig.features.focusBouncesDuringPaste {
                    scheduleDelayedReanalysis(startTime: Date())
                } else {
                    triggerImmediateReanalysis(keepingCurrentErrors: true)
                }
                return
            }

            Logger.trace("Cache invalidation: full re-analysis required for \(appConfig.displayName)", category: Logger.analysis)
            // Clear ALL errors and force complete re-analysis
            currentErrors.removeAll()
            errorOverlay.hide()
            floatingIndicator.hide()

            // Force fresh analysis by clearing cached text and re-extracting
            previousText = ""
            if let element = textMonitor.monitoredElement {
                Logger.trace("Cache invalidation: extracting text for re-analysis", category: Logger.analysis)
                textMonitor.extractText(from: element)
            } else {
                Logger.debug("Cache invalidation: no monitored element for re-analysis", category: Logger.analysis)
            }
        } else {
            Logger.trace("Cache invalidation: incremental update for native app", category: Logger.analysis)
            // For native apps: Just clear overlapping errors and trigger re-analysis
            currentErrors.removeAll { error in
                let errorRange = error.start ..< error.end
                return errorRange.overlaps(range)
            }

            // Trigger re-analysis
            if let segment = currentSegment {
                analyzeText(segment)
            }
        }
    }

    // MARK: - Fix All Obvious Errors

    /// Apply all single-suggestion fixes at once.
    /// Filters errors to only those with exactly one suggestion (obvious fixes),
    /// then applies them from end to start to avoid position shifts affecting earlier errors.
    /// Returns the number of fixes applied.
    @MainActor
    @discardableResult
    func applyAllSingleSuggestionFixes() async -> Int {
        // Safety check: ensure we have a monitored element
        guard let element = textMonitor.monitoredElement else {
            Logger.debug("Fix all obvious: No monitored element", category: Logger.analysis)
            return 0
        }

        // Safety check: validate that current text matches what we analyzed
        // This prevents applying fixes at wrong positions after app switch/refocus
        var currentTextRef: CFTypeRef?
        let textResult = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &currentTextRef)
        if textResult == .success, let currentText = currentTextRef as? String {
            // Compare with lastAnalyzedText to ensure positions are still valid
            if !lastAnalyzedText.isEmpty, currentText != lastAnalyzedText {
                Logger.warning("Fix all obvious: Text content changed since analysis, skipping to avoid wrong positions", category: Logger.analysis)
                // Trigger re-analysis so errors get updated positions
                textMonitor.extractText(from: element)
                return 0
            }
        }

        // Filter to errors with exactly one suggestion
        let obviousFixes = currentErrors.filter { $0.suggestions.count == 1 }

        guard !obviousFixes.isEmpty else {
            Logger.debug("Fix all obvious: No single-suggestion errors to fix", category: Logger.analysis)
            return 0
        }

        Logger.info("Fix all obvious: Applying \(obviousFixes.count) fixes", category: Logger.analysis)

        // Sort by position descending (end to start) so text shifts don't affect earlier errors
        let sortedFixes = obviousFixes.sorted { $0.start > $1.start }

        // Hide popover during bulk fix
        SuggestionPopover.shared.hide()

        var fixCount = 0

        for error in sortedFixes {
            guard let suggestion = error.suggestions.first else { continue }

            Logger.debug("Fix all obvious: Applying fix at \(error.start)-\(error.end)", category: Logger.analysis)

            // Apply the fix
            await applyTextReplacementAsync(for: error, with: suggestion)
            fixCount += 1

            // Small delay between fixes for reliability (especially for keyboard-based replacements)
            try? await Task.sleep(nanoseconds: 50_000_000) // 50ms
        }

        Logger.info("Fix all obvious: Applied \(fixCount) fixes", category: Logger.analysis)

        return fixCount
    }
}
