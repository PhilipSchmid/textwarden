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
        Section {
            HStack(spacing: 10) {
                ForEach(GrammarEngineSelection.allCases, id: \.self) { engine in
                    engineCard(engine)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain)
            .settingAnchor("Grammar engine")
            .accessibilityLabel("Grammar engine")

            if preferences.selectedGrammarEngine == .languageTool {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                    GridRow(alignment: .top) {
                        Text("Server address")
                            .padding(.top, 3)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                LeftAlignedTextField(text: $address, placeholder: LanguageToolConfiguration.defaultEndpointString)
                                    .frame(height: 22)
                                    .settingAnchor("Server address")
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
                    }

                    GridRow(alignment: .top) {
                        Text(usesLocalServer ? "Size per request" : "Maximum document size")
                            .padding(.top, 3)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                TextField(usesLocalServer ? "Characters per local request" : "Maximum document size in characters", value: $preferences.languageToolCharacterLimit, format: .number)
                                    .labelsHidden()
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.leading)
                                    .frame(width: 110)
                                    .settingAnchor("Maximum document size")
                                    .focused($editingLimit)
                                    .onSubmit { clampCharacterLimit() }
                                Text("characters")
                                    .foregroundStyle(.secondary)
                            }
                            Text(usesLocalServer
                                ? "Longer text is checked in parts, up to the \(GrammarTextLimit.maximum)-character editor limit."
                                : "Documents over this size stay on your Mac and skip grammar checking.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)

                LocalServerSetup()
                    .settingAnchor("Local server setup")

                HStack(spacing: 12) {
                    Button(action: testConnection) {
                        HStack(spacing: 6) {
                            if connectionTest != nil {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text("Test Connection")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(connectionTest != nil || addressChanged)
                    .help("Check a sample sentence with the current server and language.")
                    .settingAnchor("Test connection")

                    Spacer(minLength: 4)
                    statusLabel
                }
            }
        } header: {
            GrammarSettingsHeader(title: "Grammar engine", icon: "text.badge.checkmark",
                                  detail: "Choose what checks spelling and grammar in your apps, browser, and Sketch Pad.")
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

    private func engineCard(_ engine: GrammarEngineSelection) -> some View {
        let selected = preferences.selectedGrammarEngine == engine
        let detail: LocalizedStringKey = engine == .harper
            ? "Built into TextWarden. Checks English offline on your Mac."
            : "Checks multiple languages. Set up a server on this Mac to get started."
        let outline = RoundedRectangle(cornerRadius: 9, style: .continuous)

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
                        Image(systemName: "checkmark")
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
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(selected ? Color.accentColor.opacity(0.09) : Color(nsColor: .controlBackgroundColor), in: outline)
            .overlay {
                outline.strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(outline)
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
        if !addressChanged {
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
    @State private var editingIgnoredLanguages = false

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
                    Button("Edit…") { editingIgnoredLanguages = true }
                        .accessibilityLabel("Edit languages to ignore")
                } label: {
                    Text("Languages to ignore")
                    Text(ignoredLanguagesSummary)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(ignoredLanguagesSummary)
                }
                .settingAnchor("Languages to ignore")
                .sheet(isPresented: $editingIgnoredLanguages) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Languages to ignore").font(.title2.bold())
                        LanguageSelectorView(selectedLanguageCodes: $preferences.excludedLanguages)
                        HStack {
                            Spacer()
                            Button("Done") { editingIgnoredLanguages = false }
                                .keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(20)
                    .frame(width: 440)
                    .onExitCommand { editingIgnoredLanguages = false }
                }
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
                Text("LanguageTool detects the language of each text.")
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
    @State private var copied = false

    private let install = "brew install languagetool"
    private let start = "brew services start languagetool"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                expanded.toggle()
            } label: {
                HStack {
                    Label("Set up a local server", systemImage: "terminal")
                    Spacer()
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")

            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    Text("If you already have a server, enter its address, click Save Address, then click Test Connection. To run a new local server, install [Homebrew](https://brew.sh/#install) first, then run these commands in Terminal. The second command starts the server now and at login.")
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        GridRow {
                            Text("Install").foregroundStyle(.secondary)
                            Text(install).monospaced().textSelection(.enabled)
                        }
                        GridRow {
                            Text("Start").foregroundStyle(.secondary)
                            Text(start).monospaced().textSelection(.enabled)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background, in: RoundedRectangle(cornerRadius: 6))

                    HStack(spacing: 14) {
                        Button {
                            ClipboardManager.copy([install, start].joined(separator: "\n"))
                            copied = true
                        } label: {
                            Label(copied ? "Copied" : "Copy commands", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        if let guide = URL(string: "https://dev.languagetool.org/http-server") {
                            Link("LanguageTool server guide", destination: guide)
                        }
                    }
                    Text("Keep the server address at \(LanguageToolConfiguration.defaultEndpointString), then select Test Connection.")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .padding(.vertical, 6)
            }
        }
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            copied = false
        }
    }
}
