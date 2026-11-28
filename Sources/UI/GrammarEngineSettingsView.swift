import SwiftUI

struct GrammarEngineSettingsView: View {
    @ObservedObject private var preferences = UserPreferences.shared
    @FocusState private var editingLimit: Bool
    @State private var connectionState: ConnectionState = .untested
    /// Identifies the newest connection test. A slow test against the previous
    /// address must not report its result over a newer one.
    @State private var connectionTestGeneration = 0

    private enum ConnectionState: Equatable {
        case untested
        case checking
        case reachable
        case unreachable(String)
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
                : "LanguageTool checks writing through a server you run on this Mac.")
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
                            text: $preferences.languageToolEndpoint,
                            placeholder: LanguageToolConfiguration.defaultEndpointString
                        )
                        .frame(height: 22)
                        .accessibilityLabel("Server address")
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
                        .disabled(connectionState == .checking)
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
        .onChange(of: preferences.selectedGrammarEngine) { resetConnectionTest() }
        .onChange(of: preferences.languageToolEndpoint) { resetConnectionTest() }
        .onChange(of: preferences.languageToolLanguage) { resetConnectionTest() }
        .onChange(of: preferences.selectedDialect) { resetConnectionTest() }
    }

    private func clampCharacterLimit() {
        let range = LanguageToolConfiguration.characterLimitRange
        preferences.languageToolCharacterLimit = min(max(preferences.languageToolCharacterLimit, range.lowerBound), range.upperBound)
    }

    private func resetConnectionTest() {
        connectionTestGeneration &+= 1
        connectionState = .untested
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch connectionState {
        case .untested:
            EmptyView()
        case .checking:
            Text("Checking…")
                .font(.caption)
                .foregroundColor(.secondary)
        case .reachable:
            Text("Connected to LanguageTool")
                .font(.caption)
                .foregroundColor(.green)
        case let .unreachable(reason):
            Text(reason)
                .font(.caption)
                .foregroundColor(.red)
        }
    }

    /// A valid response can be empty for the selected language and rules.
    private func testConnection() {
        guard let configuration = LanguageToolProfile(preferences).configuration else {
            connectionState = .unreachable("Must be a server on this Mac, such as http://localhost:8081.")
            return
        }

        connectionTestGeneration &+= 1
        let generation = connectionTestGeneration
        connectionState = .checking
        Task {
            let outcome: ConnectionState
            do {
                _ = try await LanguageToolClient.shared.check(
                    text: "She dont like it.",
                    configuration: configuration,
                    // A deliberate act by the user, so it must reach a server
                    // they have just started rather than report the cooldown
                    // left over from before they started it.
                    respectCooldown: false
                )
                outcome = .reachable
            } catch LanguageToolError.redirectRefused {
                outcome = .unreachable("Server tried to redirect the check elsewhere. Redirects are never followed, because the text must stay on this Mac.")
            } catch let LanguageToolError.responseTooLarge(bytes) {
                outcome = .unreachable("Server sent an unexpectedly large reply (\(bytes) bytes).")
            } catch let LanguageToolError.badStatus(code) {
                outcome = .unreachable(LanguageToolError.badStatus(code).userMessage)
            } catch {
                outcome = .unreachable((error as? LanguageToolError)?.userMessage ?? "Start the server on this Mac and check its address.")
            }

            // The address or language may have changed while this ran, which
            // already reset the status; reporting now would describe a server
            // the user is no longer asking about.
            guard connectionTestGeneration == generation else { return }
            connectionState = outcome
            if case .reachable = outcome { NotificationCenter.default.post(name: .grammarEngineSettingsChanged, object: preferences) }
        }
    }
}
