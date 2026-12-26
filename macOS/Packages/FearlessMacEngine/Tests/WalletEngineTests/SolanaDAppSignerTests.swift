import CryptoKit
import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SolanaDAppSignerTests: XCTestCase {
    func testMessageAndTransferSignaturesBindReviewedBytesToApprovedWallet() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = WalletEngineConfiguration(storageDirectory: folder, keychainService: folder.lastPathComponent, urlSession: .shared)
        let services = WalletEngineFactory.makeLiveServices(configuration: config)
        let signer = try XCTUnwrap(services.solanaDApps)
        let password = "Example-Test-Account-2026"
        try await services.vault.initialize(password: password)
        let wallet = try await services.wallets.addWallet(name: "Test", source: .seed(hex: String(repeating: "01", count: 32), ecosystem: .solana, options: .standard))
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: XCTUnwrap(wallet.account(for: .solana)).publicKey)
        let address = try await services.wallets.address(of: wallet.id, on: .solanaMainnet)
        let text = "Sign in to example.org\nNonce 12345"
        let bytes = Data(text.utf8)
        let message = SolanaDAppPayload.message(base58: SolanaWire.base58(bytes))
        XCTAssertEqual(try signer.review(message, address: address), .message(text))
        let signed = try await signer.sign(message, address: address, walletID: wallet.id, approval: .password(password))
        XCTAssertTrue(key.isValidSignature(try XCTUnwrap(SolanaWire.decode(signed.signature, byteCount: 64)), for: bytes))
        XCTAssertNil(signed.transaction)
        for bad in [Data([1, 0, 1]), Data("\u{202E}secret".utf8), Data([0xff]), Data(), Data("\n".utf8), Data(repeating: 65, count: 2049)] {
            XCTAssertThrowsError(try signer.review(.message(base58: SolanaWire.base58(bad)), address: address))
        }

        let recipient = "4wBqpZM9xaSheZzJSMawUKKwhdpChKbZ5eu5ky4Vigw"
        let legacy = try SolanaWire.transferMessage(sender: address, recipient: recipient, lamports: 123_456_789, blockhash: recipient)
        for body in [legacy, Data([0x80]) + legacy + Data([0])] {
            let wire = Data([1]) + Data(repeating: 0, count: 64) + body
            let payload = SolanaDAppPayload.transaction(base64: wire.base64EncodedString())
            XCTAssertEqual(try signer.review(payload, address: address), .transfer(recipient: recipient, lamports: 123_456_789))
            let result = try await signer.sign(payload, address: address, walletID: wallet.id, approval: .password(password))
            let signature = try XCTUnwrap(SolanaWire.decode(result.signature, byteCount: 64))
            XCTAssertTrue(key.isValidSignature(signature, for: body))
            XCTAssertEqual(result.transaction, (Data([1]) + signature + body).base64EncodedString())
            XCTAssertThrowsError(try signer.review(payload, address: recipient))
            XCTAssertThrowsError(try signer.review(.transaction(base64: (wire + Data([7])).base64EncodedString()), address: address))
            XCTAssertThrowsError(try signer.review(.message(base58: SolanaWire.base58(body)), address: address))
        }
        do {
            _ = try await signer.sign(message, address: recipient, walletID: wallet.id, approval: .password(password))
            XCTFail("Signed for a different address")
        } catch {}
        do {
            _ = try await signer.sign(message, address: address, walletID: wallet.id, approval: .password("wrong"))
            XCTFail("Signed without approval")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
        await services.vault.lock()
        do {
            _ = try await signer.sign(message, address: address, walletID: wallet.id, approval: .password(password))
            XCTFail("Signed while locked")
        } catch { XCTAssertEqual(error as? WalletError, .vaultLocked) }
    }
}
