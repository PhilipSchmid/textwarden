import SwiftUI

struct WritingProviderSetup: View {
    @ObservedObject var settings: WritingSettings
    @Environment(\.dismiss) private var dismiss
    private enum Step { case provider, connection, model, route, review }
    @State private var step = Step.provider
    @State private var draft = WritingConnection()
    @State private var key = ""
    @State private var savedID: String?
    @State private var models: [WritingModelChoice] = []
    @State private var routes: [WritingModelChoice] = []
    @State private var search = ""
    @State private var manual = false
    @State private var error = ""
    @State private var busy = false
    @State private var task: Task<Void, Never>?

    private var saved: Bool {
        savedID != nil && savedID == draft.credentialID
    }

    private var needsKey: Bool {
        !draft.provider.customServer && draft.provider != .apple && !saved && key.isEmpty
    }

    private var selectedID: String {
        step == .route ? draft.upstream : draft.model
    }

    private var heading: String {
        switch step {
        case .provider: DisplayLanguage.text("Choose a writing provider")
        case .connection: DisplayLanguage.formatted("Connect to \(draft.provider.title)")
        case .model: DisplayLanguage.text("Choose a model")
        case .route: DisplayLanguage.text("Choose an upstream provider")
        case .review: DisplayLanguage.text("Review connection")
        }
    }

    private var stepCount: Int {
        draft.provider == .apple ? 2 : draft.provider == .openRouter ? 5 : 4
    }

    private var stepNumber: Int {
        switch step {
        case .provider: 1
        case .connection: 2
        case .model: 3
        case .route: 4
        case .review: stepCount
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                if step != .provider {
                    HStack {
                        Text(draft.provider.title)
                        Spacer()
                        Text("Step \(stepNumber) of \(stepCount)")
                    }.font(.subheadline).foregroundStyle(.secondary)
                }
                Text(heading).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            }.padding(.horizontal, 24).padding(.vertical, 18)
            Divider()
            Group {
                switch step {
                case .provider:
                    VStack(alignment: .leading, spacing: 9) {
                        providerGroup("Built in", [.apple])
                        providerGroup("Hosted services", [.openAI, .anthropic, .xAI, .openRouter])
                        providerGroup("Your server", [.ollama, .compatible])
                    }.padding(.horizontal, 20).padding(.vertical, 14)
                case .connection: connectionForm
                case .model, .route: choiceList
                case .review: reviewForm
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !error.isEmpty {
                Label(error, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.bottom, 10)
            }
            Divider()
            HStack {
                Button("Cancel") { cancel(); dismiss() }.keyboardShortcut(.cancelAction).disabled(step == .review && busy)
                if step != .provider { Button("Back") { back() }.disabled(step == .review && busy) }
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel("Loading") }
                switch step {
                case .provider: EmptyView()
                case .connection:
                    Button("Browse models") { loadChoices(route: false) }
                        .disabled(draft.baseURL == nil || (needsKey && draft.provider != .openRouter))
                        .keyboardShortcut(.defaultAction)
                case .model, .route:
                    Button("Continue") {
                        if step == .model, draft.provider == .openRouter {
                            loadChoices(route: true)
                        } else {
                            changeStep(.review)
                        }
                    }.disabled(!validSelection || busy).keyboardShortcut(.defaultAction)
                case .review:
                    Button("Use provider") { apply() }.disabled(needsKey || busy).keyboardShortcut(.defaultAction)
                }
            }.padding(16)
        }
        .frame(minWidth: 460, idealWidth: 510, maxWidth: 560, minHeight: 440, idealHeight: 600, maxHeight: 640)
        .task(id: draft.credentialID) {
            savedID = nil
            let selected = draft
            guard selected.baseURL?.scheme == "https" else { return }
            let found = await Task.detached { WritingCredential.exists(selected) }.value
            if !Task.isCancelled, found { savedID = selected.credentialID }
        }
        .interactiveDismissDisabled(step == .review && busy)
        .onDisappear { cancel(); key = "" }
    }

