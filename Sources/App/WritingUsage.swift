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
    /// Absent on older rows. Keep these calls separate from local and previously unpriced usage.
    var userManaged: Bool?

    /// A remote Ollama server can share a model name with a local installation.
    var showsCostDetails: Bool {
        provider != .ollama || reported > 0 || estimated > 0 || unknown > 0
    }
}

struct WritingMeter {
    struct History: Codable {
        let month: Date
        var rows: [WritingUsage]
    }

    struct Ledger: Codable {
        // Older ledgers stored only an absolute month start. Pin the zone on migration.
        var timeZoneID: String?
        var previous: History?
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
        let reserved: Double
    }

    let url: URL
    private let defaultZone: TimeZone

    init(url: URL, calendar: Calendar = .current) {
        self.url = url
        defaultZone = calendar.timeZone
    }

    private func billingCalendar(for ledger: Ledger) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        if let identifier = ledger.timeZoneID {
            guard let zone = TimeZone(identifier: identifier) else { throw WritingFailure.usageUnavailable }
            calendar.timeZone = zone
        } else {
            calendar.timeZone = defaultZone
            if calendar.dateInterval(of: .month, for: ledger.month)?.start != ledger.month {
                // Migrating after travel. The UTC instant of local midnight on the first
                // identifies its original offset, even when it falls on the previous UTC day.
                calendar.timeZone = .gmt
                let seconds = Int(ledger.month.timeIntervalSince(calendar.startOfDay(for: ledger.month)))
                let offset = calendar.component(.day, from: ledger.month) == 1 ? -seconds : 86400 - seconds
                guard let zone = TimeZone(secondsFromGMT: offset) else { throw WritingFailure.usageUnavailable }
                calendar.timeZone = zone
            }
        }
        return calendar
    }

    func read(now: Date) throws -> Ledger {
        var saved: Ledger
        do {
            saved = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = defaultZone
            guard let start = calendar.dateInterval(of: .month, for: now)?.start else { throw WritingFailure.usageUnavailable }
            return Ledger(timeZoneID: defaultZone.identifier, month: start)
        }

        let calendar = try billingCalendar(for: saved)
        guard let month = calendar.dateInterval(of: .month, for: now)?.start,
              let next = calendar.dateInterval(of: .month, for: saved.month)?.end
        else { throw WritingFailure.usageUnavailable }

        // Never reopen an earlier allowance after the system clock moves back.
        if now >= next {
            let previous = calendar.isDate(next, equalTo: month, toGranularity: .month)
                ? History(month: saved.month, rows: saved.rows) : nil
            saved = Ledger(timeZoneID: calendar.timeZone.identifier, previous: previous, month: month, lastAutomatic: saved.lastAutomatic)
            try write(saved)
        } else if saved.timeZoneID == nil {
            saved.timeZoneID = calendar.timeZone.identifier
            try write(saved)
        }
        return saved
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
        dailyLimit: Int = 5,
        managedConnection: WritingConnection? = nil
    ) throws -> Ticket {
        var ledger = try read(now: now)
        guard now >= ledger.month else { throw WritingFailure.usageUnavailable }
        if automatic {
            let calendar = try billingCalendar(for: ledger)
            if let last = ledger.lastAutomatic {
                if !calendar.isDate(last, inSameDayAs: now) { ledger.automaticToday = 0 }
                guard now.timeIntervalSince(last) >= 300 else { throw WritingFailure.cooldown }
            }
            guard ledger.automaticToday < dailyLimit else { throw WritingFailure.budget }
        }
        let reserved: Double
        let managed = connection.requiresManagedBilling
        if managed {
            guard connection.allowsManagedBilling, managedConnection == connection, maximum == nil else { throw WritingFailure.billingConsent }
            reserved = 0
        } else if connection.isLocalOllama {
            guard maximum == 0 else { throw WritingFailure.invalidConfiguration }
            reserved = 0
        } else {
            guard let maximum, maximum.isFinite, maximum > 0, connection.provider.hasOfficialPricing else { throw WritingFailure.unknownPrice }
            guard !ledger.rows.contains(where: { $0.unknown > 0 }) else { throw WritingFailure.unknownSpend }
            guard limit.isFinite, ledger.total + maximum <= limit else { throw WritingFailure.monthlyLimit }
            reserved = maximum
        }
        let index = ledger.rows.firstIndex { $0.provider == connection.provider && $0.model == connection.model && $0.automatic == automatic && ($0.userManaged == true) == managed } ?? ledger.rows.endIndex
        if index == ledger.rows.endIndex { ledger.rows.append(.init(model: connection.model, provider: connection.provider, automatic: automatic, userManaged: managed ? true : nil)) }
        ledger.rows[index].calls += 1
        ledger.rows[index].estimated += reserved
        if automatic { ledger.automaticToday += 1; ledger.lastAutomatic = now }
        try write(ledger)
        return Ticket(month: ledger.month, index: index, reserved: reserved)
    }

    func settle(_ ticket: Ticket, input: Int?, output: Int?, reported: Double?, estimated: Double?, now: Date) throws {
        var ledger = try read(now: now)
        // A request can finish after midnight. Its reservation belongs to the original month.
        if ledger.month == ticket.month {
            settle(ticket, in: &ledger.rows, input: input, output: output, reported: reported, estimated: estimated)
        } else if var previous = ledger.previous, previous.month == ticket.month {
            settle(ticket, in: &previous.rows, input: input, output: output, reported: reported, estimated: estimated)
            ledger.previous = previous
        } else {
            return
        }
        try write(ledger)
    }

    private func settle(_ ticket: Ticket, in rows: inout [WritingUsage], input: Int?, output: Int?, reported: Double?, estimated: Double?) {
        guard rows.indices.contains(ticket.index) else { return }
        var row = rows[ticket.index]
        row.inputTokens += input ?? 0
        row.outputTokens += output ?? 0
        if row.userManaged != true, reported != nil || estimated != nil {
            row.estimated = max(0, row.estimated - ticket.reserved)
            row.reported += reported ?? 0
            row.estimated += reported == nil ? estimated ?? 0 : 0
        }
        rows[ticket.index] = row
    }
}

