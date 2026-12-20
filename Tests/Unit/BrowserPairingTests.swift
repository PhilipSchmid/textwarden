import CryptoKit
import Foundation
@testable import TextWarden
import XCTest

final class BrowserPairingTests: XCTestCase {
    func testIndependentPeerReadsReplyAndSendsEditorRecord() throws {
        let app = P256.KeyAgreement.PrivateKey()
        let client = P256.KeyAgreement.PrivateKey()
        let channel = try PairedBrowserChannel(clientKey: client.publicKey.x963Representation, identity: app)
        let shared = try client.sharedSecretFromKeyAgreement(with: app.publicKey)
        let nonce = try AES.GCM.Nonce(data: Data(repeating: 0, count: 12))
        func key(_ direction: String) -> SymmetricKey {
            shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: channel.salt,
                                           sharedInfo: Data("TextWarden paired browser v1/\(direction)".utf8),
                                           outputByteCount: 32)
        }

        let message = BrowserMessage(kind: "status", session: UUID().uuidString)
        var frame = try channel.seal(message)
        let payload = try XCTUnwrap(BrowserWire.takePayload(from: &frame))
        let record = try JSONDecoder().decode(PairedBrowserChannel.Record.self, from: payload)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: record.data.dropLast(16), tag: record.data.suffix(16))
        let reply = try AES.GCM.open(box, using: key("to-browser"))
        XCTAssertEqual(try JSONDecoder().decode(BrowserMessage.self, from: reply).session, message.session)

        let outbound = try AES.GCM.seal(JSONEncoder().encode(message), using: key("to-app"), nonce: nonce)
        let next = PairedBrowserChannel.Record(data: outbound.ciphertext + outbound.tag)
        let encoded = try JSONEncoder().encode(next)
        XCTAssertEqual(try channel.open(encoded).session, message.session)
        XCTAssertThrowsError(try channel.open(encoded))
    }
}
