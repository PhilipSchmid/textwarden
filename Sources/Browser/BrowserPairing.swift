import CryptoKit
import Foundation
import Security

/// The browser keeps only the public key copied from Settings. The release app
/// owns the corresponding device-local Keychain item across app updates.
enum BrowserPairing {
    private static var keyQuery: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "io.textwarden.browser.pairing.v1",
        kSecAttrAccount as String: "identity",
        kSecAttrAccessGroup as String: "KSW8RTNTKJ.io.textwarden.TextWarden",
        kSecUseDataProtectionKeychain as String: true,
        kSecAttrSynchronizable as String: false,
    ] }

    static func identity(create: Bool = false) throws -> P256.KeyAgreement.PrivateKey {
        var query = keyQuery
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data {
            return try P256.KeyAgreement.PrivateKey(rawRepresentation: bytes)
        }
        guard create, status == errSecItemNotFound else { throw BrowserWireError.invalidMessage }
        let key = P256.KeyAgreement.PrivateKey()
        var attributes = keyQuery
        attributes[kSecValueData as String] = key.rawRepresentation
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let result = SecItemAdd(attributes as CFDictionary, nil)
        if result == errSecDuplicateItem { return try identity() }
        guard result == errSecSuccess else { throw BrowserWireError.invalidMessage }
        return key
    }

    static func pairingCode() throws -> String {
        try "TW1-" + identity(create: true).publicKey.x963Representation.base64EncodedString()
    }
}

/// A connection gets a fresh browser key and app salt. Each direction has its
/// own key and ordered record counter. Counters are implicit on the ordered port.
final class PairedBrowserChannel {
    struct Record: Codable {
        let data: Data
    }

    let salt: Data
    private let incoming: SymmetricKey
    private let outgoing: SymmetricKey
    private var received: UInt64 = 0
    private var sent: UInt64 = 0

    init(clientKey: Data, identity: P256.KeyAgreement.PrivateKey) throws {
        let peer = try P256.KeyAgreement.PublicKey(x963Representation: clientKey)
        let shared = try identity.sharedSecretFromKeyAgreement(with: peer)
        let random = SymmetricKey(size: .bits256)
        let salt = random.withUnsafeBytes { Data($0) }
        self.salt = salt
        func key(_ direction: String) -> SymmetricKey {
            shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                           sharedInfo: Data("TextWarden paired browser v1/\(direction)".utf8),
                                           outputByteCount: 32)
        }
        incoming = key("to-app")
        outgoing = key("to-browser")
    }

    private func nonce(_ counter: UInt64) throws -> AES.GCM.Nonce {
        var number = counter.bigEndian
        let suffix = withUnsafeBytes(of: &number) { Data($0) }
        return try AES.GCM.Nonce(data: Data(repeating: 0, count: 4) + suffix)
    }

    /// One socket reader calls open. Only the serialized writer calls seal.
    func open(_ payload: Data) throws -> BrowserMessage {
        let record = try JSONDecoder().decode(Record.self, from: payload)
        guard received < UInt64.max, record.data.count >= 16 else { throw BrowserWireError.invalidMessage }
        let box = try AES.GCM.SealedBox(nonce: nonce(received), ciphertext: record.data.dropLast(16), tag: record.data.suffix(16))
        let plaintext = try AES.GCM.open(box, using: incoming)
        let message = try JSONDecoder().decode(BrowserMessage.self, from: plaintext)
        try message.validate()
        received += 1
        return message
    }

    func seal(_ message: BrowserMessage) throws -> Data {
        guard sent < UInt64.max else { throw BrowserWireError.invalidMessage }
        try message.validate()
        let plaintext = try JSONEncoder().encode(message)
        // Base64 plus the JSON wrapper must fit the native-messaging limit.
        guard ((plaintext.count + 18) / 3) * 4 + 11 <= BrowserWire.maximumLength else { throw BrowserWireError.oversizedMessage }
        let box = try AES.GCM.seal(plaintext, using: outgoing, nonce: nonce(sent))
        let record = Record(data: box.ciphertext + box.tag)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let packet = try BrowserWire.frame(encoder.encode(record))
        sent += 1
        return packet
    }
}
