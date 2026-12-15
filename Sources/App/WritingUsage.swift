import AppKit
import Combine
import Foundation

struct WritingUsage: Codable {
    var model: String
    var provider: WritingProvider
    var automatic: Bool
    var calls = 0
    var inputTokens = 0
    var outputTokens = 0
    var reported = 0.0
    var estimated = 0.0
    var unknown = 0

    /// A remote Ollama server can share a model name with a local installation.
    var showsCostDetails: Bool {
        provider != .ollama || reported > 0 || estimated > 0 || unknown > 0
    }
}

struct WritingMeter {
    static let dailyLimit = 5
    struct Ledger: Codable {
        var month: Date
        var lastAutomatic: Date?
        var automaticToday = 0
        var rows: [WritingUsage] = []
        var total: Double {
            rows.reduce(0) { $0 + $1.estimated + $1.reported }
        }
    }

    struct Ticket {
        let month: Date
        let index: Int
        let reserved: Double?
    }

    let url: URL
    let calendar: Calendar

    init(url: URL, calendar: Calendar = .current) {
        self.url = url
        self.calendar = calendar
    }

    func read(now: Date) throws -> Ledger {
        let month = calendar.dateInterval(of: .month, for: now)?.start ?? now
        do {
            let saved = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: url))
            if saved.month == month { return saved }
            return Ledger(month: month, lastAutomatic: saved.lastAutomatic)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Ledger(month: month)
        }
    }

    private func write(_ ledger: Ledger) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(ledger).write(to: url, options: .atomic)
    }

    func reserve(
        connection: WritingConnection,
        automatic: Bool,
        maximum: Double?,
        limit: Double,
        now: Date,
        confirmed: Bool
    ) throws -> Ticket {
        var ledger = try read(now: now)
        if automatic {
            if let last = ledger.lastAutomatic {
                if !calendar.isDate(last, inSameDayAs: now) { ledger.automaticToday = 0 }
                guard now.timeIntervalSince(last) >= 300 else { throw WritingFailure.cooldown }
            }
            guard ledger.automaticToday < Self.dailyLimit else { throw WritingFailure.budget }
        }
        let withinLimit = maximum.map { $0 == 0 || (!ledger.rows.contains { $0.unknown > 0 } && ledger.total + $0 <= limit) } ?? false
        guard withinLimit || (confirmed && !automatic) else { throw WritingFailure.budget }
        let index = ledger.rows.firstIndex { $0.provider == connection.provider && $0.model == connection.model && $0.automatic == automatic } ?? ledger.rows.endIndex
        if index == ledger.rows.endIndex { ledger.rows.append(.init(model: connection.model, provider: connection.provider, automatic: automatic)) }
        ledger.rows[index].calls += 1
        if let maximum { ledger.rows[index].estimated += maximum } else { ledger.rows[index].unknown += 1 }
        if automatic { ledger.automaticToday += 1; ledger.lastAutomatic = now }
        try write(ledger)
        return Ticket(month: ledger.month, index: index, reserved: maximum)
    }

    func settle(_ ticket: Ticket, input: Int?, output: Int?, reported: Double?, estimated: Double?, now: Date) throws {
        var ledger = try read(now: now)
        guard ledger.month == ticket.month, ledger.rows.indices.contains(ticket.index) else { return }
        var row = ledger.rows[ticket.index]
        row.inputTokens += input ?? 0
        row.outputTokens += output ?? 0
        if reported != nil || estimated != nil {
            if let reserved = ticket.reserved { row.estimated = max(0, row.estimated - reserved) } else { row.unknown -= 1 }
            row.reported += reported ?? 0
            row.estimated += reported == nil ? estimated ?? 0 : 0
        }
        ledger.rows[ticket.index] = row
        try write(ledger)
    }
}

@MainActor
final class WritingSettings: ObservableObject {
    static let shared = WritingSettings()
    static let defaultMonthlyLimit = 10.0
    private let defaults: UserDefaults
    let meter: WritingMeter
    @Published private(set) var connection: WritingConnection
    @Published private(set) var automatic: Bool
    @Published private(set) var styleVerified: Bool
    @Published private(set) var revision = UUID()
    @Published private(set) var limit: Double
    @Published private(set) var usage: [WritingUsage] = []
    @Published var status = ""
    private var cooldownUntil: Date?
    private var activeRequest: UUID?
    private(set) var confirmingCharge = false

    func beginRequest() throws -> UUID {
        guard activeRequest == nil else { throw WritingFailure.inProgress }
        let id = UUID()
        activeRequest = id
        return id
    }

