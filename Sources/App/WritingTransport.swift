import Foundation

/// Stateless text inference. One POST per deliberate generation, including on network failure.
struct WritingTransport {
    static let shared = configured(direct: false)
    private static let direct = configured(direct: true)

    static func transport(for connection: WritingConnection) -> Self {
        connection.baseURL?.host.map(WritingConnection.loopback) == true ? direct : shared
    }

    private static func configured(direct: Bool) -> Self {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        config.waitsForConnectivity = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        if direct { config.connectionProxyDictionary = [:] }
        return Self(session: URLSession(configuration: config))
    }

    let session: URLSession
    static let outputLimit = 2048
    typealias Object = [String: Any]

    static var schema: Object {
        let fields = ["original", "suggested", "explanation"]
        let item: Object = ["type": "object",
                            "additionalProperties": false,
                            "required": fields,
                            "properties": Dictionary(uniqueKeysWithValues: fields.map { ($0, ["type": "string"]) })]
        return ["type": "object",
                "additionalProperties": false,
                "required": ["suggestions"],
                "properties": ["suggestions": ["type": "array", "items": item]]]
    }

    static func request(
        _ connection: WritingConnection,
        instructions: String,
        content: String,
        styleReview: Bool,
        preset: StyleTemperaturePreset,
        variationSeed: UInt64? = nil,
        rates: WritingRates? = nil
    ) throws -> URLRequest {
        try connection.validate()
        guard let base = connection.baseURL else { throw WritingFailure.invalidConfiguration }
        let claude = connection.provider == .anthropic
        var request = URLRequest(url: base.appendingPathComponent(claude ? "messages" : "chat/completions"))
        var body: Object = ["model": connection.model, "stream": false]
        let variation = switch preset {
        case .consistent: "Use conventional wording with minimal variation."
        case .balanced: "Use natural wording appropriate to the requested style."
        case .creative: "Vary phrasing while preserving the facts and requested style."
        }
        let retry = variationSeed == nil ? "" : "\nFind an alternative phrasing in the requested style."
        let instructions = instructions + "\n" + variation + retry
        let user = ["role": "user", "content": content]
        if claude {
            body["system"] = instructions
            body["messages"] = [user]
            body["max_tokens"] = outputLimit
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if styleReview { body["output_config"] = ["format": ["type": "json_schema", "schema": schema]] }
        } else {
            body["messages"] = [["role": "system", "content": instructions], user]
            body[connection.provider == .openAI ? "max_completion_tokens" : "max_tokens"] = outputLimit
            // Short editing requests do not need an extended reasoning pass.
            if connection.provider == .ollama {
                body["reasoning_effort"] = "none"
                if let variationSeed { body["seed"] = variationSeed & 0x7FFF_FFFF }
            }
            if connection.provider == .openAI || connection.provider == .xAI { body["store"] = false }
            if styleReview { body["response_format"] = ["type": "json_schema", "json_schema": ["name": "style_review", "strict": true, "schema": schema]] }
            if connection.provider == .openRouter {
                guard let rates, rates.valid else { throw WritingFailure.unknownPrice }
                let routing: Object = ["only": [connection.upstream],
                                       "allow_fallbacks": false,
                                       "require_parameters": true,
                                       "data_collection": "deny",
                                       "max_price": ["prompt": rates.input, "completion": rates.output, "request": 0]]
                body["provider"] = routing
                body["plugins"] = [["id": "context-compression", "enabled": false]]
                request.setValue("false", forHTTPHeaderField: "X-OpenRouter-Cache")
            }
        }
        if connection.provider.customServer {
            body["temperature"] = variationSeed == nil ? preset.temperature : preset.retryTemperature
        }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        guard (request.httpBody?.count ?? 0) <= 48000 else { throw WritingFailure.tooLong }
        return request
    }

    struct Reply {
        let text: String
        let input: Int?
        let output: Int?
        let cost: Double?
    }

