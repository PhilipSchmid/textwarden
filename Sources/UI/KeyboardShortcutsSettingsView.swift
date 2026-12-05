import KeyboardShortcuts
import SwiftUI

struct KeyboardShortcutsSettingsView: View {
    @ObservedObject var preferences: UserPreferences

    var body: some View {
        Form {
            // MARK: Keyboard Shortcuts Group

            Section {
                Toggle("Enable keyboard shortcuts", isOn: $preferences.keyboardShortcutsEnabled)
                    .help("Enable or disable all keyboard shortcuts")
                    .settingAnchor("Enable keyboard shortcuts")

                Text("Click a shortcut to change it, especially if another app uses the same keys. Disabling shortcuts turns off all actions below.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 4)
            } header: {
                Text("Shortcuts")
            }

            Section {
                KeyboardShortcuts.Recorder("Toggle TextWarden:", name: .toggleTextWarden)
                    .settingAnchor("Toggle TextWarden")
                KeyboardShortcuts.Recorder("Fix All Grammar Errors:", name: .fixAllObvious)
                    .settingAnchor("Fix All Grammar Errors")

                Text("Works system-wide, even when TextWarden isn't the active app")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 4)
            } header: {
                Text("Global Shortcuts")
                    .font(.headline)
            }

            Section {
                KeyboardShortcuts.Recorder("Show Grammar Suggestions:", name: .showGrammarSuggestions)
                    .settingAnchor("Show Grammar Suggestions")
                KeyboardShortcuts.Recorder("Show Style Suggestions:", name: .showStyleSuggestions)
                    .settingAnchor("Show Style Suggestions")
                KeyboardShortcuts.Recorder("Show AI Compose:", name: .showAICompose)
                    .settingAnchor("Show AI Compose")
                KeyboardShortcuts.Recorder("Show Readability:", name: .showReadability)
                    .settingAnchor("Show Readability")
                KeyboardShortcuts.Recorder("Run Style Check:", name: .runStyleCheck)
                    .settingAnchor("Run Style Check")
                KeyboardShortcuts.Recorder("Quick Rewrite Selected Text:", name: .quickRewrite)
                    .settingAnchor("Quick Rewrite Selected Text")

                Text("Open writing tools for your current text. Quick Rewrite uses your style from Style settings; review the result, then press Return to apply or Escape to cancel.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 4)
            } header: {
                Text("Feature Shortcuts")
                    .font(.headline)
            }

            Section {
                KeyboardShortcuts.Recorder("Accept Suggestion:", name: .acceptSuggestion)
                    .settingAnchor("Accept Suggestion")
                KeyboardShortcuts.Recorder("Dismiss Popover:", name: .dismissSuggestion)
                    .settingAnchor("Dismiss Popover")
                KeyboardShortcuts.Recorder("Previous Suggestion:", name: .previousSuggestion)
                    .settingAnchor("Previous Suggestion")
                KeyboardShortcuts.Recorder("Next Suggestion:", name: .nextSuggestion)
                    .settingAnchor("Next Suggestion")

                Text("These shortcuts work when the suggestion popover is visible")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 4)
            } header: {
                Text("Suggestion Popover")
                    .font(.headline)
            }

            Section {
                ForEach(Array(KeyboardShortcuts.Name.quickApplyShortcuts.enumerated()), id: \.offset) { index, name in
                    KeyboardShortcuts.Recorder("Apply Suggestion \(index + 1):", name: name)
                        .settingAnchor("Apply Suggestion \(index + 1)")
                }
                KeyboardShortcuts.Recorder("Choose by Number:", name: .chooseSuggestionByNumber)
                    .settingAnchor("Choose by Number")

                Text("For lists with ten or more suggestions, use Choose by Number, type the suggestion number, and press Return.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 4)
            } header: {
                Text("Quick Apply")
                    .font(.headline)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}
