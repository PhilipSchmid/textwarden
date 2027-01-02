import SwiftUI

struct WritingProviderSetup: View {
    @ObservedObject var settings: WritingSettings
    @Environment(\.dismiss) private var dismiss
    private enum Step { case provider, connection, model, route, review }
    @State private var step = Step.provider
    @State private var draft = WritingConnection()
    @State private var key = ""
    @State private var savedID: String?
    @State private var replacingKey = false
    @State private var models: [WritingModelChoice] = []
    @State private var routes: [WritingModelChoice] = []
    @State private var search = ""
    @State private var approvedBilling: WritingConnection?
    @State private var fetchedAt = Date.distantPast
    @State private var manual = false
    @State private var error = ""
    @State private var busy = false
    @State private var appleStatus: StyleEngineStatus = .unknown("")
    @State private var task: Task<Void, Never>?

    private var saved: Bool {
        savedID != nil && savedID == draft.credentialID
    }

    private var needsKey: Bool {
        !draft.provider.customServer && draft.provider != .apple && (!saved || replacingKey) && key.isEmpty
    }

    private var billingConfirmed: Bool {
        draft.allowsManagedBilling && approvedBilling == draft
    }

    private var canActivate: Bool {
        if draft.provider == .apple || draft.isLocalOllama { return true }
        if draft.requiresManagedBilling { return billingConfirmed }
        return selectedQuote?.valid(for: draft) == true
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

    private var sheetHeight: CGFloat {
        switch step {
        case .connection:
            draft.provider.customServer && draft.baseURL?.scheme == "https" ? 420 : 300
        case .review:
            if draft.provider == .apple {
                330
            } else if draft.provider == .openRouter {
                !saved || replacingKey ? 610 : 490
            } else {
                draft.isLocalOllama ? 360 : draft.requiresManagedBilling ? 480 : 455
            }
        case .provider:
            560
        case .route, .model:
            if manual {
                260
            } else {
                // Leave room for the search field and manual entry link, plus up to seven rows.
                min(542, (step == .route ? 300 : 257) + CGFloat(max(2, choices.count)) * 42) + (draft.provider.hasOfficialPricing ? 30 : 0)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: step == .provider || draft.provider == .apple ? "sparkles" : draft.provider.symbol)
                    .font(.title2).foregroundStyle(Color.accentColor)
                    .frame(width: 40, height: 40)
                    .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(heading).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if step == .connection, !draft.provider.customServer {
                        Text(draft.provider.endpoint).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    } else if step == .route {
                        Text(draft.model).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    } else if step != .provider, step != .connection {
                        Text(draft.provider.title).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if step == .provider {
                    Text("Step 1").font(.callout).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text("Step \(stepNumber) of \(stepCount)").font(.callout).foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            ForEach(1 ... stepCount, id: \.self) { index in
                                Capsule().fill(index <= stepNumber ? Color.accentColor : Color.secondary.opacity(0.25))
                                    .frame(width: 17, height: 4)
                            }
                        }.accessibilityHidden(true)
                    }.fixedSize()
                }
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            Group {
                switch step {
                case .provider:
                    ScrollView {
                        VStack(alignment: .leading, spacing: 9) {
                            providerGroup("Built in", [.apple])
                            providerGroup("Hosted services", [.openAI, .anthropic, .xAI, .openRouter, .lumo])
                            providerGroup("Your server", [.ollama, .compatible])
                        }.padding(.horizontal, 20).padding(.vertical, 14)
                    }
                case .connection: connectionForm
                case .model, .route: choiceList
                case .review: reviewForm
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !error.isEmpty, step != .model, step != .route {
                Label(error, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.bottom, 10)
            }
            Divider()
            HStack {
                Button("Cancel") { cancel(); dismiss() }.keyboardShortcut(.cancelAction).disabled(step == .review && busy)
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel("Loading") }
                if step != .provider { Button("Back") { back() }.disabled(step == .review && busy) }
                switch step {
                case .provider: EmptyView()
                case .connection:
                    Button("Browse models") { loadChoices(route: false) }
                        .disabled(draft.baseURL == nil || (draft.requiresManagedBilling && !draft.allowsManagedBilling) || (needsKey && draft.provider != .openRouter))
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
                    Button("Use provider") { apply() }.disabled(needsKey || busy || !canActivate).keyboardShortcut(.defaultAction)
                }
            }.padding(.horizontal, 22).padding(.vertical, 16)
        }
        .frame(minWidth: 540, idealWidth: 560, maxWidth: 660)
        .frame(height: sheetHeight)
        .task(id: draft.credentialID) {
            savedID = nil
            let selected = draft
            guard selected.baseURL?.scheme == "https" else { return }
            let found = await Task.detached { WritingCredential.exists(selected) }.value
            if !Task.isCancelled, found {
                savedID = selected.credentialID
                // A slow Keychain lookup must not hide a replacement the user already typed.
                if !key.isEmpty { replacingKey = true }
            }
        }
        .task(id: step) {
            if step == .review, draft.provider == .apple {
                if #available(macOS 26, *) {
                    appleStatus = FoundationModelsEngine().status
                } else {
                    appleStatus = .unknown(DisplayLanguage.text("Apple Intelligence requires macOS 26."))
                }
            }
        }
        .interactiveDismissDisabled(step == .review && busy)
        .onDisappear { cancel(); key = ""; models = []; routes = [] }
    }