    private func providerGroup(_ title: LocalizedStringKey, _ providers: [WritingProvider]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline).foregroundStyle(.secondary).padding(.bottom, 3)
            ForEach(providers) { provider in
                Button {
                    draft = settings.connection.provider == provider ? settings.connection : WritingConnection(provider)
                    key = ""; models = []; routes = []
                    changeStep(provider == .apple ? .review : .connection)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: provider == .apple ? "sparkles" : provider.symbol)
                            .frame(width: 26).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(provider.title).font(.body.weight(.medium))
                            Text(provider.subtitle).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if provider == settings.connection.provider { Text("Active").font(.caption).foregroundStyle(.secondary) }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal, 10).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(provider.title).accessibilityHint(provider.subtitle)
            }
        }
    }

    private var connectionForm: some View {
        Form {
            Section("Connection") {
                if draft.provider.customServer {
                    TextField("Server URL", text: $draft.address)
                        .accessibilityLabel("Server URL")
                        .onChange(of: draft.address) { key = ""; savedID = nil; draft.model = ""; error = "" }
                    Text("Use the API base URL, including /v1. Servers outside this Mac require HTTPS.").font(.callout).foregroundStyle(.secondary)
                } else {
                    LabeledContent("Service", value: draft.baseURL?.host ?? draft.provider.title)
                }
                if draft.baseURL?.scheme == "https" { credentialField }
            }
            Section {
                Label(draft.provider == .ollama ? DisplayLanguage.text("Browse models installed on your server.") : DisplayLanguage.text("Browse the models available from this service."), systemImage: "list.bullet")
                Text("Browsing sends a catalog request without any writing or generation charges.").font(.callout).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }

    private var keyPage: URL? {
        switch draft.provider {
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        case .anthropic: URL(string: "https://platform.claude.com/keys/api-keys")
        case .xAI: URL(string: "https://console.x.ai/")
        case .openRouter: URL(string: "https://openrouter.ai/settings/keys")
        default: nil
        }
    }

    private var credentialField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(draft.provider.customServer || draft.provider == .openRouter && step == .connection ? DisplayLanguage.text("API key (optional for browsing)") : DisplayLanguage.text("API key")).font(.headline)
            SecureField(saved ? DisplayLanguage.text("Use saved key or enter a replacement") : DisplayLanguage.text("Enter API key"), text: $key)
                .textContentType(.password).textFieldStyle(.roundedBorder).accessibilityLabel("API key")
            if let keyPage {
                Link("Manage \(draft.provider.title) API keys", destination: keyPage)
            }
            Group {
                if BuildInfo.isDevelopment {
                    Text("TextWarden Dev keeps API keys in memory until you quit. Enter the key again after relaunching.")
                } else {
                    Text(saved ? DisplayLanguage.text("A key for this destination is saved in this Mac’s Keychain.") : DisplayLanguage.text("A new key is saved to this Mac’s Keychain when you choose Use provider."))
                }
            }.font(.callout).foregroundStyle(.secondary)
        }
    }

    private var choiceList: some View {
        let route = step == .route
        let choices = route ? routes : models
        let visible = search.isEmpty ? choices : choices.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search) }
        return VStack(alignment: .leading, spacing: 10) {
            if route {
                Text("Only the selected upstream receives requests. Routes above TextWarden’s price ceilings are excluded.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if manual {
                Text(route ? DisplayLanguage.text("Upstream routing slug") : DisplayLanguage.text("Model ID")).font(.headline)
                TextField(route ? DisplayLanguage.text("Upstream slug") : DisplayLanguage.text("Model ID"), text: route ? $draft.upstream : $draft.model)
                    .textFieldStyle(.roundedBorder)
                Spacer()
            } else {
                HStack {
                    TextField(route ? DisplayLanguage.text("Search upstream providers") : DisplayLanguage.text("Search models"), text: $search)
                        .textFieldStyle(.roundedBorder)
                    Button { loadChoices(route: route) } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh catalog").accessibilityLabel("Refresh catalog").disabled(busy)
                }
                if visible.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: busy ? "network" : "magnifyingglass").font(.title2)
                        Text(busy ? DisplayLanguage.text("Loading catalog…") : search.isEmpty ? (route ? DisplayLanguage.text("No eligible upstream providers") : DisplayLanguage.text("No models available")) : DisplayLanguage.text("No matches"))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(.secondary)
                } else {
                    List(selection: Binding<String?>(get: { selectedID }, set: { new in
                        guard let new else { return }
                        if route {
                            draft.upstream = new
                        } else if new != draft.model {
                            draft.model = new
                            draft.upstream = ""
                            routes = []
                        }
                    })) {
                        ForEach(visible) { choice in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(choice.name)
                                    if !route, choice.id == draft.provider.defaultModel { Text("Suggested").font(.caption).foregroundStyle(.secondary) }
                                    Spacer()
                                    if let detail = choice.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                                }
                                if choice.name != choice.id { Text(choice.id).font(.caption).foregroundStyle(.secondary) }
                            }.padding(.vertical, 3).tag(choice.id)
                        }
                    }.listStyle(.inset(alternatesRowBackgrounds: false))
                }
            }
            Button(manual ? DisplayLanguage.text("Back to catalog") : (route ? DisplayLanguage.text("Enter an upstream slug manually…") : DisplayLanguage.text("Enter a model ID manually…"))) {
                cancel(); error = ""; manual.toggle()
            }.buttonStyle(.link)
        }.padding(20)
    }

    private var validSelection: Bool {
        var candidate = draft
        if step == .model { candidate.upstream = "catalog" }
        return (try? candidate.validate()) != nil && (manual || (step == .model ? models : routes).contains(where: { $0.id == selectedID }))
    }

    private var reviewForm: some View {
        Form {
            Section("Writing connection") {
                LabeledContent("Provider", value: draft.provider.title)
                if draft.provider == .apple {
                    LabeledContent("Model", value: DisplayLanguage.text("Managed by macOS"))
                    LabeledContent("Processing", value: DisplayLanguage.text("On this Mac"))
                } else {
                    LabeledContent("Model", value: draft.model)
                    LabeledContent("Server", value: draft.baseURL?.absoluteString ?? "")
                    if draft.provider == .openRouter { LabeledContent("Upstream", value: draft.upstream) }
                }
            }
            if draft.provider == .openRouter, !saved {
                Section { credentialField }
            }
            Section {
                Text(draft.provider == .apple ? DisplayLanguage.text("Apple Intelligence uses the system model for style review, Quick Rewrite and AI Compose.") :
                    DisplayLanguage.text("Quick Rewrite sends your selection. Compose sends the instruction and any selection. A style review can send the current editor text. Your provider may retain requests."))
                if draft.isLocalOllama {
                    Text("Local Ollama requests count toward usage and cost $0. The allowance applies to paid providers.")
                } else if draft.provider != .apple {
                    Text("Monthly allowance: \(settings.limit.formatted(.currency(code: "USD")))").font(.headline)
                }
            }.font(.callout)
        }.formStyle(.grouped)
    }

    private func cancel() {
        task?.cancel(); task = nil; busy = false
    }

    private func changeStep(_ next: Step) {
        cancel(); step = next; search = ""; error = ""; manual = false
    }

    private func back() {
        switch step {
        case .provider: break
        case .connection: key = ""; changeStep(.provider)
        case .model: changeStep(.connection)
        case .route: changeStep(.model)
        case .review:
            changeStep(draft.provider == .apple ? .provider : draft.provider == .openRouter ? .route : .model)
            manual = step != .provider && !(step == .route ? routes : models).contains { $0.id == selectedID }
        }
    }

    private func loadChoices(route: Bool) {
        if step == .connection { models = []; routes = [] }
        if route, step == .model { routes = [] }
        changeStep(route ? .route : .model)
        busy = true
        let selected = draft
        let entered = key.isEmpty ? nil : key
        task = Task {
            do {
                let transport = WritingTransport.transport(for: selected)
                let found = try await (route ? transport.routingChoices(for: selected) : transport.modelChoices(for: selected, enteredKey: entered))
                try Task.checkCancellation()
                if route { routes = found } else { models = found }
                if found.count == 1, let only = found.first {
                    if route { draft.upstream = only.id } else { draft.model = only.id }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = Self.message(for: error)
            }
            busy = false
        }
    }

    private func apply() {
        let selected = draft
        let entered = key
        busy = true
        task = Task {
            do {
                if selected.provider != .apple { try selected.validate() }
                if !entered.isEmpty {
                    try await Task.detached { try WritingCredential.save(entered, for: selected) }.value
                    if settings.connection.credentialID == selected.credentialID {
                        settings.verified(false)
                        settings.invalidate()
                    }
                }
                try settings.select(selected)
                key = ""
                dismiss()
            } catch {
                self.error = Self.message(for: error)
                busy = false
            }
        }
    }

    static func message(for error: Error) -> String {
        if error is CancellationError { return DisplayLanguage.text("Cancelled.") }
        if case LanguageToolError.busy = error { return DisplayLanguage.text("The provider is busy. Wait before refreshing.") }
        return (error as? WritingFailure)?.localizedDescription ?? DisplayLanguage.text("Could not contact the provider. Check the connection and try again.")
    }
}
