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
                GrammarEngineRatings()
                    .settingAnchor("Compare grammar engines")
            } header: {
                GrammarSettingsHeader(title: "Grammar engine", icon: "text.badge.checkmark",
                                      detail: "Harper and a LanguageTool server running on this Mac both work offline.")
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
                        addressPrivacyNotice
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

    @ViewBuilder
    private var addressPrivacyNotice: some View {
        if let url = LanguageToolConfiguration.serverURL(address), let host = url.host {
            switch LanguageToolConfiguration.endpointPrivacy(for: url) {
            case .local:
                Label("On this Mac", systemImage: "desktopcomputer")
                    .font(.caption).foregroundStyle(.secondary)
            case .encrypted:
                Text(addressChanged ? "Saving this address sends future grammar checks to \(host)." : "Grammar checks send your writing to \(host).")
                    .font(.caption)
            case .cleartext:
                Label {
                    Text("HTTP sends your writing to \(host) without encryption. Use HTTPS if available.", tableName: "LanguageTool")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
        } else if addressChanged {
            Text(LanguageToolError.invalidEndpoint.userMessage)
                .font(.caption)
        }
    }

    private func engineChoice(_ engine: GrammarEngineSelection) -> some View {
        let selected = preferences.selectedGrammarEngine == engine
        let detail: LocalizedStringKey = engine == .harper
            ? "Built-in English spelling and grammar."
            : "Check multiple languages with your own server."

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
                    Text("\(message) (\(date.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: DisplayLanguage.formattingLocale))))")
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

private struct GrammarEngineRatings: View {
    var body: some View {
        GrammarSettingsDisclosure(title: "Compare grammar engines") {
            VStack(alignment: .leading, spacing: 12) {
                Grid(horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        heading("Engine", alignment: .leading)
                        heading("Ease of setup", alignment: .leading)
                        heading("Engine memory", alignment: .leading)
                            .help("Typical memory after English checks, rounded to the nearest 25 MB.")
                    }
                    GridRow {
                        Text("Harper")
                        rating(5, label: "Ease of setup, 5 out of 5")
                        Text("≈ 200 MB").monospacedDigit().accessibilityLabel("Engine memory, about 200 megabytes")
                    }
                    .accessibilityElement(children: .combine)
                    GridRow {
                        Text("LanguageTool")
                        rating(3, label: "Ease of setup, 3 out of 5")
                        Text("≈ 975 MB").monospacedDigit().accessibilityLabel("Engine memory, about 975 megabytes")
                    }
                    .accessibilityElement(children: .combine)
                }
                Divider()
                Grid(horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        heading("Engine", alignment: .leading)
                        heading("Language", alignment: .leading)
                        heading("Speed in app")
                            .help("Time for TextWarden to return suggestions after warming up on the test Mac.")
                        heading("Accuracy")
                            .help("Rewards correct suggestions and accounts for missed errors and extra alerts.")
                    }
                    row("Harper", "English", speed: 3, accuracy: 3)
                    row("LanguageTool", "English", speed: 5, accuracy: 3)
                    row("LanguageTool", "German", speed: 1, accuracy: 2)
                    row("LanguageTool", "French", speed: 1, accuracy: 4)
                    row("LanguageTool", "Spanish", speed: 5, accuracy: 3)
                }
                Text("More dots mean easier setup, faster checks or better accuracy. Each language has 220 test passages. LanguageTool used a local server with pipeline caching off (the default).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout)
            .padding(.vertical, 6)
        }
    }

    private func heading(_ title: LocalizedStringKey, alignment: HorizontalAlignment = .center) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
            .gridColumnAlignment(alignment)
    }

    private func row(_ engine: String, _ language: LocalizedStringKey, speed: Int, accuracy: Int) -> some View {
        GridRow {
            Text(engine)
            Text(language)
            rating(speed, label: "Speed, \(speed) out of 5")
            rating(accuracy, label: "Accuracy, \(accuracy) out of 5")
        }
        .accessibilityElement(children: .combine)
    }

    private func rating(_ value: Int, label: LocalizedStringKey) -> some View {
        HStack(spacing: 3) {
            ForEach(1 ... 5, id: \.self) { index in
                Image(systemName: index <= value ? "circle.fill" : "circle")
                    .font(.system(size: 8))
                    .foregroundStyle(index <= value ? Color.primary : .secondary)
            }
            Text("\(value)/5")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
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

    @Environment(\.locale) private var locale

    private var ignoredLanguagesSummary: String {
        let names = UserPreferences.availableLanguages
            .filter { preferences.excludedLanguages.contains($0.code) }
            .map(\.pickerLabel)
        return names.isEmpty ? DisplayLanguage.formatted("None selected") : names.formatted(.list(type: .and).locale(locale))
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
                        ForEach(UserPreferences.availableDialects, id: \.self) { Text(DisplayLanguage.text($0)).tag($0) }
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
                        Text(verbatim: SupportedLanguage(localeIdentifier: selectedCode).pickerLabel).tag(selectedCode)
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

private struct GrammarSettingsDisclosure<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: () -> Content
    @State private var expanded = false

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
                    Text(title)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")

            if expanded { content() }
        }
    }
}

private struct LocalServerSetup: View {
    private let commands = """
    brew install languagetool
    brew services start languagetool
    """

    var body: some View {
        GrammarSettingsDisclosure(title: "Set up a local server") {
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
                Text("In Grammar settings, use \(Text(verbatim: LanguageToolConfiguration.defaultEndpointString).monospaced()) as the server address, then choose **Test Connection**. With the server running on this Mac, you can check writing offline.")
            }

            if let guide = URL(string: "https://dev.languagetool.org/http-server") {
                Link("LanguageTool server guide", destination: guide)
            }
        }
    }
}
