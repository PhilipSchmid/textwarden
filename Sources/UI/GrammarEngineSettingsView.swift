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

    private var usesLocalServer: Bool {
        LanguageToolConfiguration.serverURL(preferences.languageToolEndpoint)?.host.map(LanguageToolConfiguration.isLoopback) == true
    }

    var body: some View {
        Group {
            Section {
                HStack(spacing: 12) {
                    engineChoice(.harper)
                    Divider()
                    engineChoice(.languageTool)
                }
                .fixedSize(horizontal: false, vertical: true)
                .settingAnchor("Grammar engine")
            } header: {
                GrammarSettingsHeader(title: "Grammar engine", icon: "text.badge.checkmark",
                                      detail: "Checks spelling and grammar in your apps, browser, and Sketch Pad.")
            } footer: {
                if let comparison = URL(string: "https://github.com/PhilipSchmid/textwarden/blob/main/docs/testing/GRAMMAR-ENGINE-COMPARISON.md#measured-results") {
                    Link("Compare engine test results", destination: comparison)
                }
            }

            if preferences.selectedGrammarEngine == .languageTool {
                Section("LanguageTool server") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Server address")
                        HStack {
                            LeftAlignedTextField(text: $address, placeholder: LanguageToolConfiguration.defaultEndpointString)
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
                    }
                    .settingAnchor("Server address")

                    LabeledContent {
                        Button(action: testConnection) {
                            HStack(spacing: 6) {
                                if connectionTest != nil { ProgressView().controlSize(.small) }
                                Text("Test Connection")
                            }
                        }
                        .disabled(connectionTest != nil || addressChanged)
                        .help("Check a sample sentence with the saved server and language.")
                    } label: {
                        Text("Connection")
                        if addressChanged {
                            Text("Save the address to test this server.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            statusLabel
                        }
                    }
                    .settingAnchor("Test connection")

                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(usesLocalServer ? "Size per request" : "Maximum document size") {
                            HStack(spacing: 6) {
                                TextField("Character limit", value: $preferences.languageToolCharacterLimit, format: .number)
                                    .labelsHidden()
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 90)
                                    .focused($editingLimit)
                                    .onSubmit { clampCharacterLimit() }
                                Text("characters").foregroundStyle(.secondary)
                            }
                        }
                        Text(usesLocalServer
                            ? "Longer text is checked in parts, up to the \(GrammarTextLimit.maximum)-character editor limit."
                            : "Documents over this size stay on your Mac and skip grammar checking.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .settingAnchor("Maximum document size")

                    LocalServerSetup()
                        .settingAnchor("Local server setup")
                }
            }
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

    private func engineChoice(_ engine: GrammarEngineSelection) -> some View {
        let selected = preferences.selectedGrammarEngine == engine
        let detail: LocalizedStringKey = engine == .harper
            ? "Checks English offline on this Mac."
            : "Opt in to multilingual spelling and grammar with your own server."

        return Button {
            preferences.selectedGrammarEngine = engine
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(systemName: engine == .harper ? "laptopcomputer" : "server.rack")
                        .font(.title3)
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                    Text(engine.rawValue)
                        .font(.headline)
                    Spacer(minLength: 4)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                    }
                }
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(engine.rawValue))
        .accessibilityHint(Text(detail))
        .accessibilityAddTraits(selected ? .isSelected : [])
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
        if connectionTest != nil {
            Text("Checking…").font(.caption)
        } else if let configuration = LanguageToolProfile(preferences).configuration {
            if let message = connection.message(for: configuration), let date = connection.lastChecked(for: configuration) {
                let failed = connection.failure(for: configuration) != nil
                Label {
                    Text("\(message) (\(date.formatted(date: .numeric, time: .shortened)))")
                        .foregroundStyle(failed ? Color.red : .primary)
                } icon: {
                    Image(systemName: failed ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(failed ? .red : .green)
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No checks yet").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(LanguageToolError.invalidEndpoint.userMessage).font(.caption)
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

private struct GrammarSettingsHeader: View {
    let title: LocalizedStringKey
    let icon: String
    let detail: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundColor(.accentColor)
                Text(title)
                    .font(.title3)
                    .fontWeight(.semibold)
            }
            Text(detail)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}

struct GrammarLanguageSettingsView: View {
    @ObservedObject var preferences: UserPreferences
    @EnvironmentObject private var navigation: PreferencesWindowController

    private var ignoredLanguagesSummary: String {
        let names = UserPreferences.availableLanguages
            .filter { preferences.excludedLanguages.contains($0.code) }
            .map(\.englishName)
        return names.isEmpty ? "None selected" : names.formatted(.list(type: .and))
    }

    private var writingLanguage: String {
        let code = preferences.languageToolLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        return code.isEmpty ? LanguageToolConfiguration.defaultLanguage : code
    }

    var body: some View {
        Section {
            if preferences.selectedGrammarEngine == .languageTool {
                WritingLanguagePicker(preferences: preferences, selectedCode: writingLanguage)
                    .id(preferences.languageToolEndpoint)
                    .settingAnchor("Writing language")
            }
            if preferences.selectedGrammarEngine == .harper || [LanguageToolConfiguration.defaultLanguage, "en"].contains(writingLanguage) {
                VStack(alignment: .leading, spacing: 4) {
                    Picker("English dialect", selection: $preferences.selectedDialect) {
                        ForEach(UserPreferences.availableDialects, id: \.self) { Text($0).tag($0) }
                    }
                    .settingAnchor("English dialect")
                    Text("Sets English spelling and usage, such as “color” in American English or “colour” in British English.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if preferences.selectedGrammarEngine == .languageTool, preferences.selectedDialect == "Indian" {
                        Text("LanguageTool uses British English because it has no Indian English variant.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Toggle(isOn: $preferences.enableLanguageDetection) {
                Text("Ignore selected languages")
                Text("Hide suggestions in passages confidently detected as one of these languages.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .settingAnchor("Ignore selected languages")

            if preferences.enableLanguageDetection {
                LabeledContent {
                    Button("Edit…") { navigation.panel = .ignoredLanguages }
                        .accessibilityLabel("Edit languages to ignore")
                } label: {
                    Text("Languages to ignore")
                    Text(ignoredLanguagesSummary)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(ignoredLanguagesSummary)
                }
                .settingAnchor("Languages to ignore")
            }
        } header: {
            GrammarSettingsHeader(title: "Language preferences", icon: "globe",
                                  detail: "Choose which languages to check and which to ignore.")
        }
    }
}

private struct WritingLanguagePicker: View {
    @ObservedObject var preferences: UserPreferences
    let selectedCode: String
    @State private var languages: [LanguageToolLanguage]?
    @State private var reload = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Writing language") {
                Picker("Writing language", selection: Binding(get: { selectedCode }, set: { preferences.languageToolLanguage = $0 })) {
                    Text("Automatic").tag(LanguageToolConfiguration.defaultLanguage)
                    let options = languages ?? []
                    if selectedCode != LanguageToolConfiguration.defaultLanguage, !options.contains(where: { $0.longCode == selectedCode }) {
                        Text(Locale.current.localizedString(forIdentifier: selectedCode) ?? selectedCode).tag(selectedCode)
                    }
                    if !options.isEmpty {
                        Divider()
                        ForEach(options, id: \.longCode) { language in
                            Text(language.displayName)
                                .tag(language.longCode)
                        }
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            if selectedCode == LanguageToolConfiguration.defaultLanguage {
                Text("LanguageTool chooses one language per request. For short or mixed-language text, choose a writing language and check one language at a time.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if ["de", "pt"].contains(selectedCode) {
                Text("Choose a regional entry from your server’s list to use a specific spelling dictionary.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let ignored = preferences.ignoredLanguageToolLanguage {
                Label("\(ignored) is in Languages to ignore below. Remove it to see suggestions in this language.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
            }
            if languages?.isEmpty == true {
                Text("The server’s language list is unavailable. Test the connection to refresh it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: reload) {
            guard let configuration = LanguageToolProfile(preferences).configuration else { return }
            let client = LanguageToolClient.shared
            guard client.connection.failure(for: configuration)?.retriesAutomatically != true else {
                languages = []
                return
            }
            let options = try? await client.availableLanguages(for: configuration)
            guard !Task.isCancelled else { return }
            let sharedDialects = Set(UserPreferences.availableDialects.map(LanguageToolProfile.englishVariant(for:)))
            languages = options?.filter { !sharedDialects.contains($0.longCode) } ?? []
        }
        .onReceive(NotificationCenter.default.publisher(for: .grammarEngineSettingsChanged, object: LanguageToolClient.shared.connection)) { _ in
            if languages?.isEmpty == true { reload += 1 }
        }
    }
}

private struct LocalServerSetup: View {
    @State private var expanded = false

    private let commands = """
    brew install languagetool
    brew services start languagetool
    """

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                        .accessibilityHidden(true)
                    Text("Set up a local server")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Install and start LanguageTool").font(.headline)
                    Text("Install [Homebrew](https://brew.sh/#install), then run these commands in Terminal. The server starts now and at login.")
                    Text(verbatim: commands)
                        .font(.system(.callout, design: .monospaced))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                    SettingsCopyButton(title: "Copy commands", value: commands)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("2. Test the connection").font(.headline)
                    Text("In Grammar settings, use \(Text(verbatim: LanguageToolConfiguration.defaultEndpointString).monospaced()) as the server address, then choose **Test Connection**.")
                }

                if let guide = URL(string: "https://dev.languagetool.org/http-server") {
                    Link("LanguageTool server guide", destination: guide)
                }
            }
        }
    }
}
