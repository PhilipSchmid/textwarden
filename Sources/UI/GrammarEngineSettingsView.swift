import SwiftUI

struct GrammarEngineSettingsView: View {
    @ObservedObject private var preferences = UserPreferences.shared
    @FocusState private var editingLimit: Bool
    @ObservedObject private var connection = LanguageToolClient.shared.connection
    @State private var address = ""
    @State private var connectionTest: Task<Void, Never>?

    private var addressChanged: Bool {
        address != preferences.languageToolEndpoint
    }

    var body: some View {
        Section {
            Picker("Check writing with", selection: $preferences.selectedGrammarEngine) {
                ForEach(GrammarEngineSelection.allCases, id: \.self) { engine in
                    Text(engine.rawValue).tag(engine)
                }
            }
            .pickerStyle(.segmented)
            Text(preferences.selectedGrammarEngine == .harper
                ? "Harper checks English on this Mac and is ready to use."
                : "For on-device LanguageTool checks, use a server on localhost.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if preferences.selectedGrammarEngine == .harper || ["", "auto", "en"].contains(preferences.languageToolLanguage) {
                Picker("English dialect", selection: $preferences.selectedDialect) {
                    ForEach(UserPreferences.availableDialects, id: \.self) { Text($0).tag($0) }
                }
                if preferences.selectedGrammarEngine == .languageTool, preferences.selectedDialect == "Indian" {
                    Text("LanguageTool uses British English because it has no Indian English variant.").font(.caption).foregroundStyle(.secondary)
                }
            }

            if preferences.selectedGrammarEngine == .languageTool {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Server address")
                            .foregroundColor(.secondary)
                        LeftAlignedTextField(
                            text: $address,
                            placeholder: LanguageToolConfiguration.defaultEndpointString
                        )
                        .frame(height: 22)
                        .accessibilityLabel("Server address")
                        if addressChanged {
                            Button("Save Address") {
                                preferences.languageToolEndpoint = address.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                            .disabled(LanguageToolConfiguration.serverURL(address) == nil)
                        }
                    }
                    if let host = LanguageToolConfiguration.serverURL(address)?.host, !LanguageToolConfiguration.isLoopback(host) {
                        Text(addressChanged ? "Saving this address sends future grammar checks to \(host)." : "Grammar checks send your writing to \(host).")
                            .font(.caption)
                    } else if addressChanged, LanguageToolConfiguration.serverURL(address) == nil {
                        Text(LanguageToolError.invalidEndpoint.userMessage).font(.caption)
                    }

                    HStack {
                        Text("Language")
                            .foregroundColor(.secondary)
                        LeftAlignedTextField(
                            text: $preferences.languageToolLanguage,
                            placeholder: LanguageToolConfiguration.defaultLanguage
                        )
                        .frame(height: 22)
                        .accessibilityLabel("Language code")
                    }

                    Text("Use auto to detect the language and apply your English dialect, or enter a code such as de-DE.")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if let ignored = preferences.ignoredLanguageToolLanguage {
                        Label("\(ignored) is in Languages to ignore. Remove it under Language Detection below to see suggestions in this language.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                    }

                    HStack {
                        Text("Maximum text size")
                            .foregroundColor(.secondary)
                        TextField(
                            "",
                            value: $preferences.languageToolCharacterLimit,
                            format: .number
                        )
                        .frame(width: 90)
                        .focused($editingLimit)
                        .onSubmit { clampCharacterLimit() }
                        .accessibilityLabel("Maximum text size in characters")
                        Text("characters")
                            .foregroundColor(.secondary)
                    }

                    Text("Longer text skips grammar checking. Values outside \(LanguageToolConfiguration.characterLimitRange.lowerBound)–\(LanguageToolConfiguration.characterLimitRange.upperBound) are brought back into range.")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    DisclosureGroup("Set up a local server") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("With Homebrew installed, run these commands in Terminal. Then test the connection.")
                            Text("brew install languagetool\nbrew services start languagetool")
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                            if let guide = URL(string: "https://dev.languagetool.org/http-server") {
                                Link("LanguageTool server guide", destination: guide)
                            }
                        }
                        .font(.caption)
                    }
                    HStack(spacing: 8) {
                        Button("Test Connection") {
                            testConnection()
                        }
                        .disabled(connectionTest != nil || addressChanged)
                        .help("Check a sample sentence with the current server and language.")

                        statusLabel
                    }
                    .padding(.top, 4)
                }
                .padding(.leading, 20)
            }
        } header: {
            Label("Grammar engine", systemImage: "text.magnifyingglass")
                .font(.headline)
        }
        .onChange(of: editingLimit) { if !editingLimit { clampCharacterLimit() } }
        .onAppear { address = preferences.languageToolEndpoint }
        .onDisappear { stopTest() }
        .onChange(of: preferences.selectedGrammarEngine) { stopTest() }
        .onChange(of: preferences.languageToolEndpoint) {
            address = preferences.languageToolEndpoint
            stopTest()
        }
        .onChange(of: preferences.languageToolLanguage) { stopTest() }
        .onChange(of: preferences.selectedDialect) { stopTest() }
    }

    private func clampCharacterLimit() {
        let range = LanguageToolConfiguration.characterLimitRange
        preferences.languageToolCharacterLimit = min(max(preferences.languageToolCharacterLimit, range.lowerBound), range.upperBound)
    }

    private func stopTest() {
        connectionTest?.cancel()
        connectionTest = nil
    }

    @ViewBuilder
    private var statusLabel: some View {
        if !addressChanged {
            if connectionTest != nil {
                Text("Checking…").font(.caption)
            } else if let configuration = LanguageToolProfile(preferences).configuration {
                if let message = connection.message(for: configuration) {
                    let failed = connection.failure(for: configuration) != nil
                    Label(message, systemImage: failed ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(failed ? Color.primary : Color.secondary)
                        .accessibilityLabel(message)
                }
            } else {
                Text(LanguageToolError.invalidEndpoint.userMessage).font(.caption)
            }
        }
    }

    private func testConnection() {
        guard let configuration = LanguageToolProfile(preferences).configuration else { return }
        connectionTest = Task {
            _ = try? await LanguageToolClient.shared.check(text: LanguageToolClient.probeText, configuration: configuration, respectCooldown: false)
            if !Task.isCancelled { connectionTest = nil }
        }
    }
}
