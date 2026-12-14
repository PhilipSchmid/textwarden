import SwiftUI
#if canImport(FoundationModels)
    import FoundationModels
#endif

extension WritingProvider {
    var symbol: String {
        switch self {
        case .apple: "apple.intelligence"
        case .ollama: "desktopcomputer"
        case .compatible: "server.rack"
        case .openRouter: "arrow.triangle.branch"
        default: "cloud"
        }
    }

    var subtitle: String {
        switch self {
        case .apple: DisplayLanguage.text("Built into macOS")
        case .openAI: DisplayLanguage.text("GPT models")
        case .anthropic: DisplayLanguage.text("Claude models")
        case .xAI: DisplayLanguage.text("Grok models")
        case .openRouter: DisplayLanguage.text("Choose a model and its upstream provider")
        case .ollama: DisplayLanguage.text("Models installed on your Ollama server")
        case .compatible: DisplayLanguage.text("vLLM and other Chat Completions servers")
        }
    }
}

struct WritingProviderSettings: View {
    @ObservedObject private var settings = WritingSettings.shared
    @State private var configuring = false
    @State private var removing = false
    @State private var hasKey: Bool?
    @State private var details = false
    @State private var working = false
    @State private var feedback = ""
    @State private var appleStatus = WritingEngine().status

    private var current: WritingConnection {
        settings.connection
    }

    private var spent: Double {
        settings.usage.reduce(0) { $0 + $1.estimated + $1.reported }
    }

    private var permitsAutomatic: Bool {
        current.rates != nil || current.isLocalOllama
    }

    private var missingKey: Bool {
        !current.provider.customServer && current.provider != .apple && hasKey == false
    }

    var body: some View {
        Form {
            Section("Active connection") {
                HStack(spacing: 12) {
                    Image(systemName: current.provider == .apple ? "sparkles" : current.provider.symbol)
                        .font(.title2).foregroundStyle(Color.accentColor)
                        .frame(width: 44, height: 44)
                        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(current.provider.title).font(.headline)
                        Text(current.provider == .apple ? DisplayLanguage.text("On this Mac · No usage charges") : current.model)
                            .foregroundStyle(.secondary).font(.callout).textSelection(.enabled)
                    }
                    Spacer()
                    Button("Change…") { configuring = true }.accessibilityLabel("Change writing provider")
                }.padding(.vertical, 3).settingAnchor("Writing provider")

                if current.provider == .apple {
                    LabeledContent("Status") {
                        Label {
                            Text(appleStatus.userMessage)
                        } icon: {
                            Image(systemName: appleStatus.symbolName)
                                .foregroundStyle(appleStatus.isAvailable ? Color.green : Color.orange)
                        }
                        .font(.callout)
                        .labelStyle(.titleAndIcon)
                    }.settingAnchor("Monthly allowance")
                    if appleStatus == .appleIntelligenceNotEnabled {
                        Link("Open Apple Intelligence settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.appleintelli")!)
                    } else if !appleStatus.isAvailable {
                        Button("Check availability") { appleStatus = WritingEngine().status }
                    }
                } else {
                    LabeledContent("Destination", value: current.provider == .openRouter ? current.destination : current.baseURL?.absoluteString ?? current.destination)
                    if hasKey == true {
                        LabeledContent("API key") {
                            Label(BuildInfo.isDevelopment ? DisplayLanguage.text("In memory until quit") : DisplayLanguage.text("Saved in Keychain"), systemImage: "lock.fill").foregroundStyle(.secondary)
                            Button("Remove…") { removing = true }
                        }
                    } else if missingKey {
                        LabeledContent("API key", value: DisplayLanguage.text("Use Change… to add a key"))
                    }
                }
            }
            if current.provider != .apple {
                Section("Connection checks") {
                    WritingConnectionChecks(settings: settings, working: $working)
                        .id(settings.revision)
                        .disabled(missingKey)
                    if current.provider == .openRouter {
                        Button("Check OpenRouter key limit") { run(.credit) }.disabled(working || missingKey)
                    }
                    if !feedback.isEmpty { Text(feedback).font(.callout) }
                }
                Section("Automatic review") {
                    Toggle("Review edited paragraphs", isOn: Binding(get: { settings.automatic }, set: settings.setAutomatic))
                        .disabled(!settings.styleVerified || !permitsAutomatic)
                    Text(!permitsAutomatic ? DisplayLanguage.text("Automatic review requires known pricing or local Ollama weights.") :
                        !settings.styleVerified ? DisplayLanguage.text("Test style review first to enable automatic suggestions for this model.") :
                        DisplayLanguage.text("Sends the edited paragraph after 15 seconds idle and 20 changed words. At most five reviews per day, five minutes apart."))
                        .foregroundStyle(.secondary).font(.callout)
                }
            }
            if current.provider != .apple || !settings.usage.isEmpty || !settings.status.isEmpty {
                monthlyUsage
            }
        }
        .formStyle(.grouped).padding()
        .sheet(isPresented: $configuring) { WritingProviderSetup(settings: settings) }
        .confirmationDialog("Remove this provider’s API key from this Mac?", isPresented: $removing) {
            Button("Remove key", role: .destructive) { run(.removeKey) }
        }
        .task(id: settings.revision) {
            let selected = current
            feedback = ""
            appleStatus = WritingEngine().status
            hasKey = nil
            if selected.baseURL?.scheme == "https" {
                let exists = await Task.detached { WritingCredential.exists(selected) }.value
                if !Task.isCancelled { hasKey = exists }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if current.provider == .apple { appleStatus = WritingEngine().status }
        }
        .background {
            #if canImport(FoundationModels)
                if current.provider == .apple, #available(macOS 26, *) { AppleAvailabilityObserver(status: $appleStatus) }
            #endif
        }
    }

    private var monthlyUsage: some View {
        Section {
            if current.isLocalOllama {
                if spent > 0 {
                    LabeledContent("Other providers this month", value: spent.formatted(.currency(code: "USD").precision(.fractionLength(4))))
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(spent.formatted(.currency(code: "USD"))).font(.title2.weight(.semibold)).monospacedDigit()
                    if current.provider != .apple {
                        Text("of \(settings.limit.formatted(.currency(code: "USD")))").foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                if current.provider != .apple {
                    ProgressView(value: settings.limit > 0 ? min(1, spent / settings.limit) : (spent > 0 ? 1 : 0))
                        .accessibilityLabel("Monthly allowance used")
                    LabeledContent("Monthly allowance (USD)") {
                        TextField("Allowance", value: Binding(get: { settings.limit }, set: settings.setLimit), format: .currency(code: "USD"))
                            .labelsHidden().textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 112)
                            .accessibilityLabel("Monthly allowance in US dollars")
                    }.settingAnchor("Monthly allowance")
                }
            }
            usageByModel.settingAnchor("Monthly usage")
            if !settings.status.isEmpty { Text(settings.status).font(.callout) }
        } header: {
            Text(current.provider == .apple ? DisplayLanguage.text("Other providers this month") : DisplayLanguage.text("Monthly usage"))
        } footer: {
            if current.isLocalOllama {
                Text("Local Ollama requests count toward usage and cost $0.")
            } else {
                Text("Includes reported and estimated charges. Unpriced requests can increase your provider bill.")
            }
        }
    }

    @ViewBuilder
    private var usageByModel: some View {
        if settings.usage.isEmpty {
            Text("No writing requests recorded this month.").foregroundStyle(.secondary).font(.callout)
        } else {
            DisclosureGroup("Usage by model", isExpanded: $details) {
                ForEach(Array(settings.usage.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(row.provider.title) · \(row.model)").font(.headline)
                        if row.automatic {
                            Text("\(row.calls) automatic requests · \(row.inputTokens) input / \(row.outputTokens) output tokens")
                        } else {
                            Text("\(row.calls) manual requests · \(row.inputTokens) input / \(row.outputTokens) output tokens")
                        }
                        if row.showsCostDetails {
                            Text("\(row.reported.formatted(.currency(code: "USD").precision(.fractionLength(4)))) reported · \(row.estimated.formatted(.currency(code: "USD").precision(.fractionLength(4)))) estimated · \(row.unknown) unpriced")
                        }
                    }.font(.callout).monospacedDigit().padding(.vertical, 3)
                }
            }
        }
    }

    private enum Action { case credit, removeKey }

    private func run(_ action: Action) {
        guard !working else { return }
        let engine = WritingEngine()
        working = true
        Task {
            defer { working = false }
            do {
                let message: String
                switch action {
                case .credit:
                    let limit = try await WritingTransport.shared.openRouterCreditRemaining(engine.connection)
                    message = limit.map { DisplayLanguage.formatted("Remaining key credit: \($0.formatted(.currency(code: "USD")))") } ?? DisplayLanguage.text("OpenRouter reports no per-key credit limit.")
                case .removeKey:
                    let connection = engine.connection
                    try await Task.detached { try WritingCredential.remove(connection) }.value
                    if settings.connection.credentialID == connection.credentialID { settings.verified(false); settings.invalidate() }
                    return
                }
                if engine.current { feedback = message }
            } catch {
                guard engine.current else { return }
                feedback = WritingProviderSetup.message(for: error)
            }
        }
    }
}

