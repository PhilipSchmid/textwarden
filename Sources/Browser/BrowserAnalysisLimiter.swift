import Foundation

/// Bounds page-driven analysis independently of the browser extension's debounce.
struct BrowserAnalysisLimiter {
    enum Work: Hashable {
        case localGrammar
        case remoteGrammar
        case remoteStyle

        static func grammar(_ engine: GrammarEngineSelection, endpoint: String) -> Work {
            guard engine == .languageTool else { return .localGrammar }
            guard let host = LanguageToolConfiguration.serverURL(endpoint)?.host,
                  LanguageToolConfiguration.isLoopback(host) else { return .remoteGrammar }
            return .localGrammar
        }
    }

    enum Decision: Equatable {
        case allow
        case duplicate
        case deferUntil(TimeInterval, exhausted: Bool)
    }

    private struct Policy {
        let window: TimeInterval
        let maximumStarts: Int
        let maximumCompletions: Int
        let minimumStartInterval: TimeInterval
        let minimumCompletionInterval: TimeInterval
        let initialBackoff: TimeInterval
        let maximumBackoff: TimeInterval
    }

    private struct Scope: Hashable {
        let origin: String
        let work: Work
    }

    private struct Completion: Hashable {
        let session: String
        let work: Work
    }

    private struct State {
        var starts: [TimeInterval] = []
        var completions: [TimeInterval] = []
        var lastStart: TimeInterval?
        var lastCompletion: TimeInterval?
        var blockedUntil: TimeInterval = 0
        var exhaustionCount = 0
        var lastActivity: TimeInterval = 0
    }

    private var states: [Scope: State] = [:]
    private var completedTexts: [Completion: String] = [:]

    mutating func authorize(
        origin: String,
        session: String,
        text: String,
        work: Work,
        now: TimeInterval,
        userInitiated: Bool = false,
        deduplicate: Bool = true
    ) -> Decision {
        discardStaleState(now: now)
        let completion = Completion(session: session, work: work)
        if !userInitiated, deduplicate, completedTexts[completion] == Self.normalizedText(text) {
            return .duplicate
        }
        guard !userInitiated else { return .allow }

        let scope = Scope(origin: origin, work: work)
        let policy = Self.policy(for: work)
        var state = states[scope] ?? State()
        if now < state.lastActivity {
            state = State()
        }
        state.starts.removeAll { now - $0 >= policy.window }
        state.completions.removeAll { now - $0 >= policy.window }
        if state.starts.isEmpty, state.completions.isEmpty, now >= state.blockedUntil {
            state.exhaustionCount = 0
        }
        state.lastActivity = now

        if now < state.blockedUntil {
            states[scope] = state
            return .deferUntil(state.blockedUntil, exhausted: true)
        }

        let nextStart = state.lastStart.map { $0 + policy.minimumStartInterval } ?? now
        let nextCompletion = state.lastCompletion.map { $0 + policy.minimumCompletionInterval } ?? now
        let nextAllowed = max(nextStart, nextCompletion)
        if now < nextAllowed {
            states[scope] = state
            return .deferUntil(nextAllowed, exhausted: false)
        }

        if state.starts.count >= policy.maximumStarts || state.completions.count >= policy.maximumCompletions {
            state.exhaustionCount += 1
            let multiplier = pow(2, Double(min(state.exhaustionCount - 1, 8)))
            let delay = min(policy.maximumBackoff, policy.initialBackoff * multiplier)
            state.blockedUntil = now + delay
            states[scope] = state
            return .deferUntil(state.blockedUntil, exhausted: true)
        }

        state.starts.append(now)
        state.lastStart = now
        states[scope] = state
        return .allow
    }

    mutating func completed(
        origin: String,
        session: String,
        text: String,
        work: Work,
        now: TimeInterval,
        metered: Bool = true,
        rememberText: Bool = true
    ) {
        if rememberText {
            completedTexts[Completion(session: session, work: work)] = Self.normalizedText(text)
        }
        guard metered else { return }
        let scope = Scope(origin: origin, work: work)
        var state = states[scope] ?? State()
        state.completions.append(now)
        state.lastCompletion = now
        state.lastActivity = now
        states[scope] = state
    }

    mutating func release(session: String) {
        completedTexts = completedTexts.filter { $0.key.session != session }
    }

    mutating func invalidateCompletedTexts() {
        completedTexts.removeAll()
    }

    mutating func reset() {
        states.removeAll()
        completedTexts.removeAll()
    }

    /// These substitutions preserve scalar and UTF-16 offsets, so cached findings remain valid.
    static func normalizedText(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{2007}", with: " ")
            .replacingOccurrences(of: "\u{202f}", with: " ")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func policy(for work: Work) -> Policy {
        switch work {
        case .localGrammar:
            Policy(window: 60, maximumStarts: 12, maximumCompletions: 8,
                   minimumStartInterval: 1, minimumCompletionInterval: 1,
                   initialBackoff: 15, maximumBackoff: 120)
        case .remoteGrammar:
            Policy(window: 60, maximumStarts: 4, maximumCompletions: 3,
                   minimumStartInterval: 5, minimumCompletionInterval: 10,
                   initialBackoff: 60, maximumBackoff: 300)
        case .remoteStyle:
            Policy(window: 300, maximumStarts: 3, maximumCompletions: 2,
                   minimumStartInterval: 30, minimumCompletionInterval: 60,
                   initialBackoff: 120, maximumBackoff: 600)
        }
    }

    private mutating func discardStaleState(now: TimeInterval) {
        let retention: TimeInterval = 600
        states = states.filter { now >= $0.value.lastActivity && now - $0.value.lastActivity < retention }
    }
}
