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
        case .lumo: DisplayLanguage.text("User-managed billing")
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
    @State private var details = true
    @State private var previous = false
    @State private var working = false
    @State private var feedback = ""
    @State private var appleStatus = WritingEngine().status

    private var current: WritingConnection {
        settings.connection
    }

    private var displayedRows: [WritingUsage] {
        previous ? settings.previousMonth?.rows ?? [] : settings.usage
    }

    private var periodLabel: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = settings.billingZone
        let date = previous ? settings.billingMonth.addingTimeInterval(-1) : settings.billingMonth
        let format = Date.FormatStyle(locale: DisplayLanguage.formattingLocale, calendar: calendar, timeZone: settings.billingZone)
        return date.formatted(format.month(.wide).year()) + " · " + settings.billingZone.identifier
    }

    private var spent: Double {
        displayedRows.reduce(0) { $0 + $1.estimated + $1.reported }
    }

    private var billingReady: Bool {
        !current.requiresManagedBilling || settings.userManagedBilling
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
                    Button("Change…") { configuring = true }.accessibilityLabel("Change writing provider").disabled(working)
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
                    if let quote = settings.quote, quote.valid(for: current) {
                        WritingPriceSummary(quote: quote)
                    }
                    if current.requiresManagedBilling {
                        if settings.userManagedBilling {
                            HStack {
                                Label("User-managed billing", systemImage: "person.crop.circle")
                                Spacer()
                                Button("Revoke consent") {
                                    do {
                                        try settings.select(current)
                                    } catch {
                                        feedback = WritingProviderSetup.message(for: error)
                                    }
                                }.disabled(working)
                            }
                        } else {
                            Label(WritingFailure.billingConsent.localizedDescription, systemImage: "exclamationmark.triangle")
                        }
                    }
                    if hasKey == true {
                        LabeledContent("API key") {
                            Label(BuildInfo.isDevelopment ? DisplayLanguage.text("In memory until quit") : DisplayLanguage.text("Saved in Keychain"), systemImage: "lock.fill").foregroundStyle(.secondary)
                            Button("Remove…") { removing = true }.disabled(working)
                        }
                    } else if missingKey {
                        LabeledContent("API key", value: DisplayLanguage.text("Use Change… to add a key"))
                    }

                    WritingConnectionChecks(settings: settings, working: $working)
                        .id(settings.revision)
                        .disabled(missingKey || !billingReady || (current.provider.hasOfficialPricing && settings.limit == 0))
                    if current.provider == .openRouter {
                        Button("Check OpenRouter key limit") { run(.credit) }.disabled(working || missingKey)
                    }
                    if !feedback.isEmpty { Text(feedback).font(.callout) }
                }
            }
            if current.provider != .apple {
                Section {
                    Toggle("Review edited paragraphs", isOn: Binding(get: { settings.automatic }, set: settings.setAutomatic))
                        .disabled(!settings.styleVerified || !billingReady || missingKey || working)
                        .settingAnchor("Automatic review")
                    Picker("Daily review limit", selection: Binding(get: { settings.dailyLimit }, set: settings.setDailyLimit)) {
                        ForEach(WritingSettings.dailyLimits, id: \.self) { count in
                            Text(count, format: .number).tag(count)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .disabled(!billingReady)
                    .settingAnchor("Daily review limit")
                } header: {
                    Text("Automatic review")
                } footer: {
                    if !settings.styleVerified || missingKey {
                        Text("Run Test connection in Writing Providers to enable style suggestions.")
                    } else {
                        Text("Sends the edited paragraph after 20 changed words and a 15-second pause. Reviews are at least five minutes apart.")
                    }
                }
            }
            if current.provider != .apple || !settings.usage.isEmpty || settings.previousMonth != nil || !settings.status.isEmpty {
                monthlyUsage
            }
        }
        .formStyle(.grouped).padding(.horizontal)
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
        .onAppear { settings.refresh() }
        .onChange(of: settings.status) { if !settings.status.isEmpty { previous = false } }
        .task(id: settings.nextMonth) {
            guard let next = settings.nextMonth, next > Date() else { return }
            do {
                try await Task.sleep(for: .seconds(next.timeIntervalSinceNow + 1))
                settings.refresh()
            } catch { return }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in settings.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in settings.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            settings.refresh()
            if current.provider == .apple { appleStatus = WritingEngine().status }
        }
        .background {
            #if canImport(FoundationModels)
                if current.provider == .apple, #available(macOS 26, *) { AppleAvailabilityObserver(status: $appleStatus) }
            #endif
        }
    }

    private var usageTitle: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Monthly usage")
            Text(periodLabel).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var periodPicker: some View {
        Picker("Monthly usage", selection: $previous) {
            Text("This month").tag(false)
            Text("Previous month").tag(true)
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
    }

    private var monthlyUsage: some View {
        Section {
            if previous {
                if !displayedRows.isEmpty {
                    HStack {
                        Label("Requests", systemImage: "arrow.up.arrow.down").foregroundStyle(.secondary)
                        Text(displayedRows.reduce(0) { $0 + $1.calls }, format: .number).monospacedDigit()
                        Spacer()
                        if displayedRows.contains(where: { $0.showsCostDetails && $0.userManaged != true }) {
                            Label("Cost", systemImage: "creditcard").foregroundStyle(.secondary)
                            Text(Self.amount(spent)).font(.headline).monospacedDigit()
                        }
                    }
                }
            } else if current.provider.hasOfficialPricing {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Cost", systemImage: "creditcard").font(.callout).foregroundStyle(.secondary)
                            Text(Self.amount(spent)).font(.title2.weight(.semibold)).monospacedDigit()
                        }
                        Spacer()
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Requests", systemImage: "arrow.up.arrow.down").font(.callout).foregroundStyle(.secondary)
                            Text(settings.usage.reduce(0) { $0 + $1.calls }, format: .number)
                                .font(.title2.weight(.semibold)).monospacedDigit()
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Label("Monthly allowance (USD)", systemImage: "gauge.with.dots.needle.50percent").font(.callout).foregroundStyle(.secondary)
                            TextField("Allowance", value: Binding(get: { settings.limit }, set: settings.setLimit), format: .currency(code: "USD"))
                                .labelsHidden().textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 124)
                                .accessibilityLabel("Monthly allowance in US dollars")
                        }
                    }
                    ProgressView(value: settings.limit > 0 ? min(1, spent / settings.limit) : (spent > 0 ? 1 : 0))
                        .tint(spent >= settings.limit ? Color.orange : Color.accentColor)
                        .accessibilityLabel("Monthly allowance used")
                }
                .padding(.vertical, 5)
                .settingAnchor("Monthly allowance")
            } else if spent > 0 {
                LabeledContent("Other providers this month", value: Self.amount(spent))
            }
            if !previous, !settings.status.isEmpty, settings.status != WritingFailure.billingConsent.localizedDescription {
                Label(settings.status, systemImage: "exclamationmark.triangle").font(.callout)
            } else if !previous, current.provider.hasOfficialPricing {
                if settings.usage.contains(where: { $0.unknown > 0 }) {
                    Label(WritingFailure.unknownSpend.localizedDescription, systemImage: "exclamationmark.triangle")
                } else if spent >= settings.limit {
                    Label(WritingFailure.monthlyLimit.localizedDescription, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            if previous, displayedRows.isEmpty {
                Text("No data available for selected time range").foregroundStyle(.secondary).font(.callout)
            } else if displayedRows.isEmpty {
                Text("No writing requests recorded this month.").foregroundStyle(.secondary).font(.callout)
                    .settingAnchor("Monthly usage")
            } else {
                DisclosureGroup("Usage by model", isExpanded: $details) {
                    usageByModel
                }.settingAnchor("Monthly usage")
            }
        } header: {
            ViewThatFits(in: .horizontal) {
                HStack {
                    usageTitle.fixedSize()
                    Spacer(minLength: 12)
                    periodPicker
                }
                VStack(alignment: .leading, spacing: 6) {
                    usageTitle
                    periodPicker
                }
            }
        } footer: {
            if previous {
                if displayedRows.contains(where: { $0.estimated > 0 }) {
                    Text("Estimates can differ from your provider’s bill.")
                }
            } else if settings.userManagedBilling {
                Text("TextWarden tracks requests and tokens. The monthly allowance does not apply to this server and model.")
            } else if !current.isLocalOllama || spent > 0 {
                Text("Estimates can differ from your provider’s bill.")
            }
        }
    }

    /// Keep a nonzero charge visible even when it is smaller than one cent.
    static func amount(_ value: Double) -> String {
        let digits = value > 0 && value < 0.01 ? 4 : 2
        let format = FloatingPointFormatStyle<Double>.Currency(code: "USD", locale: DisplayLanguage.formattingLocale)
            .precision(.fractionLength(digits))
        if value > 0, value < 0.0001 { return "< " + 0.0001.formatted(format) }
        return value.formatted(format)
    }

    private var usageByModel: some View {
        ViewThatFits(in: .horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 10) {
                GridRow {
                    Text("Model")
                    Text("Requests").gridColumnAlignment(.trailing)
                    Text("Input tokens").gridColumnAlignment(.trailing)
                    Text("Output tokens").gridColumnAlignment(.trailing)
                    Text("Cost").gridColumnAlignment(.trailing)
                }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: true, vertical: false)
                ForEach(Array(displayedRows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                    GridRow {
                        modelName(row).frame(minWidth: 128, maxWidth: .infinity, alignment: .leading)
                        Text(row.calls, format: .number).fixedSize()
                        Text(row.inputTokens, format: .number).fixedSize()
                        Text(row.outputTokens, format: .number).fixedSize()
                        cost(row).fixedSize()
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(displayedRows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider() }
                    HStack {
                        modelName(row)
                        Spacer()
                        cost(row)
                    }
                    if row.automatic {
                        Text("\(row.calls) automatic requests · \(row.inputTokens) input / \(row.outputTokens) output tokens")
                    } else {
                        Text("\(row.calls) manual requests · \(row.inputTokens) input / \(row.outputTokens) output tokens")
                    }
                }
            }
        }
        .font(.callout).monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private func modelName(_ row: WritingUsage) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.model).font(.body.weight(.medium)).lineLimit(2).truncationMode(.middle).help(row.model)
            HStack(spacing: 4) {
                Text(row.provider.title)
                Text("·")
                Text(row.automatic ? DisplayLanguage.text("Automatic") : DisplayLanguage.text("Manual"))
            }.foregroundStyle(.secondary)
        }
    }

    private func cost(_ row: WritingUsage) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            if row.userManaged == true {
                Text("User-managed billing").foregroundStyle(.secondary)
            } else if !row.showsCostDetails {
                Text("On this Mac").foregroundStyle(.secondary)
            } else if row.estimated > 0 {
                Text(Self.amount(row.estimated)).fontWeight(.medium)
                Text("Estimated").foregroundStyle(.secondary)
            }
            if row.userManaged != true, row.showsCostDetails, row.reported > 0 || (row.estimated == 0 && row.unknown == 0) {
                Text(Self.amount(row.reported)).fontWeight(.medium)
                Text("Reported").foregroundStyle(.secondary)
            }
            if row.unknown > 0 {
                Text("\(row.unknown) unpriced").foregroundStyle(.secondary)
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

extension WritingRates {
    static func display(_ value: Double) -> String {
        value.formatted(.number.locale(DisplayLanguage.formattingLocale).precision(.fractionLength(2 ... 8)))
    }
}

struct WritingPriceSummary: View {
    let quote: WritingQuote

    var body: some View {
        LabeledContent {
            HStack(spacing: 16) {
                rate("Input tokens", quote.rates.input)
                rate("Output tokens", quote.rates.output)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("USD per 1M tokens")
                Text(quote.source.host ?? "").font(.caption).foregroundStyle(.secondary)
                    .help(quote.source.absoluteString)
            }
        }
        .help(quote.fetchedAt.formatted(date: .abbreviated, time: .shortened))
    }

    private func rate(_ title: LocalizedStringKey, _ amount: Double) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(WritingRates.display(amount)).monospacedDigit().foregroundStyle(.primary)
        }
    }
}