    private func providerGroup(_ title: LocalizedStringKey, _ providers: [WritingProvider]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline).foregroundStyle(.secondary).padding(.bottom, 3)
            ForEach(providers) { provider in
                Button {
                    draft = settings.connection.provider == provider ? settings.connection : WritingConnection(provider)
                    key = ""; replacingKey = false; models = []; routes = []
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
                        if provider == settings.connection.provider { Label("Active", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(Color.accentColor) }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal, 10).frame(minHeight: 44).contentShape(Rectangle())
                        .background(provider == settings.connection.provider ? Color.accentColor.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).accessibilityLabel(provider.title).accessibilityHint(provider.subtitle)
                    .accessibilityAddTraits(provider == settings.connection.provider ? .isSelected : [])
            }
        }
    }

    private var connectionForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if draft.provider.customServer {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Server URL").font(.headline)
                        TextField("Server URL", text: $draft.address)
                            .textFieldStyle(.roundedBorder).controlSize(.large)
                            .onChange(of: draft.address) {
                                key = ""; savedID = nil; replacingKey = false; draft.model = ""; error = ""
                            }
                        Text("Use the API base URL, including /v1. Servers outside this Mac require HTTPS.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                if draft.baseURL != nil, draft.requiresManagedBilling, !draft.allowsManagedBilling {
                    Label("Choose the official provider to use this address.", systemImage: "exclamationmark.triangle").font(.callout)
                } else if draft.baseURL?.scheme == "https" { credentialField }
                Label("Browsing sends a catalog request without any writing or generation charges.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(22)
        }
    }

    private var keyPage: URL? {
        switch draft.provider {
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        case .anthropic: URL(string: "https://platform.claude.com/keys/api-keys")
        case .xAI: URL(string: "https://console.x.ai/")
        case .lumo: URL(string: "https://lumo.proton.me/docs/api")
        case .openRouter: URL(string: "https://openrouter.ai/settings/keys")
        default: nil
        }
    }

    private var credentialField: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text((draft.provider.customServer || draft.provider == .openRouter) && step == .connection && !saved ? DisplayLanguage.text("API key (optional for browsing)") : DisplayLanguage.text("API key")).font(.headline)
                Spacer()
                if let keyPage {
                    Link("Manage \(draft.provider.title) API keys", destination: keyPage).font(.callout)
                }
            }
            if saved, !replacingKey {
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                    Text(BuildInfo.isDevelopment ? DisplayLanguage.text("In memory until quit") : DisplayLanguage.text("Saved in Keychain"))
                    Spacer()
                    Button("Replace") { replacingKey = true }
                }
                .padding(12)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            } else {
                HStack {
                    SecureField("Enter API key", text: $key)
                        .labelsHidden().textContentType(.password).textFieldStyle(.roundedBorder)
                        .controlSize(.large).accessibilityLabel("API key")
                    if saved {
                        Button("Use saved key") { key = ""; replacingKey = false }
                    }
                }
                Group {
                    if BuildInfo.isDevelopment {
                        Text("TextWarden Dev keeps API keys in memory until you quit. Enter the key again after relaunching.")
                    } else {
                        Text("A new key is saved to this Mac’s Keychain when you choose Use provider.")
                    }
                }.font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var selectedQuote: WritingQuote? {
        let route = draft.provider == .openRouter
        let entry = (route ? routes : models).first { $0.id == (route ? draft.upstream : draft.model) }
        return WritingQuote(draft, rates: entry?.rates, now: fetchedAt)
    }

    private var choices: [WritingModelChoice] {
        step == .route ? routes : models
    }

    private var visibleChoices: [WritingModelChoice] {
        WritingModelChoice.matching(choices, search: search)
    }

    private var selection: Binding<String> {
        Binding(get: { selectedID }, set: { value in
            if step == .route {
                draft.upstream = value
            } else if draft.model != value {
                draft.model = value
                draft.upstream = ""
                routes = []
            }
        })
    }

    private var choiceList: some View {
        let route = step == .route
        return VStack(alignment: .leading, spacing: 14) {
            if route {
                Label("OpenRouter uses only this route and caps its token prices at the rates shown.", systemImage: "arrow.triangle.branch")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if manual {
                HStack {
                    Text("Model ID").font(.headline)
                    Spacer()
                    Button("Back to catalog") {
                        if choices.isEmpty {
                            loadChoices(route: route)
                        } else {
                            manual = false
                            search = ""
                        }
                    }.buttonStyle(.link)
                }
                TextField("Model ID", text: selection)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                if !selectedID.isEmpty, !validSelection {
                    Label(WritingFailure.invalidConfiguration.localizedDescription, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            } else {
                HStack {
                    TextField(route ? DisplayLanguage.text("Search upstream providers") : DisplayLanguage.text("Search models"), text: $search)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                    Button { loadChoices(route: route) } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh catalog").accessibilityLabel("Refresh catalog").disabled(busy)
                }
                if draft.provider.hasOfficialPricing, !choices.isEmpty {
                    HStack(spacing: 10) {
                        Text("USD per 1M tokens")
                        Spacer()
                        Text("Input tokens").frame(width: 88, alignment: .trailing)
                        Text("Output tokens").frame(width: 88, alignment: .trailing)
                    }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16)
                }
                catalog
                if draft.provider.hasOfficialPricing {
                    if !route {
                        Text("Only models with published prices are shown.").font(.callout).foregroundStyle(.secondary)
                    }
                } else {
                    Button("Enter a model ID manually…") {
                        cancel(); error = ""; manual = true
                    }.buttonStyle(.link)
                }
            }
        }.padding(.horizontal, 22).padding(.vertical, 18)
    }

    @ViewBuilder private var catalog: some View {
        let visible = visibleChoices
        if visible.isEmpty {
            VStack(spacing: 8) {
                if busy {
                    Text("Loading catalog…")
                } else if error.isEmpty {
                    Image(systemName: "magnifyingglass").font(.title2)
                    Text(!search.isEmpty ? DisplayLanguage.text("No matches") : step == .route ? DisplayLanguage.text("No eligible upstream providers") : DisplayLanguage.text("No models available"))
                } else {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Retry") { loadChoices(route: step == .route) }
                        .foregroundStyle(.primary)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(.secondary)
        } else {
            ScrollViewReader { proxy in
                List(visible, selection: Binding<String?>(get: { selectedID }, set: { if let id = $0 { selection.wrappedValue = id } })) { choice in
                    HStack(spacing: 10) {
                        Image(systemName: choice.id == selectedID ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(choice.id == selectedID ? Color.accentColor : Color.secondary.opacity(0.5))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(choice.name).fontWeight(choice.id == selectedID ? .semibold : .regular)
                            if choice.name != choice.id {
                                Text(choice.id).font(.callout).foregroundStyle(.secondary)
                            }
                        }.lineLimit(2).truncationMode(.middle).help(choice.id)
                        Spacer(minLength: 4)
                        if let price = choice.rates {
                            Text(WritingRates.display(price.input)).frame(width: 88, alignment: .trailing)
                            Text(WritingRates.display(price.output)).frame(width: 88, alignment: .trailing)
                        } else if let detail = choice.detail {
                            Text(detail).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .monospacedDigit().frame(minHeight: 34).contentShape(Rectangle()).tag(choice.id)
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
                .scrollContentBackground(.hidden)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                .task {
                    if visible.contains(where: { $0.id == selectedID }) { proxy.scrollTo(selectedID) }
                }
            }
        }
    }

    private var validSelection: Bool {
        var candidate = draft
        if step == .model { candidate.upstream = "catalog" }
        return (try? candidate.validate()) != nil && ((manual && draft.provider.customServer) || visibleChoices.contains { $0.id == selectedID })
    }

    private var reviewForm: some View {
        Form {
            Section {
                if draft.provider == .apple {
                    LabeledContent("Model", value: DisplayLanguage.text("Managed by macOS"))
                    LabeledContent("Processing", value: DisplayLanguage.text("On this Mac · No usage charges"))
                    LabeledContent("Status") {
                        Label(appleStatus.userMessage, systemImage: appleStatus.symbolName)
                            .foregroundStyle(appleStatus.isAvailable ? Color.green : Color.secondary)
                    }
                } else {
                    LabeledContent("Model") {
                        Text(draft.model).fontWeight(.medium).textSelection(.enabled)
                    }
                    LabeledContent("Server") {
                        Text(draft.baseURL?.absoluteString ?? "").textSelection(.enabled)
                    }
                    if draft.provider == .openRouter { LabeledContent("Upstream", value: draft.upstream) }
                    if let selectedQuote { WritingPriceSummary(quote: selectedQuote) }
                    if draft.isLocalOllama {
                        LabeledContent("Processing", value: DisplayLanguage.text("On this Mac"))
                    } else if draft.provider.hasOfficialPricing {
                        LabeledContent("Monthly allowance", value: settings.limit.formatted(.currency(code: "USD")))
                    }
                }
            }
            if draft.allowsManagedBilling {
                Section {
                    Toggle("I manage billing independently", isOn: Binding(
                        get: { billingConfirmed },
                        set: { approvedBilling = $0 ? draft : nil }
                    ))
                    .toggleStyle(.checkbox)
                    .disabled(busy)
                    Text("TextWarden tracks requests and tokens. The monthly allowance does not apply to this server and model.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if draft.provider == .openRouter, !saved || replacingKey {
                Section { credentialField }
            }
            Section {
                if draft.provider == .apple {
                    Label("Apple Intelligence uses the system model for style review, Quick Rewrite and AI Compose.", systemImage: "sparkles")
                } else if draft.isLocalOllama {
                    Label("Local Ollama requests count toward usage and cost $0.", systemImage: "desktopcomputer")
                } else {
                    Label("Quick Rewrite sends your selection. Compose sends the instruction and any selection. A style review can send the current editor text. Your provider may retain requests.", systemImage: "hand.raised")
                }
                if draft.provider != .apple {
                    if draft.requiresManagedBilling, !draft.allowsManagedBilling {
                        Label("Choose the official provider to use this address.", systemImage: "exclamationmark.triangle")
                    } else if draft.provider.hasOfficialPricing, selectedQuote == nil {
                        Label(WritingFailure.unknownPrice.localizedDescription, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.primary)
                    } else if draft == settings.connection, settings.styleVerified, key.isEmpty {
                        Label("Style review verified.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label("Run Test connection in Writing Providers to enable style suggestions.", systemImage: "info.circle")
                    }
                }
            }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.formStyle(.grouped)
    }

    private func cancel() {
        task?.cancel(); task = nil; busy = false
    }

    private func changeStep(_ next: Step) {
        cancel(); step = next; search = ""; error = ""; manual = false
        approvedBilling = next == .review ? settings.managedConnection : nil
    }

    private func back() {
        switch step {
        case .provider: break
        case .connection: key = ""; changeStep(.provider)
        case .model: changeStep(.connection)
        case .route: changeStep(.model)
        case .review:
            changeStep(draft.provider == .apple ? .provider : draft.provider == .openRouter ? .route : .model)
            manual = draft.provider.customServer && !models.contains { $0.id == selectedID }
        }
    }

    private func loadChoices(route: Bool) {
        changeStep(route ? .route : .model)
        // Results belong only to this browse action. A failed refresh must leave no selectable fallback.
        let previousID = selectedID
        let previousUpstream = draft.upstream
        if !route { models = [] }
        routes = []
        selection.wrappedValue = ""
        busy = true
        let selected = draft
        let entered = key.isEmpty ? nil : key
        task = Task {
            do {
                let transport = WritingTransport.transport(for: selected)
                let found = try await (route ? transport.routingChoices(for: selected) : transport.modelChoices(for: selected, enteredKey: entered))
                try Task.checkCancellation()
                fetchedAt = Date()
                var ordered = found
                if let index = found.firstIndex(where: { $0.id == previousID }) {
                    // Keep the active item visible even when the list first appears at a small height.
                    let current = ordered.remove(at: index)
                    ordered.insert(current, at: 0)
                    selection.wrappedValue = previousID
                    if !route { draft.upstream = previousUpstream }
                } else if found.count == 1, let only = found.first {
                    selection.wrappedValue = only.id
                }
                if route { routes = ordered } else { models = ordered }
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
        let quote = selectedQuote
        let managed = billingConfirmed
        busy = true
        task = Task {
            do {
                if selected.provider != .apple {
                    try selected.validate()
                    guard selected.isLocalOllama || managed || quote?.valid(for: selected) == true else { throw WritingFailure.unknownPrice }
                }
                if !entered.isEmpty {
                    try await Task.detached { try WritingCredential.save(entered, for: selected) }.value
                    if settings.connection.credentialID == selected.credentialID {
                        settings.verified(false)
                        settings.invalidate()
                    }
                }
                try settings.select(selected, quote: quote, userManaged: managed)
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