#if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private struct AppleAvailabilityObserver: View {
        @State private var model = SystemLanguageModel.default
        @Binding var status: StyleEngineStatus
        var body: some View {
            Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
                .onChange(of: model.availability, initial: true) { status = FoundationModelsEngine().status }
        }
    }
#endif

/// The same explicit probes are available during setup and later in Settings.
struct WritingConnectionChecks: View {
    @ObservedObject var settings: WritingSettings
    @Binding var working: Bool
    @State private var feedback = ""
    @State private var generationVerified = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { run(review: false) } label: {
                    HStack {
                        if generationVerified { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        Text("Test text generation")
                    }
                }
                Button { run(review: true) } label: {
                    HStack {
                        if settings.styleVerified { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        Text("Test style review")
                    }
                }
                if working { ProgressView().controlSize(.small) }
            }
            .disabled(working)
            if settings.connection.isLocalOllama {
                Text("Both tests send a short sample to Ollama on this Mac.").foregroundStyle(.secondary)
            } else {
                Text("Generation and style tests send a short sample and may incur a charge.").foregroundStyle(.secondary)
            }
            if !feedback.isEmpty {
                Text(feedback)
            } else if !settings.styleVerified, !working {
                Text("Run the style test to enable suggestions for this model.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    private func run(review: Bool) {
        guard !working else { return }
        let engine = WritingEngine(settings: settings)
        working = true
        feedback = ""
        Task {
            defer { working = false }
            do {
                if review {
                    try await engine.testStyleReview()
                    guard engine.current else { return }
                    settings.verified(true)
                    feedback = DisplayLanguage.text("Style review verified.")
                } else {
                    generationVerified = false
                    try await engine.testTextGeneration()
                    guard engine.current else { return }
                    generationVerified = true
                    feedback = DisplayLanguage.text("Text generation verified.")
                }
            } catch {
                guard engine.current else { return }
                if review, let failure = error as? WritingFailure, [.unsupported, .invalidReply, .invalidConfiguration, .ollamaModelMissing].contains(failure) { settings.verified(false) }
                feedback = WritingProviderSetup.message(for: error)
            }
        }
    }
}
