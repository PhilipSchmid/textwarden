import Foundation

struct WritingModelChoice: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String?

    init(id: String, name: String? = nil, detail: String? = nil) {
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
        guard let base = connection.baseURL else { throw WritingFailure.invalidConfiguration }
        let path: URL
        let provider = connection.provider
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
                var candidate = connection
                candidate.model = id
                candidate.upstream = "catalog"
                guard (try? candidate.validate()) != nil else { return nil }
                let modalities = row["architecture"] as? Object ?? row
                if let outputs = modalities["output_modalities"] as? [String], !outputs.contains("text") { return nil }
                if let inputs = modalities["input_modalities"] as? [String], !inputs.contains("text") { return nil }
                if provider == .ollama, id.lowercased().hasSuffix(":cloud") || row["remote_model"] != nil || row["remote_host"] != nil { return nil }
                if provider == .openAI {
                    // The /models list does not advertise compatible API operations.
                    let excluded = ["embedding", "whisper", "tts", "dall-e", "gpt-image", "moderation", "realtime", "audio", "transcribe", "sora", "babbage", "davinci", "codex-mini-latest"]
                    if excluded.contains(where: { id.lowercased().contains($0) }) { return nil }
                }
                let detail: String? = if provider == .ollama, let bytes = row["size"] as? Int64, bytes > 0 {
                    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + " on disk"
                } else if let tokens = (row["context_length"] ?? row["max_input_tokens"] ?? row["max_prompt_length"]) as? Int, tokens > 0 {
                    tokens.formatted() + " token context"
                } else { nil }
                return WritingModelChoice(id: id, name: (row["display_name"] ?? row["name"]) as? String, detail: detail)
            }
            cursor = nil
            if provider == .anthropic, root["has_more"] as? Bool == true {
                guard let next = root["last_id"] as? String, !next.isEmpty, next.utf8.count <= 200,
                      visited.count < 8, visited.insert(next).inserted else { throw WritingFailure.invalidReply }
                cursor = next
            }
        } while cursor != nil
        var sorted = Self.sortedChoices(choices)
        if let index = sorted.firstIndex(where: { $0.id == provider.defaultModel }) {
            let suggested = sorted.remove(at: index)
            sorted.insert(suggested, at: 0)
        }
        return sorted
    }

    func routingChoices(for connection: WritingConnection) async throws -> [WritingModelChoice] {
        var checked = connection
        checked.upstream = "catalog"
        try checked.validate()
        guard connection.provider == .openRouter, let base = connection.baseURL else { throw WritingFailure.invalidConfiguration }
        let url = base.appendingPathComponent("models").appendingPathComponent(connection.model).appendingPathComponent("endpoints")
        let bytes = try await data(URLRequest(url: url))
        guard let root = try? JSONSerialization.jsonObject(with: bytes) as? Object,
              let model = root["data"] as? Object, let rows = model["endpoints"] as? [Object] else { throw WritingFailure.invalidReply }
        return Self.sortedChoices(rows.compactMap { row in
            guard let tag = row["tag"] as? String else { return nil }
            var candidate = connection
            candidate.upstream = tag
            guard (try? candidate.validate()) != nil else { return nil }
            if let prices = row["pricing"] as? Object, let limits = connection.rates {
                for (key, limit) in [("prompt", limits.input / 1_000_000), ("completion", limits.output / 1_000_000), ("request", 0.0)] {
                    if let raw = prices[key] as? String, let price = Double(raw), price > limit { return nil }
                }
            }
            return WritingModelChoice(id: tag, name: row["provider_name"] as? String)
        })
    }

    private static func sortedChoices(_ choices: [WritingModelChoice]) -> [WritingModelChoice] {
        var seen = Set<String>()
        return choices.filter { seen.insert($0.id).inserted }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
