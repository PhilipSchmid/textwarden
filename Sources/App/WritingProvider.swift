import CryptoKit
import Foundation
import LocalAuthentication
import Security

enum WritingProvider: String, CaseIterable, Codable, Identifiable {
    case apple, openAI, anthropic, xAI, openRouter, lumo, ollama, compatible

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        case .xAI: "xAI"
        case .openRouter: "OpenRouter"
        case .lumo: "Proton Lumo"
        case .ollama: "Ollama"
        case .compatible: DisplayLanguage.text("OpenAI-compatible server")
        }
    }

    var endpoint: String {
        switch self {
        case .apple: ""
        case .openAI: "https://api.openai.com/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        case .xAI: "https://api.x.ai/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .lumo: "https://lumo-api.proton.me/v1"
        case .ollama: "http://127.0.0.1:11434/v1"
        case .compatible: "http://127.0.0.1:8000/v1"
        }
    }

    var customServer: Bool {
        self == .ollama || self == .compatible
    }

    var hasOfficialPricing: Bool {
        switch self {
        case .openAI, .anthropic, .xAI, .openRouter: true
        case .apple, .lumo, .ollama, .compatible: false
        }
    }
}

enum WritingFailure: Error, LocalizedError, Equatable {
    case usageUnavailable, inProgress, invalidConfiguration, connection, authentication, keychain, timedOut, tls, offline, redirect
    case monthlyLimit, unknownPrice, unknownSpend, billingConsent
    case ollamaConnection, ollamaModelMissing, ollamaTimeout
    case unavailable, overloaded, quota, invalidReply, incomplete, unsupported, cooldown, budget, tooLong, localModel

    var errorDescription: String? {
        DisplayLanguage.text(message)
    }

    private var message: String {
        switch self {
        case .usageUnavailable: "Cannot read or save this Mac’s writing usage. Requests are paused."
        case .inProgress: "Another writing request is in progress. Wait for it to finish."
        case .invalidConfiguration: "Check the writing provider, model and server address in Settings."
        case .ollamaConnection: "Can’t reach Ollama. Start it on this Mac and retry."
        case .ollamaModelMissing: "Model not found in Ollama. Install it or choose another in Writing Providers."
        case .ollamaTimeout: "Ollama timed out. Retry after the model loads or choose a smaller model."
        case .connection: "Could not reach the writing server. Check its address and connection."
        case .authentication: "The provider rejected the credential. Check the saved key and its permissions."
        case .keychain: "The private Keychain item is unavailable. Unlock this Mac or check the app’s signing permissions."
        case .timedOut: "The writing request timed out. The provider may already have processed it."
        case .tls: "Could not establish a trusted secure connection to the writing server."
        case .offline: "The network connection is unavailable or was interrupted."
        case .redirect: "The server redirected the request. Configure its final address."
        case .unavailable: "The writing server or model is unavailable. Try again later."
        case .overloaded, .cooldown: "The writing provider has asked TextWarden to wait. Try again later."
        case .quota: "The writing provider rejected the request because of an account or billing limit."
        case .invalidReply: "The provider returned an unreadable writing response."
        case .incomplete: "The provider stopped before returning a complete result."
        case .unsupported: "Run Test connection in Writing Providers to enable style suggestions."
        case .monthlyLimit: "Not enough monthly allowance. Check Writing Providers in Settings."
        case .billingConsent: "Choose Change… to confirm billing for this server and model."
        case .unknownPrice: "Unknown model price. Choose a priced model or local Ollama."
        case .unknownSpend: "Earlier costs are unknown. Paid requests are blocked until next month."
        case .budget: "Automatic review is paused by the usage limits in Writing settings."
        case .tooLong: "This passage is too long for a writing request. Select a shorter passage."
        case .localModel: "Choose an installed Ollama model with local weights."
        }
    }
}

struct WritingConnection: Codable, Equatable {
    var provider: WritingProvider = .apple
    var model = ""
    var address = ""
    var upstream = ""

    init(_ provider: WritingProvider = .apple) {
        self.provider = provider
        address = provider.endpoint
    }

    var isLocalOllama: Bool {
        provider == .ollama && baseURL?.host.map(Self.loopback) == true
    }

    var requiresManagedBilling: Bool {
        provider == .lumo || (provider.customServer && !isLocalOllama)
    }