    static func decode(_ data: Data, provider: WritingProvider) throws -> Reply {
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? Object else { throw WritingFailure.invalidReply }
        let value: String?
        let usage = body["usage"] as? Object ?? [:]
        if provider == .anthropic {
            guard body["stop_reason"] as? String == "end_turn",
                  let blocks = body["content"] as? [Object], blocks.count == 1, blocks[0]["type"] as? String == "text" else { throw WritingFailure.incomplete }
            value = blocks[0]["text"] as? String
        } else {
            guard let choices = body["choices"] as? [Object], choices.count == 1, choices[0]["finish_reason"] as? String == "stop",
                  let message = choices[0]["message"] as? Object, message["refusal"] as? String == nil else { throw WritingFailure.incomplete }
            value = message["content"] as? String
        }
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              value.utf8.count <= 96000 else { throw WritingFailure.invalidReply }
        func count(_ key: String) -> Int? {
            guard let numeric = usage[key] as? NSNumber, CFGetTypeID(numeric) != CFBooleanGetTypeID(),
                  let value = numeric as? Int, (1 ... 10_000_000).contains(value) else { return nil }
            return value
        }
        var cost: Double?
        func charge(_ field: Any?) -> Double? {
            guard let number = field as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite, number.doubleValue >= 0 else { return nil }
            return number.doubleValue
        }
        if provider == .xAI, let ticks = usage["cost_in_usd_ticks"] as? NSNumber,
           CFGetTypeID(ticks) != CFBooleanGetTypeID(), let amount = ticks as? Int64, amount >= 0
        {
            // xAI defines 100 million ticks per US cent.
            cost = Double(amount) / 10_000_000_000
        }
        if provider == .openRouter, let reported = charge(usage["cost"]) {
            cost = reported
            if usage["is_byok"] as? Bool == true {
                if let details = usage["cost_details"] as? Object, let upstream = charge(details["upstream_inference_cost"]),
                   (reported + upstream).isFinite { cost = reported + upstream } else { cost = nil }
            }
        }
        return .init(text: value,
                     input: count(provider == .anthropic ? "input_tokens" : "prompt_tokens"),
                     output: count(provider == .anthropic ? "output_tokens" : "completion_tokens"),
                     cost: cost)
    }

    func generate(_ request: URLRequest, provider: WritingProvider) async throws -> Reply {
        let bytes = try await data(request, provider: provider)
        return try Self.decode(bytes, provider: provider)
    }

    func data(_ request: URLRequest, maximumBytes: Int = 512 * 1024, provider: WritingProvider? = nil) async throws -> Data {
        let localOllama = provider == .ollama && request.url?.host.map(WritingConnection.loopback) == true
        do {
            return try await LanguageToolClient.readBoundedResponse(for: request, session: session, maximumBytes: maximumBytes)
        } catch LanguageToolError.redirectRefused {
            throw WritingFailure.redirect
        } catch let LanguageToolError.badStatus(code) {
            switch code {
            case 401, 403: throw WritingFailure.authentication
            case 402: throw WritingFailure.quota
            case 408, 504: throw localOllama ? WritingFailure.ollamaTimeout : WritingFailure.timedOut
            case 404 where provider == .ollama && request.url?.path.hasSuffix("/api/show") == true: throw WritingFailure.ollamaModelMissing
            case 400, 404, 422: throw WritingFailure.invalidConfiguration
            default: throw WritingFailure.unavailable
            }
        } catch LanguageToolError.responseTooLarge {
            throw WritingFailure.invalidReply
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw localOllama ? WritingFailure.ollamaTimeout : WritingFailure.timedOut
            case .cannotConnectToHost where localOllama, .networkConnectionLost where localOllama: throw WritingFailure.ollamaConnection
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: throw WritingFailure.offline
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid, .clientCertificateRequired, .clientCertificateRejected: throw WritingFailure.tls
            default: throw WritingFailure.connection
            }
        }
    }

    func openRouterCreditRemaining(_ connection: WritingConnection) async throws -> Double? {
        guard connection.provider == .openRouter, let base = connection.baseURL else { throw WritingFailure.invalidConfiguration }
        let request = try await WritingCredential.authorized(URLRequest(url: base.appendingPathComponent("key")), connection: connection)
        let bytes = try await data(request)
        guard let root = try? JSONSerialization.jsonObject(with: bytes) as? Object, let account = root["data"] as? Object,
              let remaining = account["limit_remaining"] else { throw WritingFailure.invalidReply }
        if remaining is NSNull { return nil }
        guard let amount = remaining as? Double, amount.isFinite else { throw WritingFailure.invalidReply }
        return max(0, amount)
    }

    func ollamaMetadata(_ connection: WritingConnection, list: Bool) async throws -> Object {
        guard connection.provider == .ollama, let base = connection.baseURL, base.lastPathComponent == "v1" else { throw WritingFailure.invalidConfiguration }
        var request = URLRequest(url: base.deletingLastPathComponent().appendingPathComponent(list ? "api/tags" : "api/show"))
        if !list {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: ["model": connection.model])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        try WritingCredential.authorize(&request, connection: connection)
        let bytes = try await data(request, provider: connection.provider)
        guard let body = (try? JSONSerialization.jsonObject(with: bytes)) as? Object else { throw WritingFailure.invalidReply }
        return body
    }

    func verifyLocalModel(_ connection: WritingConnection) async throws {
        let info = try await ollamaMetadata(connection, list: false)
        guard info["remote_model"] == nil, info["remote_host"] == nil,
              let modelInfo = info["model_info"] as? Object, !modelInfo.isEmpty,
              !connection.model.lowercased().hasSuffix(":cloud") else { throw WritingFailure.localModel }
    }
}
