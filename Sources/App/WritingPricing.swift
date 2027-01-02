import Foundation

/// USD per million ordinary text tokens. Never infer a price from a similar model name.
struct WritingRates: Codable, Hashable {
    let input: Double
    let output: Double

    var valid: Bool {
        input.isFinite && output.isFinite && input > 0 && output > 0 &&
            (input * 50000 + output * Double(WritingTransport.outputLimit)).isFinite
    }

    func cost(inputTokens: Int, outputTokens: Int) -> Double {
        (Double(inputTokens) * input + Double(outputTokens) * output) / 1_000_000
    }
}

/// Persisted separately so a rate change never changes consent or verifies another model.
struct WritingQuote: Codable, Equatable {
    let connection: WritingConnection
    let rates: WritingRates
    let source: URL
    let fetchedAt: Date

    init?(_ connection: WritingConnection, rates: WritingRates?, now: Date = Date()) {
        guard let rates, rates.valid, let source = connection.priceSource,
              (try? connection.validate()) != nil else { return nil }
        self.connection = connection
        self.rates = rates
        self.source = source
        fetchedAt = now
    }

    func valid(for selected: WritingConnection, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        return selected == connection && source == selected.priceSource && rates.valid && age >= 0 && age < 86400
    }
}

extension WritingConnection {
    /// No user-entered host or URL can become a pricing authority.
    var priceSource: URL? {
        switch provider {
        case .openAI: URL(string: "https://developers.openai.com/api/docs/pricing.md")
        case .anthropic: URL(string: "https://platform.claude.com/docs/en/about-claude/pricing.md")
        case .xAI: baseURL?.appendingPathComponent("language-models")
        case .openRouter: baseURL?.appendingPathComponent("models").appendingPathComponent(model).appendingPathComponent("endpoints")
        case .apple, .lumo, .ollama, .compatible: nil
        }
    }
}

enum WritingPricing {
    typealias Object = [String: Any]