@MainActor
final class WritingSettings: ObservableObject {
    static let shared = WritingSettings()
    static let defaultMonthlyLimit = 10.0
    static let dailyLimits = [5, 10, 20, 50, 100]
    @Published private(set) var dailyLimit: Int
    private let defaults: UserDefaults
    let meter: WritingMeter
    @Published private(set) var quote: WritingQuote?
    @Published private(set) var managedConnection: WritingConnection?

    var userManagedBilling: Bool {
        connection.allowsManagedBilling && managedConnection == connection
    }

    @Published private(set) var connection: WritingConnection
    @Published private(set) var automatic: Bool
    @Published private(set) var styleVerified: Bool
    @Published private(set) var revision = UUID()
    @Published private(set) var limit: Double
    @Published private(set) var usage: [WritingUsage] = []
    @Published private(set) var previousMonth: WritingMeter.History?
    @Published private(set) var billingMonth = Date()
    @Published private(set) var billingZone = TimeZone.current

    var nextMonth: Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = billingZone
        return calendar.dateInterval(of: .month, for: billingMonth)?.end
    }

    @Published var status = ""
    private var cooldownUntil: Date?
    private var activeRequest: UUID?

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
        if let data = defaults.data(forKey: "writingQuote"), let saved = try? JSONDecoder().decode(WritingQuote.self, from: data), saved.valid(for: selected) { quote = saved }
        func matches(_ key: String) -> Bool {
            guard selected.provider != .apple, let data = defaults.data(forKey: key) else { return false }
            return (try? JSONDecoder().decode(WritingConnection.self, from: data)) == selected
        }
        let approved = selected.allowsManagedBilling && matches("writingManagedBilling")
        managedConnection = approved ? selected : nil
        let verified = matches("writingStyleVerified") && (!selected.requiresManagedBilling || approved)
        styleVerified = verified
        automatic = verified && matches("writingAutomatic")
        // Keep the cap existing users agreed to when they enabled background review.
        let savedDaily = defaults.integer(forKey: "writingDailyLimit")
        dailyLimit = Self.dailyLimits.contains(savedDaily) ? savedDaily : (verified && matches("writingAutomatic") ? 5 : 20)
        if let stored = defaults.object(forKey: "writingMonthlyLimit") {
            let amount = stored as? Double ?? 0
            limit = amount.isFinite && amount >= 0 ? amount : 0
        } else {
            limit = Self.defaultMonthlyLimit
        }
        refresh()
    }

    func setDailyLimit(_ value: Int) {
        guard Self.dailyLimits.contains(value) else { return }
        dailyLimit = value
        defaults.set(value, forKey: "writingDailyLimit")
    }

    func setLimit(_ value: Double) {
        guard value.isFinite, value >= 0 else { return }
        limit = value
        if status == WritingFailure.monthlyLimit.localizedDescription { status = "" }
        defaults.set(value, forKey: "writingMonthlyLimit")
    }

    func refresh(now: Date = Date()) {
        do {
            let ledger = try meter.read(now: now)
            if billingMonth != ledger.month,
               status == WritingFailure.monthlyLimit.localizedDescription || status == WritingFailure.unknownSpend.localizedDescription
            {
                status = ""
            }
            if now < ledger.month { status = WritingFailure.usageUnavailable.localizedDescription }
            billingMonth = ledger.month
            billingZone = ledger.timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .current
            previousMonth = ledger.previous
            usage = ledger.rows
        } catch {
            status = WritingFailure.usageUnavailable.localizedDescription
        }
    }

    func select(_ value: WritingConnection, quote selectedQuote: WritingQuote? = nil, userManaged: Bool = false) throws {
        guard !userManaged || value.allowsManagedBilling else { throw WritingFailure.invalidConfiguration }
        if value.provider != .apple { try value.validate() }
        if let selectedQuote, !selectedQuote.valid(for: value) { throw WritingFailure.unknownPrice }
        let approval = userManaged ? value : nil
        if connection != value || managedConnection != approval {
            let encoded = try JSONEncoder().encode(value)
            verified(false)
            connection = value
            managedConnection = approval
            defaults.set(userManaged ? encoded : nil, forKey: "writingManagedBilling")
            defaults.set(encoded, forKey: "writingConnection")
            quote = nil
            defaults.removeObject(forKey: "writingQuote")
            invalidate()
        }
        if let selectedQuote { try record(selectedQuote) }
    }

    func record(_ price: WritingQuote) throws {
        guard price.valid(for: connection) else { throw WritingFailure.unknownPrice }
        try defaults.set(JSONEncoder().encode(price), forKey: "writingQuote")
        quote = price
    }

    func invalidate() {
        cooldownUntil = nil
        revision = UUID()
        status = ""
        NotificationCenter.default.post(name: .writingConnectionChanged, object: nil)
    }

    func setAutomatic(_ value: Bool) {
        automatic = value && styleVerified && (!connection.requiresManagedBilling || userManagedBilling)
        if automatic { defaults.set(dailyLimit, forKey: "writingDailyLimit") }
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
        try validate()
        defer { refresh() }
        do {
            guard self.connection == connection else { throw WritingFailure.invalidConfiguration }
            if connection.provider.hasOfficialPricing {
                guard quote?.valid(for: connection) == true else { throw WritingFailure.unknownPrice }
            }
            return try meter.reserve(connection: connection, automatic: automatic, maximum: maximum, limit: limit, now: Date(), dailyLimit: dailyLimit, managedConnection: managedConnection)
        } catch let error as WritingFailure {
            status = error.localizedDescription
            throw error
        } catch {
            status = WritingFailure.usageUnavailable.localizedDescription
            throw WritingFailure.usageUnavailable
        }
    }
}

extension Notification.Name {
    static let writingConnectionChanged = Notification.Name("TextWarden.WritingConnectionChanged")
}
