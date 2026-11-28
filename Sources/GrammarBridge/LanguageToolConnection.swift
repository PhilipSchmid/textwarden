import Combine
import Foundation

/// One recovery probe per configuration, shared by native editors, browsers and Settings.
@MainActor
final class LanguageToolConnection: ObservableObject {
    private struct Entry {
        var sequence: UInt64 = 0
        var checkedAt = Date.now
        var failure: LanguageToolError?
        var delay: TimeInterval = 0
        var nextAttempt = ContinuousClock.now
        var serverRequestedWait = false
        var probe: Task<Void, Never>?
    }

    private var entries: [LanguageToolConfiguration: Entry] = [:]
    private var sequence: UInt64 = 0
    let objectWillChange = ObservableObjectPublisher()
    nonisolated init() {}

    func message(for configuration: LanguageToolConfiguration) -> String? {
        guard let entry = entries[configuration] else { return nil }
        guard let failure = entry.failure else { return "Last check succeeded" }
        let retry = entry.probe == nil ? "" : " Retrying automatically."
        return failure.userMessage + retry
    }

    func failure(for configuration: LanguageToolConfiguration) -> LanguageToolError? {
        entries[configuration]?.failure
    }

    func lastChecked(for configuration: LanguageToolConfiguration) -> Date? {
        entries[configuration]?.checkedAt
    }

    func begin(_ configuration: LanguageToolConfiguration, automatic: Bool) throws -> UInt64 {
        let now = ContinuousClock.now
        entries = entries.filter { $0.key == configuration || $0.value.probe != nil || $0.value.nextAttempt.advanced(by: .seconds(120)) > now }
        if let entry = entries[configuration], let failure = entry.failure,
           (entry.nextAttempt > now && (automatic || entry.serverRequestedWait)) || (automatic && entry.probe != nil)
        {
            throw failure
        }
        sequence &+= 1
        return sequence
    }

    func finish(_ configuration: LanguageToolConfiguration, sequence: UInt64, error: LanguageToolError?, client: LanguageToolClient, successfulProbe: Bool = false) {
        var entry = entries[configuration] ?? Entry()
        guard sequence >= entry.sequence else { return }
        let wasUnavailable = entry.failure != nil && entry.delay > 0
        entry.probe?.cancel()
        entry.probe = nil
        entry.sequence = sequence
        entry.checkedAt = .now
        entry.failure = error
        entry.serverRequestedWait = false
        entry.nextAttempt = .now

        if let error {
            entry.delay = error.retriesAutomatically ? min(max(2, entry.delay * 2), TimingConstants.languageToolFailureCooldown) : TimingConstants.languageToolFailureCooldown
            if case let .busy(_, retryAfter?) = error {
                entry.delay = max(entry.delay, retryAfter)
                entry.serverRequestedWait = retryAfter > 0
            }
            // A rejected passage should not prevent checking a shorter or different one.
            switch error {
            case .incomplete, .badStatus(413), .responseTooLarge: entry.delay = 0
            default: break
            }
            entry.nextAttempt = .now.advanced(by: .seconds(entry.delay))
            if error.retriesAutomatically, client.isSelected?(configuration) == true {
                let deadline = entry.nextAttempt
                entry.probe = Task { [weak client] in
                    do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                    guard let client, client.isSelected?(configuration) == true else {
                        self.discard(configuration, sequence: sequence)
                        return
                    }
                    // Probe with a fixed sentence. Recheck the current editors only after a valid response.
                    _ = try? await client.check(text: LanguageToolClient.probeText, configuration: configuration, respectCooldown: false)
                }
            }
        } else {
            entry.delay = 0
        }
        objectWillChange.send()
        entries[configuration] = entry
        if wasUnavailable || successfulProbe, error == nil, client.isSelected?(configuration) == true {
            NotificationCenter.default.post(name: .grammarEngineSettingsChanged, object: self)
        }
    }

    func cancelObsoleteProbes(keeping configuration: LanguageToolConfiguration?) {
        for (key, entry) in entries where key != configuration && entry.probe != nil {
            discard(key, sequence: entry.sequence)
        }
    }

    private func discard(_ configuration: LanguageToolConfiguration, sequence: UInt64) {
        guard entries[configuration]?.sequence == sequence else { return }
        entries.removeValue(forKey: configuration)?.probe?.cancel()
        objectWillChange.send()
    }
}
