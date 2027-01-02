import Foundation

struct WritingModelChoice: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String?
    var rates: WritingRates?

    static func matching(_ choices: [Self], search: String) -> [Self] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return choices }
        return choices.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) }
    }

    init(id: String, name: String? = nil, detail: String? = nil, rates: WritingRates? = nil) {
        self.rates = rates
        self.detail = detail
        self.id = id
        if let name, !name.isEmpty, name.count <= 160, name.rangeOfCharacter(from: .controlCharacters) == nil {
            self.name = name
        } else {
            self.name = id
        }
    }
}

extension WritingTransport {
    /// A user opens the catalog explicitly. These metadata requests never include editor content.
    func modelChoices(for connection: WritingConnection, enteredKey: String?) async throws -> [WritingModelChoice] {
        let provider = connection.provider
        guard provider != .apple else { return [] }
        guard let base = connection.baseURL else { throw WritingFailure.invalidConfiguration }
        let path: URL
        switch provider {
        case .apple: return []
        case .ollama:
            guard base.lastPathComponent == "v1" else { throw WritingFailure.invalidConfiguration }
            path = base.deletingLastPathComponent().appendingPathComponent("api/tags")
        case .xAI: path = base.appendingPathComponent("language-models")
        default: path = base.appendingPathComponent("models")
        }
        var choices: [WritingModelChoice] = []
        var cursor: String?
        var visited = Set<String>()
        repeat {
            try Task.checkCancellation()
            var url = path
            if provider == .anthropic {
                url.append(queryItems: [URLQueryItem(name: "limit", value: "1000")])
                if let cursor { url.append(queryItems: [URLQueryItem(name: "after_id", value: cursor)]) }
            }
            var request = URLRequest(url: url)
            if provider != .openRouter {
                request = try await WritingCredential.authorized(request, connection: connection, enteredKey: enteredKey)
            }
            if provider == .anthropic { request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") }
            let bytes = try await data(request, maximumBytes: 8 * 1024 * 1024, provider: provider)
            guard let root = try? JSONSerialization.jsonObject(with: bytes) as? Object,
                  let rows = root[provider == .xAI || provider == .ollama ? "models" : "data"] as? [Object] else { throw WritingFailure.invalidReply }
            choices += rows.compactMap { row in
                guard let id = row[provider == .ollama ? "name" : "id"] as? String,
                      id.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
                if row["lifecycle"] as? String == "retired" { return nil }
                if provider == .lumo {
                    guard row["archived"] as? Bool != true,
                          let capabilities = row["capabilities"] as? Object,
                          capabilities["completion_chat"] as? Bool == true else { return nil }
                }
                var candidate = connection
                candidate.model = id
                candidate.upstream = "catalog"
                guard (try? candidate.validate()) != nil else { return nil }
                let modalities = row["architecture"] as? Object ?? row
                if let outputs = modalities["output_modalities"] as? [String], !outputs.contains(where: { $0.lowercased() == "text" }) { return nil }
                if let inputs = modalities["input_modalities"] as? [String], !inputs.contains(where: { $0.lowercased() == "text" }) { return nil }
                if provider == .ollama, id.lowercased().hasSuffix(":cloud") || row["remote_model"] != nil || row["remote_host"] != nil { return nil }
                let detail: String? = if provider == .ollama, let bytes = row["size"] as? Int64, bytes > 0 {
                    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + " on disk"
                } else if let tokens = (row["context_length"] ?? row["max_context_length"] ?? row["max_input_tokens"] ?? row["max_prompt_length"]) as? Int, tokens > 0 {
                    tokens.formatted() + " token context"
                } else { nil }
                let rates: WritingRates? = switch provider {
                case .xAI: WritingPricing.xAI(row)
                case .openRouter: WritingPricing.router(row)
                default: nil
                }
                return WritingModelChoice(id: id, name: (row["display_name"] ?? row["name"]) as? String, detail: detail, rates: rates)
            }
            cursor = nil
            if provider == .anthropic, root["has_more"] as? Bool == true {
                guard let next = root["last_id"] as? String, !next.isEmpty, next.utf8.count <= 200,
                      visited.count < 8, visited.insert(next).inserted else { throw WritingFailure.invalidReply }
                cursor = next
            }
        } while cursor != nil
        if !choices.isEmpty, provider == .openAI || provider == .anthropic {
            let prices = try await priceTable(for: connection)
            for index in choices.indices {
                let item = choices[index]
                if provider == .anthropic {
                    // Join the official display name to the price table, never guess from a model prefix.
                    choices[index].rates = prices[item.name] ?? prices["Claude " + item.name]
                } else {
                    choices[index].rates = prices[item.id]
                }
            }
        }
        if provider.hasOfficialPricing {
            choices.removeAll { $0.rates?.valid != true }
            if choices.isEmpty { throw WritingFailure.unknownPrice }
        }
        return Self.sortedChoices(choices)
    }

    func routingChoices(for connection: WritingConnection) async throws -> [WritingModelChoice] {
        var checked = connection
        checked.upstream = "catalog"
        try checked.validate()
        guard connection.provider == .openRouter, let base = connection.baseURL else { throw WritingFailure.invalidConfiguration }
        let url = base.appendingPathComponent("models").appendingPathComponent(connection.model).appendingPathComponent("endpoints")
        let bytes = try await data(URLRequest(url: url))
        guard let root = try? JSONSerialization.jsonObject(with: bytes) as? Object,
              let model = root["data"] as? Object, model["id"] as? String == connection.model, let rows = model["endpoints"] as? [Object] else { throw WritingFailure.invalidReply }
        return Self.sortedChoices(rows.compactMap { row in
            guard let tag = row["tag"] as? String else { return nil }
            var candidate = connection
            candidate.upstream = tag
            guard (try? candidate.validate()) != nil else { return nil }
            guard let rates = WritingPricing.router(row) else { return nil }
            return WritingModelChoice(id: tag, name: row["provider_name"] as? String, rates: rates)
        })
    }

    private static func sortedChoices(_ choices: [WritingModelChoice]) -> [WritingModelChoice] {
        // A repeated identifier with conflicting prices is unsafe to select.
        let groups = Dictionary(grouping: choices, by: \.id)
        return groups.values.compactMap { rows -> WritingModelChoice? in
            guard let first = rows.first, rows.allSatisfy({ $0.rates == first.rates }) else { return nil }
            return first
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
