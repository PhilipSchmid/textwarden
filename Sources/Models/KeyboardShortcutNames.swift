//
//  KeyboardShortcutNames.swift
//  TextWarden
//
//  Defines global keyboard shortcuts for the application
//

import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    // MARK: - Global Controls

    /// Toggle TextWarden on/off globally ("T" for TextWarden)
    static let toggleTextWarden = Self("toggleTextWarden", default: .init(.t, modifiers: [.option, .control]))

    /// Fix all grammar errors that have exactly one suggestion (obvious fixes) - "A" for Apply All
    static let fixAllObvious = Self("fixAllObvious", default: .init(.a, modifiers: [.option, .control]))

    // MARK: - Popover Shortcuts

    /// Show grammar suggestions popover - "G" for Grammar
    static let showGrammarSuggestions = Self("showGrammarSuggestions", default: .init(.g, modifiers: [.option, .control]))

    /// Show style suggestions popover - "Y" for stYle
    static let showStyleSuggestions = Self("showStyleSuggestions", default: .init(.y, modifiers: [.option, .control]))

    /// Show AI Compose popover - "W" for Write
    static let showAICompose = Self("showAICompose", default: .init(.w, modifiers: [.option, .control]))

    /// Show Readability popover - "R" for Readability
    static let showReadability = Self("showReadability", default: .init(.r, modifiers: [.option, .control]))

    /// Toggle Sketch Pad window - "N" for New/Note
    static let toggleSketchPad = Self("toggleSketchPad", default: .init(.n, modifiers: [.option, .control]))

    /// Trigger style check on current text - "S" for Style check
    static let runStyleCheck = Self("runStyleCheck", default: .init(.s, modifiers: [.option, .control]))

    /// Rewrite the current selection in place using the configured writing style.
    static let quickRewrite = Self("quickRewrite", default: .init(.r, modifiers: [.option, .shift]))

    // MARK: - Legacy Alias (for backwards compatibility with saved shortcuts)

    /// @available(*, deprecated, renamed: "showGrammarSuggestions")
    static let showSuggestionPopover = showGrammarSuggestions

    /// Accept the currently selected suggestion
    static let acceptSuggestion = Self("acceptSuggestion", default: .init(.tab))

    /// Dismiss/close the suggestion popover (Option+Escape to avoid conflicts with other apps)
    static let dismissSuggestion = Self("dismissSuggestion", default: .init(.escape, modifiers: .option))

    /// Navigate to previous error/suggestion (Option + Left Arrow)
    static let previousSuggestion = Self("previousSuggestion", default: .init(.leftArrow, modifiers: .option))

    /// Navigate to next error/suggestion (Option + Right Arrow)
    static let nextSuggestion = Self("nextSuggestion", default: .init(.rightArrow, modifiers: .option))

    // MARK: - Quick Actions

    static let quickApplyShortcuts: [Self] = {
        let keys: [KeyboardShortcuts.Key] = [.one, .two, .three, .four, .five, .six, .seven, .eight, .nine]
        return keys.enumerated().map { index, key in
            Self("applySuggestion\(index + 1)", default: .init(key, modifiers: .option))
        }
    }()

    static let chooseSuggestionByNumber = Self("chooseSuggestionByNumber", default: .init(.zero, modifiers: .option))

    @MainActor
    static func quickApplyDescription(at index: Int) -> String? {
        if quickApplyShortcuts.indices.contains(index) {
            return KeyboardShortcuts.getShortcut(for: quickApplyShortcuts[index])?.description
        }
        return KeyboardShortcuts.getShortcut(for: .chooseSuggestionByNumber).map { "\($0.description)  \(index + 1)↩" }
    }

    // MARK: - Popover Shortcuts Management

    /// All shortcuts that should only be active when the popover is visible
    /// These are disabled at startup and enabled/disabled dynamically
    static let popoverShortcuts: [KeyboardShortcuts.Name] = [
        .acceptSuggestion,
        .dismissSuggestion,
        .previousSuggestion,
        .nextSuggestion,
    ]

    /// Enable all popover-specific shortcuts
    static func enablePopoverShortcuts(suggestionCount: Int) {
        KeyboardShortcuts.enable(popoverShortcuts)
        KeyboardShortcuts.enable(Array(quickApplyShortcuts.prefix(suggestionCount)))
        KeyboardShortcuts.disable(Array(quickApplyShortcuts.dropFirst(suggestionCount)))
        if suggestionCount > quickApplyShortcuts.count {
            KeyboardShortcuts.enable(.chooseSuggestionByNumber)
        } else {
            KeyboardShortcuts.disable(.chooseSuggestionByNumber)
        }
    }

    static func disablePopoverShortcuts() {
        KeyboardShortcuts.disable(popoverShortcuts + quickApplyShortcuts + [.chooseSuggestionByNumber])
    }
}