    func endRequest(_ id: UUID) {
        if activeRequest == id { activeRequest = nil }
    }

    init(defaults: UserDefaults = .standard, usageURL: URL? = nil) {
        self.defaults = defaults
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        meter = WritingMeter(url: usageURL ?? directory.appendingPathComponent(BuildInfo.appName).appendingPathComponent("writing-usage.json"))
        let selected: WritingConnection = defaults.data(forKey: "writingConnection").flatMap { try? JSONDecoder().decode(WritingConnection.self, from: $0) } ?? .init()
        connection = selected
        func matches(_ key: String) -> Bool {
            guard selected.provider != .apple, let data = defaults.data(forKey: key) else { return false }
            return (try? JSONDecoder().decode(WritingConnection.self, from: data)) == selected
        }
        let verified = matches("writingStyleVerified")
        styleVerified = verified
        automatic = verified && matches("writingAutomatic")
        let storedLimit = defaults.object(forKey: "writingMonthlyLimit") as? Double ?? Self.defaultMonthlyLimit
        limit = storedLimit.isFinite && storedLimit >= 0 ? storedLimit : Self.defaultMonthlyLimit
        refresh()
    }

    func setLimit(_ value: Double) {
        guard value.isFinite, value >= 0 else { return }
        limit = value
        defaults.set(value, forKey: "writingMonthlyLimit")
    }

    func refresh() {
        do {
            usage = try meter.read(now: Date()).rows
        } catch {
            status = WritingFailure.usageUnavailable.localizedDescription
        }
    }

    func select(_ value: WritingConnection) throws {
        if value.provider != .apple { try value.validate() }
        guard connection != value else { return }
        setAutomatic(false)
        verified(false)
        connection = value
        try defaults.set(JSONEncoder().encode(value), forKey: "writingConnection")
        invalidate()
    }

    func invalidate() {
        cooldownUntil = nil
        revision = UUID()
        status = ""
        NotificationCenter.default.post(name: .writingConnectionChanged, object: nil)
    }

    func setAutomatic(_ value: Bool) {
        automatic = value && styleVerified
        defaults.set(automatic ? try? JSONEncoder().encode(connection) : nil, forKey: "writingAutomatic")
    }

    func verified(_ value: Bool) {
        styleVerified = value
        defaults.set(value ? try? JSONEncoder().encode(connection) : nil, forKey: "writingStyleVerified")
        if !value { setAutomatic(false) }
    }

    func coolDown(seconds: Double) {
        cooldownUntil = Date().addingTimeInterval(max(1, seconds))
    }

    func checkCooldown() throws {
        if let cooldownUntil, cooldownUntil > Date() { throw WritingFailure.cooldown }
    }

    func reserve(_ connection: WritingConnection, automatic: Bool, maximum: Double?, validate: () throws -> Void) throws -> WritingMeter.Ticket {
        func reserve(confirmed: Bool) throws -> WritingMeter.Ticket {
            try validate()
            do {
                return try meter.reserve(connection: connection, automatic: automatic, maximum: maximum, limit: limit, now: Date(), confirmed: confirmed)
            } catch let error as WritingFailure {
                throw error
            } catch {
                throw WritingFailure.usageUnavailable
            }
        }
        defer { refresh() }
        do {
            return try reserve(confirmed: false)
        } catch WritingFailure.budget where !automatic {
            let alert = NSAlert()
            alert.messageText = DisplayLanguage.text("Authorize this writing request?")
            if let maximum {
                alert.informativeText = DisplayLanguage.formatted("\(connection.destination) · Estimated maximum \(maximum.formatted(.currency(code: "USD").precision(.fractionLength(4)))). Your remaining allowance is insufficient or earlier usage has an unknown cost.")
            } else {
                alert.informativeText = DisplayLanguage.formatted("\(connection.destination) · Pricing for this model is unknown. Your provider may charge for this request.")
            }
            alert.addButton(withTitle: DisplayLanguage.text("Cancel"))
            alert.addButton(withTitle: DisplayLanguage.text("Send once"))
            let previousApp = NSWorkspace.shared.frontmostApplication
            confirmingCharge = true
            defer {
                confirmingCharge = false
                if NSRunningApplication.current.isActive, previousApp != .current { previousApp?.activate() }
            }
            guard alert.runModal() == .alertSecondButtonReturn else { throw CancellationError() }
            return try reserve(confirmed: true)
        }
    }
}

extension Notification.Name {
    static let writingConnectionChanged = Notification.Name("TextWarden.WritingConnectionChanged")
}