    private static func number(_ value: Any?) -> Double? {
        let raw: String
        if let string = value as? String {
            raw = string
        } else if let numeric = value as? NSNumber, CFGetTypeID(numeric) != CFBooleanGetTypeID() {
            raw = numeric.stringValue
        } else { return nil }
        guard raw.range(of: #"^[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\z"#, options: .regularExpression) != nil,
              let result = Double(raw), result.isFinite, result >= 0 else { return nil }
        return result
    }

    static func xAI(_ row: Object) -> WritingRates? {
        /// Language model catalog units are US cents per 100 million tokens.
        func rate(_ key: String) -> Double? {
            guard let base = number(row[key]), base > 0 else { return nil }
            let longer = key + "_long_context"
            guard let extended = number(row[longer] ?? 0) else { return nil }
            return max(base, extended) / 10000
        }
        guard let input = rate("prompt_text_token_price"), let output = rate("completion_text_token_price") else { return nil }
        return WritingRates(input: input, output: output)
    }

    static func router(_ row: Object) -> WritingRates? {
        guard let prices = row["pricing"] as? Object,
              var input = number(prices["prompt"]), var output = number(prices["completion"]),
              input > 0, output > 0 else { return nil }
        // Do not route to an endpoint with a separate per-request or reasoning charge.
        guard let overrides = (prices["overrides"] ?? []) as? [Object] else { return nil }
        for tier in [prices] + overrides {
            guard number(tier["request"] ?? 0) == 0,
                  let prompt = number(tier["prompt"]), let completion = number(tier["completion"]),
                  let reasoning = number(tier["internal_reasoning"] ?? 0), reasoning <= completion else { return nil }
            input = max(input, prompt)
            output = max(output, completion)
        }
        let rates = WritingRates(input: input * 1_000_000, output: output * 1_000_000)
        return rates.valid ? rates : nil
    }

    /// Only accept the provider's standard text table. Batch, Fast, cached and training
    /// tables use different prices, even for the same identifier.
    static func table(_ bytes: Data, provider: WritingProvider) throws -> [String: WritingRates] {
        let claude = provider == .anthropic
        guard claude || provider == .openAI, let text = String(data: bytes, encoding: .utf8) else { throw WritingFailure.unknownPrice }
        let section = claude ? "## Model pricing" : "### Standard pricing data"
        var perMillion = claude
        var active = false
        var result: [String: WritingRates] = [:]
        var columns: (input: Int, output: Int, shortInput: Int?, shortOutput: Int?, count: Int)?
        func dollars(_ field: String) -> Double? {
            let amount = field.replacingOccurrences(of: #"<sup>[0-9]+</sup>\z"#, with: "", options: .regularExpression)
            guard amount.hasPrefix("$"), !claude || amount.hasSuffix(" / MTok") else { return nil }
            return number(String(amount.dropFirst().dropLast(claude ? " / MTok".count : 0)))
        }
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !active {
                if line == "Prices per 1M tokens." { perMillion = true }
                if line == section, perMillion { active = true }
                continue
            }
            if line.hasPrefix("#") || line.hasPrefix("<a ") { break }
            guard line.first == "|", line.last == "|" else { columns = nil; continue }
            let cells = line.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = cells.first else { continue }
            if first == "Model" {
                columns = nil
                guard Set(cells).count == cells.count else { throw WritingFailure.unknownPrice }
                let input = claude ? "Base input tokens" : "Input"
                let output = claude ? "Output tokens" : "Output"
                if let i = cells.firstIndex(of: input), let o = cells.firstIndex(of: output) {
                    columns = (i, o, nil, nil, cells.count)
                } else if !claude, let i = cells.firstIndex(of: "Long context input"), let o = cells.firstIndex(of: "Long context output"),
                          let shortInput = cells.firstIndex(of: "Short context input"), let shortOutput = cells.firstIndex(of: "Short context output")
                {
                    // Use the higher ceiling for context-dependent rates.
                    columns = (i, o, shortInput, shortOutput, cells.count)
                }
                continue
            }
            guard let columns, cells.count == columns.count, !first.contains("["),
                  var input = dollars(cells[columns.input]), var output = dollars(cells[columns.output]) else { continue }
            if let i = columns.shortInput, let o = columns.shortOutput {
                guard let shortInput = dollars(cells[i]), let shortOutput = dollars(cells[o]) else { continue }
                input = max(input, shortInput)
                output = max(output, shortOutput)
            }
            let key = claude ? first : first.replacingOccurrences(of: #" \(<[0-9]+K context length\)\z"#, with: "", options: .regularExpression)
            guard claude || !key.contains(where: \.isWhitespace) else { continue }
            let rates = WritingRates(input: input, output: output)
            guard !key.isEmpty, rates.valid else { continue }
            if let previous = result[key], previous != rates { throw WritingFailure.unknownPrice }
            result[key] = rates
        }
        guard !result.isEmpty else { throw WritingFailure.unknownPrice }
        return result
    }
}

extension WritingTransport {
    func priceTable(for connection: WritingConnection) async throws -> [String: WritingRates] {
        guard connection.provider == .openAI || connection.provider == .anthropic,
              let url = connection.priceSource else { throw WritingFailure.unknownPrice }
        // Construct a separate, credential-free GET. The transport refuses redirects.
        let bytes = try await data(URLRequest(url: url))
        return try WritingPricing.table(bytes, provider: connection.provider)
    }

    func refreshQuote(for connection: WritingConnection) async throws -> WritingQuote {
        try connection.validate()
        let price: WritingRates?
        switch connection.provider {
        case .openAI:
            price = try await priceTable(for: connection)[connection.model]
        case .anthropic, .xAI:
            price = try await modelChoices(for: connection, enteredKey: nil).first { $0.id == connection.model }?.rates
        case .openRouter:
            price = try await routingChoices(for: connection).first { $0.id == connection.upstream }?.rates
        default:
            throw WritingFailure.unknownPrice
        }
        guard let quote = WritingQuote(connection, rates: price) else { throw WritingFailure.unknownPrice }
        return quote
    }
}
