// LanguageSelectorView.swift
// Shared searchable selector for detector-supported languages.

import SwiftUI

struct LanguageSelectorView: View {
    @Binding var selectedLanguageCodes: Set<String>
    var maxHeight: CGFloat? = 300
    var dismissEditor: (() -> Void)?
    @State private var searchText = ""

    private var matches: [SupportedLanguage] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return UserPreferences.availableLanguages.filter { query.isEmpty || $0.matches(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SearchField(text: $searchText, placeholder: "Search languages by name or code", focusRequest: dismissEditor == nil ? 0 : 1) { command in
                guard command == #selector(NSResponder.cancelOperation(_:)), let dismissEditor else { return false }
                dismissEditor()
                return true
            }
            .accessibilityLabel("Search languages")
            if let maxHeight {
                languageList.frame(height: maxHeight)
                selectionSummary
            } else {
                selectionSummary
                if matches.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    ViewThatFits(in: .vertical) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(matches) { language in
                                languageToggle(language)
                                Divider()
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        languageList.frame(height: 260)
                    }
                    .frame(maxHeight: 260)
                }
            }
        }
    }

    private var languageList: some View {
        List(matches) { language in
            languageToggle(language)
        }
        .listStyle(.inset)
        .overlay {
            if matches.isEmpty { ContentUnavailableView.search(text: searchText) }
        }
    }

    private var selectionSummary: some View {
        HStack {
            Text("\(selectedLanguageCodes.count) selected")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Clear Selection") { selectedLanguageCodes.removeAll() }
                .disabled(selectedLanguageCodes.isEmpty)
        }
    }

    private func languageToggle(_ language: SupportedLanguage) -> some View {
        Toggle(isOn: selectionBinding(for: language.code)) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(language.englishName)
                        .font(.body)

                    if let secondaryName = language.secondaryName {
                        Text(secondaryName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 12)

                Text(language.code.uppercased())
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
        .padding(.vertical, 3)
        .accessibilityLabel(accessibilityLabel(for: language))
    }

    private func selectionBinding(for code: String) -> Binding<Bool> {
        Binding(
            get: { selectedLanguageCodes.contains(code) },
            set: { isSelected in
                if isSelected {
                    selectedLanguageCodes.insert(code)
                } else {
                    selectedLanguageCodes.remove(code)
                }
            }
        )
    }

    private func accessibilityLabel(for language: SupportedLanguage) -> String {
        if let secondaryName = language.secondaryName {
            return "\(language.englishName), \(secondaryName), \(language.code.uppercased())"
        }
        return "\(language.englishName), \(language.code.uppercased())"
    }
}