    /// A hosted provider entered as a custom URL must still use its own pricing controls.
    var allowsManagedBilling: Bool {
        guard requiresManagedBilling, let host = baseURL?.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) else { return false }
        return !WritingProvider.allCases.contains { service in
            service.hasOfficialPricing && URL(string: service.endpoint)?.host == host
        }
    }

    var destination: String {
        if provider == .openRouter { return "OpenRouter → " + upstream }
        if provider.customServer { return provider.title + " · " + (baseURL?.host ?? DisplayLanguage.text("Unknown server")) }
        return provider.title
    }

    var baseURL: URL? {
        let value = provider.customServer ? address : provider.endpoint
        guard value.utf8.count <= 1024, !value.contains("%"), !value.contains("\\"),
              let parts = URLComponents(string: value), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1 ... 65535).contains($0) }) ?? true,
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              parts.scheme == "https" || (parts.scheme == "http" && Self.loopback(host)),
              let url = parts.url else { return nil }
        return url
    }

    static func loopback(_ host: String) -> Bool {
        ["127.0.0.1", "::1", "[::1]", "localhost"].contains(host.lowercased())
    }

    func validate() throws {
        guard baseURL != nil, !model.isEmpty, model.utf8.count <= 200,
              model.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._:/-]*\z"#, options: .regularExpression) != nil,
              provider != .openRouter || upstream.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,127}\z"#, options: .regularExpression) != nil
        else { throw WritingFailure.invalidConfiguration }
        if provider == .openRouter {
            let parts = model.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }), !model.contains(":"),
                  !model.hasPrefix("~"), !model.hasPrefix("openrouter/"), !model.hasPrefix("switchpoint/")
            else {
                throw WritingFailure.invalidConfiguration
            }
        }
    }

    var credentialID: String? {
        guard let baseURL else { return nil }
        return SHA256.hash(data: Data((provider.rawValue + "|" + baseURL.absoluteString).utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}

enum WritingCredential {
    private static let group = "KSW8RTNTKJ.io.textwarden.TextWarden"

    // The unprovisioned Dev app must never access the release app's Keychain group.
    private static let sessionLock = NSLock()
    private static var sessionKeys: [String: String] = [:]

    private static func sessionKey(_ connection: WritingConnection) -> String? {
        guard let account = connection.credentialID else { return nil }
        sessionLock.lock()
        defer { sessionLock.unlock() }
        return sessionKeys[account]
    }

    private static func setSessionKey(_ key: String?, for connection: WritingConnection) throws {
        guard let account = connection.credentialID else { throw WritingFailure.invalidConfiguration }
        sessionLock.lock()
        defer { sessionLock.unlock() }
        sessionKeys[account] = key
    }

    private static func query(_ connection: WritingConnection) throws -> [String: Any] {
        guard let account = connection.credentialID else { throw WritingFailure.invalidConfiguration }
        let context = LAContext()
        context.interactionNotAllowed = true
        return [kSecUseDataProtectionKeychain as String: true,
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "io.textwarden.writing",
                kSecAttrAccount as String: account,
                kSecAttrAccessGroup as String: group,
                kSecAttrSynchronizable as String: false,
                kSecUseAuthenticationContext as String: context]
    }

    private static func validate(_ secret: String, for connection: WritingConnection) throws {
        guard connection.baseURL?.scheme == "https", !secret.isEmpty, secret.utf8.count <= 8192,
              secret.utf8.allSatisfy({ (33 ... 126).contains($0) }) else { throw WritingFailure.invalidConfiguration }
    }

    static func save(_ secret: String, for connection: WritingConnection) throws {
        try validate(secret, for: connection)
        if BuildInfo.isDevelopment { return try setSessionKey(secret, for: connection) }
        let query = try query(connection)
        let fields: [String: Any] = [kSecValueData as String: Data(secret.utf8),
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let updated = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound,
              SecItemAdd(query.merging(fields) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw WritingFailure.keychain }
    }

    static func remove(_ connection: WritingConnection) throws {
        if BuildInfo.isDevelopment { return try setSessionKey(nil, for: connection) }
        let status = try SecItemDelete(query(connection) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw WritingFailure.keychain }
    }

    static func exists(_ connection: WritingConnection) -> Bool {
        if BuildInfo.isDevelopment { return sessionKey(connection) != nil }
        guard let query = try? query(connection) else { return false }
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func authorized(_ request: URLRequest, connection: WritingConnection, enteredKey: String? = nil) async throws -> URLRequest {
        var request = request
        try authorize(&request, connection: connection, enteredKey: enteredKey)
        return request
    }

    static func authorize(_ request: inout URLRequest, connection: WritingConnection, enteredKey: String? = nil) throws {
        guard let base = connection.baseURL, let url = request.url,
              url.scheme == base.scheme, url.host == base.host, url.port == base.port else { throw WritingFailure.invalidConfiguration }
        let secret: String
        if let enteredKey {
            try validate(enteredKey, for: connection)
            secret = enteredKey
        } else {
            guard let saved = try savedKey(connection, base: base) else { return }
            secret = saved
        }
        if connection.provider == .anthropic {
            request.setValue(secret, forHTTPHeaderField: "x-api-key")
        } else {
            request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        }
    }

    private static func savedKey(_ connection: WritingConnection, base: URL) throws -> String? {
        guard base.scheme == "https" else { return nil }
        if BuildInfo.isDevelopment {
            let key = sessionKey(connection)
            if key == nil, !connection.provider.customServer { throw WritingFailure.authentication }
            return key
        }
        var query = try query(connection)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound, connection.provider.customServer { return nil }
        if status == errSecItemNotFound { throw WritingFailure.authentication }
        guard status == errSecSuccess, let data = item as? Data, let secret = String(data: data, encoding: .utf8) else { throw WritingFailure.keychain }
        return secret
    }
}
