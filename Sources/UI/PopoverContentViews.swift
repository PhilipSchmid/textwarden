//
//  PopoverContentViews.swift
//  TextWarden
//
//  SwiftUI content views for the suggestion popover.
//  Includes grammar error context, unified content, and popover layout views.
//

import KeyboardShortcuts
import SwiftUI

// MARK: - Shared Writing Assistant Chrome

struct WritingAssistantHeader: View {
    let title: String
    let accentColor: Color
    let colors: AppColors
    let textSize: CGFloat
    var symbol = "text.badge.checkmark"
    var badge: String?
    var resetAction: (() -> Void)?
    var resetAccessibilityLabel = "Reset"
    let closeAccessibilityLabel: String
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: textSize, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 22, height: 22)
                .background(accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)

            Text(LocalizedStringKey(title))
                .font(.system(size: textSize, weight: .semibold))
                .foregroundColor(colors.textPrimary.opacity(0.9))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            if let badge {
                Text(LocalizedStringKey(badge))
                    .font(.system(size: textSize * 0.88, weight: .medium))
                    .foregroundColor(accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(accentColor.opacity(0.12)))
            }

            if let resetAction {
                Button(action: resetAction) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(colors.textTertiary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help(Text(LocalizedStringKey(resetAccessibilityLabel)))
                .accessibilityLabel(Text(LocalizedStringKey(resetAccessibilityLabel)))
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(colors.textTertiary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(Text(LocalizedStringKey(closeAccessibilityLabel)))
            .accessibilityLabel(Text(LocalizedStringKey(closeAccessibilityLabel)))
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }
}

extension View {
    func writingAssistantSurface(colors: AppColors) -> some View {
        background(colors.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(colors.borderEmphasis.opacity(0.7), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
    }
}

struct GrammarPopoverActions: View {
    let ignoreTitle: String
    let ruleName: String?
    var ignoresWholeRule = false
    let ignore: () -> Void
    let ignoreRule: () -> Void
    var addWord: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            if let addWord {
                Button("Add to dictionary", action: addWord)
            } else {
                Button(LocalizedStringKey(ignoreTitle), action: ignore)
                    .buttonStyle(.accessoryBar)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if addWord != nil || ruleName != nil {
                SuggestionMenuButton(actions: self)
                    .fixedSize()
            }
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
    }
}

struct SuggestionMenuButton: NSViewRepresentable {
    let actions: GrammarPopoverActions

    func makeNSView(context _: Context) -> Button {
        let button = Button(title: DisplayLanguage.formatted("More"), target: nil, action: #selector(Button.openMenu))
        button.target = button
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.bezelStyle = .accessoryBar
        button.showsBorderOnlyWhileMouseInside = true
        button.contentTintColor = .secondaryLabelColor
        button.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        button.imagePosition = .imageTrailing
        button.setAccessibilityLabel(DisplayLanguage.formatted("More suggestion actions"))
        button.setAccessibilityRole(.menuButton)
        return button
    }

    func updateNSView(_ button: Button, context _: Context) {
        button.title = DisplayLanguage.formatted("More")
        button.setAccessibilityLabel(DisplayLanguage.formatted("More suggestion actions"))
        button.actions = actions
    }

    final class Button: NSButton {
        var actions: GrammarPopoverActions?

        func makeMenu() -> NSMenu? {
            guard let actions else { return nil }
            let menu = NSMenu()
            if actions.addWord != nil {
                menu.addItem(withTitle: DisplayLanguage.text(actions.ignoreTitle), action: #selector(ignoreOnce), keyEquivalent: "").target = self
            }
            if let ruleName = actions.ruleName {
                let title = actions.ignoresWholeRule ? "Ignore rule for future checks" : "Ignore future matches like this"
                let command = menu.addItem(withTitle: DisplayLanguage.text(title), action: #selector(ignoreRule), keyEquivalent: "")
                command.target = self
                insertRuleHeader(ruleName, before: command, in: menu)
            }
            return menu
        }

        @objc func openMenu() {
            guard let window, let screen = window.screen, let menu = makeMenu() else { return }
            let trigger = window.convertToScreen(convert(bounds, to: nil))
            let size = menu.size
            let below = trigger.minY - 6
            // When opening upward, keep the commands within reach of the footer button.
            let above = trigger.maxY + 2 + size.height
            let y = below - size.height < screen.visibleFrame.minY && above <= screen.visibleFrame.maxY ? above : below
            let x = userInterfaceLayoutDirection == .rightToLeft ? trigger.minX : trigger.maxX - size.width
            let point = convert(window.convertPoint(fromScreen: NSPoint(x: x, y: y)), from: nil)
            menu.popUp(positioning: nil, at: point, in: self)
        }

        private func insertRuleHeader(_ ruleName: String, before command: NSMenuItem, in menu: NSMenu) {
            // The 310-point Sketch Pad popover has 10-point footer insets on each side.
            let maximumWidth = max(290, menu.size.width)
            let fullTitle = DisplayLanguage.formatted("Rule: \(ruleName)")
            let title = String(fullTitle.map { $0.isNewline || $0 == "\t" ? " " : $0 })
            let header = NSMenuItem.sectionHeader(title: title)
            menu.insertItem(header, at: menu.index(of: command))
            guard menu.size.width > maximumWidth else { return }

            var lowerBound = 0
            var upperBound = title.count
            while lowerBound < upperBound {
                let count = (lowerBound + upperBound + 1) / 2
                header.title = title.prefix(count) + "…"
                if menu.size.width <= maximumWidth {
                    lowerBound = count
                } else {
                    upperBound = count - 1
                }
            }

            header.title = title.prefix(lowerBound).trimmingCharacters(in: .whitespaces) + "…"
            header.toolTip = ruleName
            header.setAccessibilityLabel(fullTitle)
        }

        @objc private func ignoreOnce() {
            actions?.ignore()
        }

        @objc private func ignoreRule() {
            actions?.ignoreRule()
        }
    }
}

struct StyleSuggestionActions: View {
    var isReadability = false
    var isRegenerating = false
    let baseTextSize: CGFloat
    let colors: AppColors
    let accentColor: Color
    let accept: () -> Void
    let reject: (SuggestionRejectionCategory) -> Void
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: accept) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                    Text(isReadability ? "Replace" : "Accept")
                        .font(.system(size: baseTextSize * 0.9, weight: .medium))
                }
                .foregroundColor(accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(accentColor.opacity(0.12))
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(isReadability ? "Replace with the simpler version" : "Accept this suggestion")
            .accessibilityLabel(isReadability ? "Replace with simpler version" : "Accept suggestion")
            Menu {
                ForEach(SuggestionRejectionCategory.allCases, id: \.self) { category in
                    Button(LocalizedStringKey(category.displayName)) {
                        reject(category)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                    Text(isReadability ? "Dismiss" : "Reject")
                        .font(.system(size: baseTextSize * 0.9, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundColor(colors.textSecondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel(isReadability ? "Dismiss clarity suggestion" : "Reject suggestion")

            // Try Another button - regenerate style suggestion
            Button(action: retry) {
                HStack(spacing: 4) {
                    if isRegenerating {
                        ProgressView()
                            .scaleEffect(0.6)
                            .frame(width: 11, height: 11)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    Text(isReadability ? "Try another" : "Retry")
                        .font(.system(size: baseTextSize * 0.9, weight: .medium))
                }
                .foregroundColor(colors.textSecondary)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(isRegenerating)
            .help(isReadability ? "Generate another simpler version" : "Generate alternative suggestion")
            .accessibilityLabel(isReadability ? "Try another simpler version" : "Retry suggestion")
        }
    }
}

// MARK: - Readability Tips Helper

/// Static helper to generate improvement tips based on readability score
/// Used by StylePopoverContentView for readability suggestions
enum ReadabilityTipsHelper {
    /// Get improvement tips based on readability score
    /// Matches the logic in ReadabilityResult.improvementTips
    static func tips(forScore score: Int) -> [String] {
        switch score {
        case 70...:
            [] // Good readability, no tips needed
        case 60 ..< 70:
            [
                DisplayLanguage.formatted("Consider breaking longer sentences into shorter ones"),
                DisplayLanguage.formatted("Replace some complex words with simpler alternatives"),
            ]
        case 50 ..< 60:
            [
                DisplayLanguage.formatted("Use shorter sentences (aim for 15-20 words)"),
                DisplayLanguage.formatted("Replace multi-syllable words where possible"),
                DisplayLanguage.formatted("Break up long paragraphs"),
            ]
        case 30 ..< 50:
            [
                DisplayLanguage.formatted("Significantly shorten your sentences"),
                DisplayLanguage.formatted("Use simpler, everyday vocabulary"),
                DisplayLanguage.formatted("Consider your audience's reading level"),
                DisplayLanguage.formatted("Remove unnecessary jargon"),
            ]
        default:
            [
                DisplayLanguage.formatted("Rewrite using much simpler language"),
                DisplayLanguage.formatted("Keep sentences under 15 words"),
                DisplayLanguage.formatted("Use common, one or two-syllable words"),
                DisplayLanguage.formatted("Consider breaking into multiple shorter pieces"),
            ]
        }
    }
}

// MARK: - Readability Tips Hover View

/// Shows "Readability Tips" row that displays a tooltip popup on hover
/// This avoids expanding/collapsing the main popover which causes layout jumps
struct ExpandableReadabilityTipsView: View {
    let score: Int
    let targetAudience: String?
    let colors: AppColors
    let fontSize: CGFloat

    @State private var isHovering = false

    private var tips: [String] {
        ReadabilityTipsHelper.tips(forScore: score)
    }

    var body: some View {
        // Only show if there are tips to display
        if !tips.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "lightbulb")
                    .font(.system(size: 11))
                    .foregroundColor(isHovering ? colors.textPrimary : colors.textSecondary)

                Text("Readability Tips")
                    .font(.system(size: fontSize, weight: .medium))
                    .foregroundColor(isHovering ? colors.textPrimary : colors.textSecondary)

                Spacer()
            }
            .padding(.top, 4)
            .contentShape(Rectangle())
            .onHover { hovering in
                isHovering = hovering
            }
            .popover(isPresented: $isHovering, arrowEdge: .trailing) {
                ReadabilityTipsPopoverContent(
                    score: score,
                    targetAudience: targetAudience,
                    tips: tips,
                    colors: colors,
                    fontSize: fontSize
                )
            }
        }
    }
}

/// Content for the readability tips popover (shown on hover)
/// Styled to match the main suggestion popover with gradient background
private struct ReadabilityTipsPopoverContent: View {
    let score: Int
    let targetAudience: String?
    let tips: [String]
    let colors: AppColors
    let fontSize: CGFloat

    @ObservedObject private var preferences = UserPreferences.shared
    @Environment(\.colorScheme) private var systemColorScheme

    /// Effective color scheme based on user preference
    private var effectiveColorScheme: ColorScheme {
        switch preferences.overlayTheme {
        case "Light":
            .light
        case "Dark":
            .dark
        default:
            systemColorScheme
        }
    }

    /// Colors for the effective color scheme
    private var themedColors: AppColors {
        AppColors(for: effectiveColorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header
            HStack(spacing: 6) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.yellow)

                Text("Readability Tips")
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundColor(themedColors.textPrimary)
            }

            Divider()
                .background(themedColors.border.opacity(0.3))

            // Target audience info (if available)
            if let audience = targetAudience {
                HStack(spacing: 6) {
                    Image(systemName: "person.2")
                        .font(.system(size: 11))
                        .foregroundColor(themedColors.textSecondary)
                    Text("Target audience: \(DisplayLanguage.text(audience))")
                        .font(.system(size: fontSize * 0.9))
                        .foregroundColor(themedColors.textSecondary)
                }
                .padding(.bottom, 2)
            }

            // Score indicator
            HStack(spacing: 6) {
                Image(systemName: "chart.bar")
                    .font(.system(size: 11))
                    .foregroundColor(themedColors.textSecondary)
                Text("Current score: \(score)")
                    .font(.system(size: fontSize * 0.9))
                    .foregroundColor(themedColors.textSecondary)
            }
            .padding(.bottom, 4)

            // Improvement tips
            Text("How to improve:")
                .font(.system(size: fontSize * 0.9, weight: .medium))
                .foregroundColor(themedColors.textPrimary)

            ForEach(tips, id: \.self) { tip in
                HStack(alignment: .top, spacing: 6) {
                    Text("•")
                        .foregroundColor(themedColors.textSecondary)
                    Text(tip)
                        .font(.system(size: fontSize * 0.9))
                        .foregroundColor(themedColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(width: 280)
        .writingAssistantSurface(colors: themedColors)
        .colorScheme(effectiveColorScheme)
    }
}

// MARK: - Hover Tooltip

/// Custom tooltip modifier for buttons in non-activating panels where .help() doesn't work
struct HoverTooltipModifier: ViewModifier {
    let text: String
    @State private var isHovering = false
    @State private var showTooltip = false
    @State private var hoverTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                isHovering = hovering
                hoverTask?.cancel()

                if hovering {
                    // Show tooltip after delay
                    hoverTask = Task {
                        try? await Task.sleep(nanoseconds: 600_000_000) // 0.6s delay
                        if !Task.isCancelled {
                            await MainActor.run {
                                showTooltip = true
                            }
                        }
                    }
                } else {
                    showTooltip = false
                }
            }
            .overlay(alignment: .top) {
                if showTooltip {
                    TooltipContentView(text: text)
                        .offset(y: -28)
                        .fixedSize()
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                        .zIndex(1000)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: showTooltip)
    }
}

extension View {
    func hoverTooltip(_ text: String) -> some View {
        modifier(HoverTooltipModifier(text: text))
    }
}

// MARK: - Sentence Context View

/// Helper to extract sentence containing error and highlight the error word(s)
struct SentenceContextView: View {
    let sourceText: String
    let error: GrammarErrorModel
    let allErrors: [GrammarErrorModel]
    let colors: AppColors
    let textSize: CGFloat

    /// Maximum word count for sentences (Harper's long sentence threshold is 40)
    private let maxSentenceWords = 40

    /// Check if an error is the current one being displayed
    private func isCurrentError(_ err: GrammarErrorModel) -> Bool {
        err.start == error.start && err.end == error.end && err.lintId == error.lintId
    }

    /// Convert a Unicode scalar index to a String.Index
    /// Harper uses Rust's char indices (Unicode scalar values), but Swift uses grapheme cluster indices.
    /// Emojis like ❗️ are 2 scalars (U+2757 + U+FE0F) but 1 grapheme cluster.
    private func scalarIndexToStringIndex(_ scalarIndex: Int, in string: String) -> String.Index? {
        let scalars = string.unicodeScalars
        var scalarCount = 0
        var currentIndex = string.startIndex

        while currentIndex < string.endIndex {
            if scalarCount == scalarIndex {
                return currentIndex
            }
            // Count how many scalars are in this grapheme cluster
            let nextIndex = string.index(after: currentIndex)
            let scalarStart = currentIndex.samePosition(in: scalars) ?? scalars.startIndex
            let scalarEnd = nextIndex.samePosition(in: scalars) ?? scalars.endIndex
            let scalarsInCluster = scalars.distance(from: scalarStart, to: scalarEnd)
            scalarCount += scalarsInCluster
            currentIndex = nextIndex
        }

        // If scalarIndex equals total scalar count, return endIndex
        if scalarCount == scalarIndex {
            return string.endIndex
        }

        return nil
    }

    /// Get the number of Unicode scalars up to a String.Index
    private func stringIndexToScalarIndex(_ stringIndex: String.Index, in string: String) -> Int {
        let scalars = string.unicodeScalars
        let scalarStart = string.startIndex.samePosition(in: scalars) ?? scalars.startIndex
        let scalarEnd = stringIndex.samePosition(in: scalars) ?? scalars.endIndex
        return scalars.distance(from: scalarStart, to: scalarEnd)
    }

    static func sentenceEnd(in sourceText: String, startingAt startIndex: String.Index) -> String.Index {
        var searchIndex = startIndex
        while searchIndex < sourceText.endIndex {
            let char = sourceText[searchIndex]
            if char == "." || char == "!" || char == "?" {
                let nextIndex = sourceText.index(after: searchIndex)
                if nextIndex == sourceText.endIndex || sourceText[nextIndex].isWhitespace {
                    return nextIndex
                }
            }
            if char.isNewline {
                return searchIndex
            }
            searchIndex = sourceText.index(after: searchIndex)
        }

        return sourceText.endIndex
    }

    /// Extract expected error text from error message (backticks) or suggestions
    private func extractExpectedText(from error: GrammarErrorModel) -> String? {
        // Try to extract from backticks in message (e.g., "Did you mean to spell `staand` this way?")
        let message = error.message
        if let backtickStart = message.firstIndex(of: "`"),
           let backtickEnd = message[message.index(after: backtickStart)...].firstIndex(of: "`")
        {
            let word = String(message[message.index(after: backtickStart) ..< backtickEnd])
            if !word.isEmpty { return word }
        }

        // For errors with length > 0, try to extract from sourceText at the expected position
        // This is a fallback when we can't determine expected text from message
        return nil
    }

    /// Correct error position if it has drifted due to prior text replacements
    /// Returns the corrected (start, end) scalar positions, or original if no drift detected or correction not possible
    private func correctErrorPosition(_ err: GrammarErrorModel, in text: String) -> (start: Int, end: Int) {
        let scalarCount = text.unicodeScalars.count
        guard err.start >= 0, err.end <= scalarCount, err.start < err.end else {
            return (err.start, err.end)
        }

        // Extract text at current position
        let startIdx = text.unicodeScalars.index(text.unicodeScalars.startIndex, offsetBy: err.start)
        let endIdx = text.unicodeScalars.index(text.unicodeScalars.startIndex, offsetBy: err.end)
        let extractedText = String(text.unicodeScalars[startIdx ..< endIdx])

        // Get expected text
        guard let expectedText = extractExpectedText(from: err) else {
            return (err.start, err.end)
        }

        // If extracted matches expected, no drift
        if extractedText == expectedText {
            return (err.start, err.end)
        }

        // Search nearby positions for expected text
        let searchRadius = 5
        let errorLength = err.end - err.start

        for offset in -searchRadius ... searchRadius where offset != 0 {
            let testStart = err.start + offset
            let testEnd = testStart + errorLength
            guard testStart >= 0, testEnd <= scalarCount else { continue }

            let testStartIdx = text.unicodeScalars.index(text.unicodeScalars.startIndex, offsetBy: testStart)
            let testEndIdx = text.unicodeScalars.index(text.unicodeScalars.startIndex, offsetBy: testEnd)
            let testText = String(text.unicodeScalars[testStartIdx ..< testEndIdx])

            if testText == expectedText {
                return (testStart, testEnd)
            }
        }

        // Could not correct - return original
        return (err.start, err.end)
    }

    var body: some View {
        if let sentenceInfo = extractSentenceWithErrors() {
            // Sentence context - no background box, just the text with highlights
            buildHighlightedText(sentenceInfo: sentenceInfo)
                .font(.system(size: textSize))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Sentence info containing the sentence text and error ranges within it
    private struct SentenceInfo {
        let sentence: String
        let sentenceStartScalar: Int // Offset in source text (Unicode scalar index)
        let errorRanges: [(range: Range<String.Index>, category: String, isCurrent: Bool)]
        let isTruncated: Bool
    }

    /// Extract the sentence containing the current error
    private func extractSentenceWithErrors() -> SentenceInfo? {
        // Harper uses Unicode scalar indices, so check against scalar count
        let scalarCount = sourceText.unicodeScalars.count
        guard error.start < scalarCount, error.end <= scalarCount else {
            return nil
        }

        // Convert error.start (scalar index) to String.Index
        guard let errorStartIndex = scalarIndexToStringIndex(error.start, in: sourceText) else {
            return nil
        }

        // Find sentence start by searching backwards for:
        // 1. Sentence terminators: . ! ? followed by space/newline
        // 2. Colon followed by newline (list headers like "Title:")
        // 3. Double newline (paragraph break)
        var sentenceStart = sourceText.startIndex
        var searchIndex = errorStartIndex
        while searchIndex > sourceText.startIndex {
            let prevIndex = sourceText.index(before: searchIndex)
            let char = sourceText[prevIndex]

            // Standard sentence terminators
            if char == "." || char == "!" || char == "?" {
                // Check if this is end of previous sentence (followed by space/newline or at error position)
                if searchIndex == errorStartIndex || sourceText[searchIndex].isWhitespace || sourceText[searchIndex].isNewline {
                    sentenceStart = searchIndex
                    break
                }
            }

            // Colon followed by newline acts as sentence boundary (list headers)
            if char == ":", searchIndex < sourceText.endIndex, sourceText[searchIndex].isNewline {
                sentenceStart = searchIndex
                break
            }

            // Newline acts as sentence boundary when:
            // 1. It's part of a paragraph break (multiple consecutive newlines)
            // 2. It's a line break in a list (followed by list marker)
            if char.isNewline {
                // Check for multiple consecutive newlines (paragraph break)
                // This is especially important for Notion's block-based structure
                if searchIndex < sourceText.endIndex, sourceText[searchIndex].isNewline {
                    // Double newline found - treat as paragraph boundary
                    sentenceStart = searchIndex
                    break
                }

                // Check if this newline starts a new logical sentence (e.g., list item)
                var checkIndex = searchIndex
                // Skip whitespace after newline
                while checkIndex < sourceText.endIndex, sourceText[checkIndex].isWhitespace, !sourceText[checkIndex].isNewline {
                    checkIndex = sourceText.index(after: checkIndex)
                }
                // If followed by list marker or error is on this line, treat newline as boundary
                if checkIndex < sourceText.endIndex {
                    let nextChar = sourceText[checkIndex]
                    let listBullets: Set<Character> = ["•", "◦", "‣", "⁃", "▪", "▸", "►", "○", "■", "□", "●", "-", "*"]
                    if listBullets.contains(nextChar) || nextChar.isNumber {
                        sentenceStart = searchIndex
                        break
                    }
                }
            }

            searchIndex = prevIndex
        }

        // Skip leading whitespace and newlines
        while sentenceStart < sourceText.endIndex,
              sourceText[sentenceStart].isWhitespace || sourceText[sentenceStart].isNewline
        {
            sentenceStart = sourceText.index(after: sentenceStart)
        }

        // Skip list markers (bullets, numbers, etc.) at the start of sentences
        // Common markers: • ◦ ‣ ⁃ ▪ ▸ ► - * followed by whitespace
        // Also numbered lists: 1. 2. a) b) etc.
        if sentenceStart < sourceText.endIndex {
            let char = sourceText[sentenceStart]
            let listBullets: Set<Character> = ["•", "◦", "‣", "⁃", "▪", "▸", "►", "○", "■", "□", "●"]

            if listBullets.contains(char) {
                // Skip bullet and following whitespace
                sentenceStart = sourceText.index(after: sentenceStart)
                while sentenceStart < sourceText.endIndex,
                      sourceText[sentenceStart].isWhitespace
                {
                    sentenceStart = sourceText.index(after: sentenceStart)
                }
            } else if char == "-" || char == "*" {
                // Check if followed by whitespace (list marker) vs part of a word
                let nextIndex = sourceText.index(after: sentenceStart)
                if nextIndex < sourceText.endIndex, sourceText[nextIndex].isWhitespace {
                    sentenceStart = nextIndex
                    while sentenceStart < sourceText.endIndex,
                          sourceText[sentenceStart].isWhitespace
                    {
                        sentenceStart = sourceText.index(after: sentenceStart)
                    }
                }
            } else if char.isNumber {
                // Check for numbered list like "1. " or "1) "
                var checkIndex = sentenceStart
                while checkIndex < sourceText.endIndex, sourceText[checkIndex].isNumber {
                    checkIndex = sourceText.index(after: checkIndex)
                }
                if checkIndex < sourceText.endIndex {
                    let afterNumber = sourceText[checkIndex]
                    if afterNumber == "." || afterNumber == ")" {
                        let afterPunc = sourceText.index(after: checkIndex)
                        if afterPunc < sourceText.endIndex, sourceText[afterPunc].isWhitespace {
                            // This is a numbered list marker, skip it
                            sentenceStart = afterPunc
                            while sentenceStart < sourceText.endIndex,
                                  sourceText[sentenceStart].isWhitespace
                            {
                                sentenceStart = sourceText.index(after: sentenceStart)
                            }
                        }
                    }
                }
            }
        }

        let sentenceEnd = Self.sentenceEnd(in: sourceText, startingAt: errorStartIndex)

        // sentenceStartOffset is in scalar indices (for arithmetic with error.start/end)
        let sentenceStartScalarOffset = stringIndexToScalarIndex(sentenceStart, in: sourceText)
        var sentence = String(sourceText[sentenceStart ..< sentenceEnd])

        // Check if sentence is too long and needs truncation
        let wordCount = sentence.split(separator: " ").count
        var isTruncated = false

        if wordCount > maxSentenceWords {
            // Truncate around the error position (convert scalar offset to grapheme offset for truncation)
            let errorScalarOffsetInSentence = error.start - sentenceStartScalarOffset
            // Convert scalar offset to approximate grapheme offset for truncation (OK to be approximate)
            let approxGraphemeOffset = min(errorScalarOffsetInSentence, sentence.count)
            sentence = truncateSentence(sentence, errorOffset: approxGraphemeOffset)
            isTruncated = true
        }

        // Find all errors in this sentence using scalar indices
        let sentenceEndScalarOffset = stringIndexToScalarIndex(sentenceEnd, in: sourceText)
        let errorsInSentence = allErrors.filter { err in
            err.start >= sentenceStartScalarOffset && err.end <= sentenceEndScalarOffset
        }

        // Build error ranges relative to the sentence
        // Apply position drift correction to handle cases where error positions have drifted
        // due to prior text replacements not being properly reflected in currentErrors
        var errorRanges: [(range: Range<String.Index>, category: String, isCurrent: Bool)] = []
        for err in errorsInSentence {
            // Correct for position drift if needed
            let corrected = correctErrorPosition(err, in: sourceText)

            // Calculate relative scalar indices within the sentence
            let relativeStartScalar = corrected.start - sentenceStartScalarOffset
            let relativeEndScalar = corrected.end - sentenceStartScalarOffset

            guard relativeStartScalar >= 0, relativeEndScalar <= sentence.unicodeScalars.count else {
                continue
            }

            // Convert scalar indices to String.Index using the helper
            if let startIdx = scalarIndexToStringIndex(relativeStartScalar, in: sentence),
               let endIdx = scalarIndexToStringIndex(relativeEndScalar, in: sentence),
               startIdx < endIdx
            {
                errorRanges.append((range: startIdx ..< endIdx, category: err.category, isCurrent: isCurrentError(err)))
            }
        }

        return SentenceInfo(
            sentence: sentence,
            sentenceStartScalar: sentenceStartScalarOffset,
            errorRanges: errorRanges,
            isTruncated: isTruncated
        )
    }

    /// Truncate a long sentence around the error position
    private func truncateSentence(_ sentence: String, errorOffset: Int) -> String {
        let words = sentence.split(separator: " ", omittingEmptySubsequences: false)
        guard words.count > maxSentenceWords else { return sentence }

        // Find which word contains the error
        var charCount = 0
        var errorWordIndex = 0
        for (index, word) in words.enumerated() {
            let wordEnd = charCount + word.count + 1 // +1 for space
            if charCount <= errorOffset, errorOffset < wordEnd {
                errorWordIndex = index
                break
            }
            charCount = wordEnd
        }

        // Show words around the error (about 15 words on each side)
        let contextWords = 15
        let startWord = max(0, errorWordIndex - contextWords)
        let endWord = min(words.count, errorWordIndex + contextWords + 1)

        var result = ""
        if startWord > 0 {
            result += "..."
        }
        result += words[startWord ..< endWord].joined(separator: " ")
        if endWord < words.count {
            result += "..."
        }

        return result
    }

    /// Build the highlighted text view
    @ViewBuilder
    private func buildHighlightedText(sentenceInfo: SentenceInfo) -> some View {
        let sentence = sentenceInfo.sentence

        if sentenceInfo.errorRanges.isEmpty {
            Text(sentence)
                .foregroundColor(colors.textPrimary)
        } else {
            // Build Text with highlights using + concatenation
            buildAttributedTextView(sentence: sentence, errorRanges: sentenceInfo.errorRanges)
        }
    }

    /// Build attributed text with highlighted error words
    /// Current error gets underline + color, other errors get color only (no underline)
    private func buildAttributedTextView(sentence: String, errorRanges: [(range: Range<String.Index>, category: String, isCurrent: Bool)]) -> Text {
        // Sort ranges by start position
        let sortedRanges = errorRanges.sorted { $0.range.lowerBound < $1.range.lowerBound }

        var result = Text("")
        var currentIndex = sentence.startIndex

        for errorRange in sortedRanges {
            // Add text before this error (primary color for good contrast)
            if currentIndex < errorRange.range.lowerBound {
                let beforeText = String(sentence[currentIndex ..< errorRange.range.lowerBound])
                // swiftlint:disable:next shorthand_operator
                result = result + Text(beforeText).foregroundColor(colors.textPrimary)
            }

            // Add highlighted error text
            // Current error: underline + bold + color
            // Other errors: color only (slightly muted) - no underline
            let errorText = String(sentence[errorRange.range])
            let categoryColor = colors.categoryColor(for: errorRange.category)

            if errorRange.isCurrent {
                // Current error - full highlight with underline
                // swiftlint:disable:next shorthand_operator
                result = result + Text(errorText)
                    .foregroundColor(categoryColor)
                    .fontWeight(.semibold)
                    .underline(true, color: categoryColor)
            } else {
                // Other errors in same sentence - color only, no underline
                // swiftlint:disable:next shorthand_operator
                result = result + Text(errorText)
                    .foregroundColor(categoryColor.opacity(0.8))
                    .fontWeight(.medium)
            }

            currentIndex = errorRange.range.upperBound
        }

        // Add remaining text after last error (primary color for good contrast)
        if currentIndex < sentence.endIndex {
            let afterText = String(sentence[currentIndex...])
            // swiftlint:disable:next shorthand_operator
            result = result + Text(afterText).foregroundColor(colors.textPrimary)
        }

        return result
    }
}

struct UnifiedPopoverContentView: View {
    @ObservedObject var popover: SuggestionPopover

    var body: some View {
        // Use rebuildCounter as view identity to force complete re-layout
        // Without this, SwiftUI may cache the LiquidGlass background size
        Group {
            switch popover.mode {
            case .grammarError:
                PopoverContentView(popover: popover)
            case .styleSuggestion:
                StylePopoverContentView(popover: popover)
            }
        }
        .id(popover.rebuildCounter)
    }
}

/// SwiftUI content view for error popover - Compact design with vertical suggestions
struct PopoverContentView: View {
    @ObservedObject var popover: SuggestionPopover
    @ObservedObject var preferences = UserPreferences.shared
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.colorScheme) var systemColorScheme

    /// Effective color scheme based on user preference (overlay theme for popovers)
    private var effectiveColorScheme: ColorScheme {
        switch preferences.overlayTheme {
        case "Light":
            .light
        case "Dark":
            .dark
        default: // "System"
            systemColorScheme
        }
    }

    /// App color scheme
    private var colors: AppColors {
        AppColors(for: effectiveColorScheme)
    }

    /// Base text size from preferences
    private var baseTextSize: CGFloat {
        CGFloat(preferences.suggestionTextSize)
    }

    /// Caption text size (85% of base)
    private var captionTextSize: CGFloat {
        baseTextSize * 0.85
    }

    /// Body text size (100% of base)
    private var bodyTextSize: CGFloat {
        baseTextSize
    }

    /// Check if current error is an AI rephrase suggestion (needs wider popover)
    private var isAIRephraseError: Bool {
        guard let error = popover.currentError else { return false }
        let validSuggestions = error.suggestions.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return error.category == "Readability" && validSuggestions.count == 2
    }

    /// Format category for display (e.g., "Spelling" -> "Spelling mistake")
    private func formatCategory(_ category: String) -> String {
        switch category.lowercased() {
        case "spelling":
            DisplayLanguage.formatted("Spelling mistake")
        case "capitalization":
            DisplayLanguage.formatted("Capitalization")
        case "grammar":
            DisplayLanguage.formatted("Grammar")
        case "wordorder":
            DisplayLanguage.formatted("Word Order")
        case "punctuation":
            DisplayLanguage.formatted("Punctuation")
        case "readability":
            DisplayLanguage.formatted("Readability")
        case "style":
            DisplayLanguage.formatted("Style suggestion")
        default:
            category
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = popover.currentError {
                let validSuggestions = error.suggestions.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let isAIRephrase = error.category == "Readability" && validSuggestions.count == 2
                // Note: AI enhancement for readability errors is disabled, so we don't show loading state
                // Readability errors without suggestions just display the error message like any other error

                WritingAssistantHeader(
                    title: error.lintId.hasPrefix("LanguageTool::") ? "\(formatCategory(error.category)) · LanguageTool" : formatCategory(error.category),
                    accentColor: colors.categoryColor(for: error.category),
                    colors: colors,
                    textSize: captionTextSize,
                    closeAccessibilityLabel: "Close grammar suggestion",
                    onClose: { popover.hide() }
                )

                // Status message (shown when action fails)
                if let statusMessage = popover.statusMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                        Text(statusMessage)
                            .font(.system(size: captionTextSize))
                            .foregroundColor(colors.textSecondary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.orange.opacity(0.1))
                    )
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                }

                if !validSuggestions.isEmpty, !isAIRephrase, !popover.showingCopyFallback,
                   let word = TextIndexConverter.extractErrorText(start: error.start, end: error.end, from: popover.sourceText), !word.isEmpty
                {
                    Text("Replace “\(word)”")
                        .font(.system(size: bodyTextSize, weight: .semibold))
                        .lineLimit(2)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 7)
                }

                // Sentence context (shown when opened from indicator for better context)
                if popover.openedFromIndicator, !popover.sourceText.isEmpty {
                    SentenceContextView(
                        sourceText: popover.sourceText,
                        error: error,
                        allErrors: popover.allErrors,
                        colors: colors,
                        textSize: bodyTextSize
                    )
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                }

                // Warning banner when automatic replacement isn't possible
                if popover.showingCopyFallback {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                            .font(.system(size: baseTextSize * 0.9))

                        Text("Auto-replace unavailable for text with mentions. Copy and paste manually.")
                            .font(.system(size: baseTextSize * 0.8))
                            .foregroundColor(colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.1))
                }

                // Content area
                VStack(alignment: .leading, spacing: 2) {
                    if popover.showingCopyFallback {
                        // Copy fallback mode - show suggestion text (non-interactive) and Copy/Skip buttons
                        if let fallbackText = popover.copyFallbackText {
                            Text(fallbackText)
                                .font(.system(size: bodyTextSize, weight: .medium))
                                .foregroundColor(colors.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                        }

                        HStack(spacing: 8) {
                            Button(action: { popover.performCopyFallback() }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("Copy")
                                        .font(.system(size: baseTextSize * 0.9, weight: .medium))
                                }
                                .foregroundColor(colors.link)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(colors.link.opacity(0.12))
                                )
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .help("Copy suggestion to clipboard")
                            .accessibilityLabel("Copy to clipboard")

                            Button(action: { popover.cancelCopyFallback() }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "forward")
                                        .font(.system(size: 11, weight: .medium))
                                    Text("Skip")
                                        .font(.system(size: baseTextSize * 0.9, weight: .medium))
                                }
                                .foregroundColor(colors.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .help("Skip this suggestion")
                            .accessibilityLabel("Skip suggestion")

                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)

                    } else if isAIRephrase {
                        // AI rephrase - show before/after
                        let originalText = validSuggestions[0]
                        let rephraseText = validSuggestions[1]
                        let shortcutDescription = preferences.keyboardShortcutsEnabled ? KeyboardShortcuts.Name.quickApplyDescription(at: 0) : nil

                        VStack(alignment: .leading, spacing: 6) {
                            Text(originalText)
                                .font(.system(size: bodyTextSize - 1))
                                .foregroundColor(.red.opacity(0.8))
                                .strikethrough(true, color: .red.opacity(0.6))
                                .lineLimit(2)

                            Button(action: { popover.applySuggestion(rephraseText) }) {
                                HStack(spacing: 8) {
                                    Text(rephraseText)
                                        .font(.system(size: bodyTextSize, weight: .medium))
                                        .foregroundColor(colors.primary)
                                        .lineLimit(3)

                                    Spacer()

                                    if let shortcutDescription {
                                        Text(shortcutDescription)
                                            .font(.system(size: captionTextSize - 1, weight: .medium))
                                            .foregroundColor(colors.textTertiary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .help(shortcutDescription.map { "Apply suggestion (\($0))" } ?? "Apply suggestion")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)

                    } else if !validSuggestions.isEmpty {
                        GrammarSuggestionList(suggestions: validSuggestions, colors: colors, textSize: bodyTextSize,
                                              shortcutsEnabled: preferences.keyboardShortcutsEnabled)
                        { choice in
                            guard popover.currentError === error else { return }
                            popover.applySuggestion(choice)
                        }
                        .disabled(popover.isProcessing)
                    } else {
                        // No suggestions - show the error message
                        Text(error.message)
                            .font(.system(size: bodyTextSize - 1))
                            .foregroundColor(colors.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                    }
                }

                // Action bar with secondary actions and navigation
                HStack(spacing: 6) {
                    // Navigation controls - only shown when popover opened from indicator
                    if popover.openedFromIndicator, popover.totalItemCount > 1 {
                        Text("Issue \(popover.unifiedIndex + 1) of \(popover.totalItemCount)")
                            .font(.system(size: captionTextSize - 1, weight: .medium))
                            .foregroundColor(colors.textSecondary.opacity(0.7))

                        HStack(spacing: 2) {
                            Button(action: {
                                Logger.trace("Grammar popover: Previous button clicked", category: Logger.ui)
                                popover.previousUnifiedItem()
                            }) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(colors.textSecondary)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut(.upArrow, modifiers: [])
                            .hoverTooltip("Previous")

                            Button(action: {
                                Logger.trace("Grammar popover: Next button clicked", category: Logger.ui)
                                popover.nextUnifiedItem()
                            }) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(colors.textSecondary)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut(.downArrow, modifiers: [])
                            .hoverTooltip("Next")
                        }
                    }
                    GrammarPopoverActions(
                        ignoreTitle: "Ignore this text", ruleName: error.ruleName, ignoresWholeRule: error.lintId.hasPrefix("LanguageTool::"),
                        ignore: { popover.dismissError(error) },
                        ignoreRule: { popover.ignoreRule(error) },
                        addWord: error.category == "Spelling" ? { popover.addToDictionary(error) } : nil
                    )
                    .disabled(popover.isProcessing)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0,
                        bottomLeadingRadius: 10,
                        bottomTrailingRadius: 10,
                        topTrailingRadius: 0
                    )
                    .fill(colors.backgroundElevated.opacity(0.5))
                )

            } else {
                Text("No errors to display")
                    .foregroundColor(colors.textSecondary)
                    .padding()
                    .accessibilityLabel("No grammar errors to display")
            }
        }
        .writingAssistantSurface(colors: colors)
        .frame(width: popover.openedFromIndicator && !popover.sourceText.isEmpty ? 400 : (isAIRephraseError || popover.showingCopyFallback ? 320 : 310))
        .fixedSize(horizontal: false, vertical: true)
        .colorScheme(effectiveColorScheme)
        .accessibilityElement(children: .contain)
    }

    /// Severity indicator with color
    @ViewBuilder
    private func severityIndicator(for severity: GrammarErrorSeverity) -> some View {
        let (color, icon) = severityStyle(for: severity)

        Image(systemName: icon)
            .foregroundColor(color)
            .font(.title3)
    }

    /// Get severity color and icon
    private func severityStyle(for severity: GrammarErrorSeverity) -> (Color, String) {
        switch severity {
        case .error:
            (.red, "exclamationmark.circle.fill")
        case .warning:
            (.orange, "exclamationmark.triangle.fill")
        case .info:
            (.blue, "info.circle.fill")
        }
    }

    /// Get severity color only
    private func severityColor(for severity: GrammarErrorSeverity) -> Color {
        switch severity {
        case .error:
            .red
        case .warning:
            .orange
        case .info:
            .blue
        }
    }

    /// Get severity color for high contrast mode
    @ViewBuilder
    private func severityColorForContrast(for severity: GrammarErrorSeverity) -> some View {
        let baseColor = severityColor(for: severity)

        // In high contrast mode, increase color intensity
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            baseColor.brightness(-0.2)
        } else {
            baseColor
        }
    }

    /// Accessibility label for severity
    private func severityAccessibilityLabel(for severity: GrammarErrorSeverity) -> String {
        switch severity {
        case .error:
            DisplayLanguage.formatted("Error: Critical grammar issue")
        case .warning:
            DisplayLanguage.formatted("Warning: Grammar suggestion")
        case .info:
            DisplayLanguage.formatted("Info: Style recommendation")
        }
    }
}

/// The same ranked choices and shortcuts appear in host apps and Sketch Pad.
struct GrammarSuggestionList: View {
    let suggestions: [String]
    let colors: AppColors
    let textSize: CGFloat
    let shortcutsEnabled: Bool
    let apply: (String) -> Void
    @State private var hoveredIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            rows
            if suggestions.count > 3 {
                Menu("Show all \(suggestions.count) replacements") {
                    ForEach(suggestions.indices, id: \.self) { index in
                        Button {
                            apply(suggestions[index])
                        } label: {
                            let shortcut = shortcutsEnabled ? KeyboardShortcuts.Name.quickApplyDescription(at: index) : nil
                            Text([suggestions[index], shortcut].compactMap(\.self).joined(separator: "    "))
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
    }

    private var rows: some View {
        ForEach(suggestions.indices.prefix(3), id: \.self) { index in
            let suggestion = suggestions[index]
            let shortcut = shortcutsEnabled ? KeyboardShortcuts.Name.quickApplyDescription(at: index) : nil
            Button { apply(suggestion) } label: {
                HStack(spacing: 8) {
                    Text(suggestion)
                        .font(.system(size: textSize, weight: .medium))
                        .foregroundStyle(colors.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let shortcut {
                        Text(shortcut)
                            .font(.system(size: textSize * 0.85 - 1, weight: .medium))
                            .foregroundStyle(colors.textTertiary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(hoveredIndex == index ? colors.link.opacity(0.14) : colors.backgroundRaised.opacity(0.72)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(shortcut.map { "Apply suggestion (\($0))" } ?? "Apply suggestion")
            .accessibilityLabel("Replace with \(suggestion)")
            .onHover { hovering in hoveredIndex = hovering ? index : nil }
        }
    }
}

/// AppKit menus support typing a numbered title, Return to choose, and Escape to cancel.
@MainActor
private final class NumberedMenuSelection: NSObject {
    var index: Int?
    @objc func selectItem(_ item: NSMenuItem) {
        index = item.tag
    }
}

@MainActor
enum NumberedSuggestionMenu {
    static func choose(from suggestions: [String], in view: NSView) -> Int? {
        guard suggestions.count > KeyboardShortcuts.Name.quickApplyShortcuts.count else { return nil }
        let selection = NumberedMenuSelection()
        let menu = NSMenu()
        for (index, suggestion) in suggestions.enumerated() {
            let item = menu.addItem(withTitle: "\(index + 1). \(suggestion)", action: #selector(NumberedMenuSelection.selectItem(_:)), keyEquivalent: "")
            item.target = selection
            item.tag = index
        }
        menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
        return selection.index
    }
}
