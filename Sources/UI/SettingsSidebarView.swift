import SwiftUI

struct PreferencesView: View {
    @ObservedObject var controller = PreferencesWindowController.shared
    @ObservedObject private var preferences = UserPreferences.shared
    @ObservedObject private var vocabulary = CustomVocabulary.shared
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var installedApps: [SettingsSearchItem] = []
    @State private var highlighted: String?

    private var searching: Bool {
        controller.isSearching
    }

    private var resultGroups: [(page: SettingsTab, items: [SettingsSearchItem])] {
        guard searching else { return [] }
        let entries = SettingsSearchItem.catalog(preferences: preferences, words: vocabulary.dictionaryWords(including: preferences), writing: WritingSettings.shared.connection)
        let matches = SettingsSearchItem.matches(entries + installedApps, query: controller.query, locale: locale)
        let grouped = Dictionary(grouping: matches, by: \.page)
        var seen = Set<SettingsTab>()
        return matches.compactMap { item in
            guard seen.insert(item.page).inserted else { return nil }
            return (item.page, grouped[item.page] ?? [])
        }
    }

    var body: some View {
        let groups = resultGroups
        let results = groups.flatMap(\.items)
        NavigationSplitView(columnVisibility: .constant(.all)) {
            VStack(alignment: .leading, spacing: 0) {
                SearchField(text: $controller.query, placeholder: "Search settings", focusRequest: controller.searchFocusRequest) { command in
                    switch command {
                    case #selector(NSResponder.moveDown(_:)): return move(1, in: results)
                    case #selector(NSResponder.moveUp(_:)): return move(-1, in: results)
                    case #selector(NSResponder.insertNewline(_:)):
                        guard !results.isEmpty else { return false }
                        openHighlighted(results)
                        return true
                    case #selector(NSResponder.cancelOperation(_:)):
                        controller.query = ""
                        return true
                    default: return false
                    }
                }
                .help("Search all settings (⌘F)")
                .accessibilityLabel("Search settings")
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
                HStack(spacing: 6) {
                    TextWardenIcon.logo.renderingMode(.original)
                        .resizable().scaledToFit()
                        // The mascot occupies the center two-thirds of its canvas.
                        .frame(width: 54, height: 54)
                        .frame(width: 36, height: 36)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("TextWarden").font(.headline)
                        Text("Settings").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                List(selection: Binding<SettingsTab?>(
                    get: { searching ? nil : controller.selectedTab },
                    set: { if let page = $0 { controller.selectTab(page) } }
                )) {
                    ForEach(SettingsTab.groups.indices, id: \.self) { index in
                        let group = SettingsTab.groups[index]
                        Section {
                            ForEach(group.pages, id: \.self) { page in
                                Label(LocalizedStringKey(page.label.title), systemImage: page.label.symbol)
                                    .fontWeight(controller.selectedTab == page && !searching ? .semibold : .regular)
                                    .listRowSeparator(.hidden)
                                    .tag(page)
                                    .accessibilityIdentifier("settings.page.\(page.rawValue)")
                            }
                        } header: {
                            if let title = group.title { Text(LocalizedStringKey(title)) }
                        }
                    }
                }
                .listStyle(.inset)
                .environment(\.defaultMinListRowHeight, 30)
                .scrollContentBackground(.hidden)
            }
            .padding(.top, 8)
            .frame(minWidth: 232, maxWidth: .infinity)
            .navigationSplitViewColumnWidth(min: 232, ideal: 232, max: 232)
            .background(.regularMaterial, ignoresSafeAreaEdges: .top)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ZStack {
                detail
                    .id(controller.selectedTab)
                    .environment(\.settingsDestination, searching ? nil : controller.destination?.destination)
                    .scrollContentBackground(.hidden)
                    .opacity(searching ? 0 : 1)
                    .accessibilityHidden(searching)
                    .allowsHitTesting(!searching)
                if searching {
                    if results.isEmpty {
                        ContentUnavailableView.search(text: controller.query)
                    } else {
                        ScrollViewReader { proxy in
                            List {
                                ForEach(groups, id: \.page) { group in
                                    Section(LocalizedStringKey(group.page.label.title)) {
                                        ForEach(group.items) { item in
                                            Button { controller.open(item) } label: {
                                                HStack {
                                                    VStack(alignment: .leading, spacing: 3) {
                                                        Text(verbatim: item.displayTitle)
                                                        Text(item.searchDetail)
                                                            .font(.caption).foregroundStyle(.secondary)
                                                    }
                                                    Spacer()
                                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                                }
                                                .padding(6)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .listRowBackground((highlighted ?? results.first?.id) == item.id ? Color.accentColor.opacity(0.16) : Color.clear)
                                            .id(item.id)
                                        }
                                    }
                                }
                            }
                            .listStyle(.inset)
                            .onChange(of: highlighted) { if let highlighted { proxy.scrollTo(highlighted) } }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .navigationTitle(Text(verbatim: DisplayLanguage.text(controller.isSearching ? "Search Results" : controller.selectedTab.label.title, in: locale.identifier)))
            .toolbarBackground(.visible, for: .windowToolbar)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button("Back", systemImage: "chevron.backward") {
                        controller.goBack()
                    }
                    .disabled(controller.panel != nil || !controller.canGoBack)
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Back (⌘[)")
                    Button("Forward", systemImage: "chevron.forward") {
                        controller.goForward()
                    }
                    .disabled(controller.panel != nil || !controller.canGoForward)
                    .keyboardShortcut("]", modifiers: .command)
                    .help("Forward (⌘])")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        // AppKit's split view caches its column geometry. Recreate it when its leading edge changes.
        .id(layoutDirection)
        .frame(minWidth: 790, minHeight: 500)
        .background(Color(nsColor: .windowBackgroundColor))
        .background {
            Button("Find in Settings") { controller.searchFocusRequest += 1 }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0).accessibilityHidden(true)
        }
        .environmentObject(controller)
        .disabled(controller.panel != nil)
        .accessibilityHidden(controller.panel != nil)
        .overlay {
            if let panel = controller.panel {
                panelOverlay(panel)
            }
        }
        .onExitCommand {
            if controller.panel != nil {
                controller.panel = nil
            } else if searching {
                controller.query = ""
                controller.searchFocusRequest += 1
            } else if controller.destination != nil {
                controller.goBack()
                if !searching { controller.searchFocusRequest += 1 }
            }
        }
        .onChange(of: controller.query) { highlighted = nil }
        .task(id: searching) {
            guard searching else { return }
            let ids = ApplicationSettingsView.applicationIDs(preferences: preferences)
            let entries = await Task.detached(priority: .userInitiated) { SettingsSearchItem.applications(ids) }.value
            if !Task.isCancelled { installedApps = entries }
        }
    }

    private func panelOverlay(_ panel: SettingsPanel) -> some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.28)
                    .ignoresSafeArea(.container, edges: .top)
                    .onTapGesture { controller.panel = nil }
                    .accessibilityHidden(true)
                VStack(alignment: .trailing, spacing: 16) {
                    switch panel {
                    case .ignoredLanguages:
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Languages to ignore").font(.title2.bold())
                            LanguageSelectorView(selectedLanguageCodes: $preferences.excludedLanguages,
                                                 maxHeight: min(300, max(80, geometry.size.height - 210)),
                                                 dismissEditor: { controller.panel = nil })
                        }
                    case let .browserExtension(bundleID, name):
                        ViewThatFits(in: .vertical) {
                            BrowserExtensionSetupView(bundleID: bundleID, name: name)
                                .fixedSize(horizontal: false, vertical: true)
                            ScrollView { BrowserExtensionSetupView(bundleID: bundleID, name: name) }
                        }
                    }
                    Button("Done") { controller.panel = nil }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(20)
                .frame(width: min(460, geometry.size.width - 32))
                .background {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.regularMaterial)
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                }
                .padding(16)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityIdentifier("settings.subpanel")
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch controller.selectedTab {
        case .general: GeneralPreferencesView(preferences: preferences)
        case .appearance: AppearanceSettingsView(preferences: preferences)
        case .shortcuts: KeyboardShortcutsSettingsView(preferences: preferences)
        case .grammar: SpellCheckingView()
        case .dictionary: DictionarySettingsView()
        case .style: StyleCheckingSettingsView()
        case .writingProviders: WritingProviderSettings()
        case .applications:
            ApplicationSettingsView(preferences: preferences, initialFilter: appFilter)
        case .browser: BrowserSettingsView()
        case .websites: WebsiteSettingsView(preferences: preferences)
        case .statistics: StatisticsView()
        case .diagnostics: DiagnosticsView(preferences: preferences)
        case .about: AboutView()
        }
    }

    private var appFilter: String {
        guard let anchor = controller.destination?.anchor else { return "" }
        for prefix in ["app:", "app-underlines:"] where anchor.hasPrefix(prefix) {
            return String(anchor.dropFirst(prefix.count))
        }
        return ""
    }

    private func move(_ step: Int, in results: [SettingsSearchItem]) -> Bool {
        guard !results.isEmpty else { return false }
        let current = results.firstIndex { $0.id == highlighted } ?? 0
        highlighted = results[min(max(0, current + step), results.count - 1)].id
        return true
    }

    private func openHighlighted(_ results: [SettingsSearchItem]) {
        if let item = results.first(where: { $0.id == highlighted }) ?? results.first { controller.open(item) }
    }
}