/// One action checks both plain text and structured edits in Settings and onboarding.
struct WritingConnectionChecks: View {
    @ObservedObject var settings: WritingSettings
    @Binding var working: Bool
    @State private var result: Result<Void, Error>?
    @State private var testing = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if testing {
                    ProgressView().controlSize(.small).accessibilityLabel("Test connection")
                } else if let result {
                    switch result {
                    case .success:
                        Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case let .failure(error):
                        Label((error as? WritingFailure) == .unsupported ? DisplayLanguage.text("Writing works, but this model couldn’t return style suggestions.") : WritingProviderSetup.message(for: error), systemImage: "exclamationmark.triangle")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if settings.connection.isLocalOllama {
                    Text("Checks writing and style on this Mac with two short samples.")
                } else {
                    Text("Checks writing and style with two short samples. Your provider may charge for both.")
                }
            }
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Test connection") { run() }.disabled(working)
        }
        .settingAnchor("Test connection")
    }

    private func run() {
        guard !working else { return }
        let engine = WritingEngine(settings: settings)
        testing = true
        working = true
        result = nil
        Task {
            defer { working = false; testing = false }
            do {
                try await engine.testConnection()
                if engine.current { result = .success(()) }
            } catch {
                if engine.current { result = .failure(error) }
            }
        }
    }
}
