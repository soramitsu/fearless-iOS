import CryptoKit
import Foundation
import TonSwift
import WalletCore
import XCTest
@testable import WalletEngine

final class TonWebsiteTransactionTests: XCTestCase {
    func testConsentBindsSimulatedMessageAndOnlyOneSignedBoCIsSubmittedToTheMockNode() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let services = WalletEngineFactory.makeLiveServices(configuration: .init(storageDirectory: directory,
            keychainService: directory.lastPathComponent, urlSession: URLSession(configuration: configuration)), tracking: .impatient)
        let password = "TON-Send-Example-Test-Only-2026"
        let words = Array(repeating: "abandon", count: 11) + ["about"]
        try await services.vault.initialize(password: password)
        let wallet = try await services.wallets.addWallet(name: "Disposable", source: .mnemonic(words: words, options: .standard))
        let signer = try XCTUnwrap(services.tonAccounts)
        let account = try await signer.tonAccount(for: wallet.id)

        var fee = 1_350_000
        let sent = expectation(description: "Signed message submitted only once")
        sent.assertForOverFulfill = true
        let lock = NSLock()
        var broadcasts: [String] = []
        EngineStubURLProtocol.install { req in
            let url = try XCTUnwrap(req.url)
            guard url.host == "testnet.tonapi.io" else { throw URLError(.unsupportedURL) }
            switch url.path {
            case "/v2/wallet/" + account.rawAddress + "/seqno": return ["seqno": 7]
            case "/v2/traces/emulate", "/v2/events/emulate":
                XCTAssertEqual(url.query, "ignore_signature_check=true")
                let body = try EngineStubURLProtocol.body(req)
                let boc = try XCTUnwrap(body["boc"] as? String)
                XCTAssertFalse(boc.isEmpty)
                if url.path.contains("traces") {
                    return ["transaction": ["success": true, "aborted": false, "account": ["address": account.rawAddress],
                                             "total_fees": lock.withLock { fee }]] as [String: Any]
                }
                return ["is_scam": false, "in_progress": false, "actions": [["status": "ok",
                        "simple_preview": ["description": "Transfer TON", "value": "0.01 TON"]]]] as [String: Any]
            case "/v2/blockchain/message":
                XCTAssertNil(url.query)
                let data = try EngineStubURLProtocol.body(req)
                let wire = try XCTUnwrap(data["boc"] as? String)
                lock.withLock { broadcasts.append(wire) }
                sent.fulfill()
                return [:] as [String: String]
            default: throw URLError(.unsupportedURL)
            }
        }

        let comment = try Builder().store(uint: 0, bits: 32).writeSnakeData(Data("Test payment".utf8)).endCell().toBoc().base64EncodedString()
        func review(_ changes: [String: Any] = [:], message: [String: Any]? = nil) async throws -> TonWebsiteTransferReview {
            var body: [String: Any] = ["from": account.testnetDisplayAddress, "network": "-3",
                                      "messages": [message ?? ["address": account.testnetDisplayAddress, "amount": "10000000",
                                                                 "payload": comment, "stateInit": account.stateInit]]]
            body.merge(changes) { _, value in value }
            let parameters = String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
            return try await signer.reviewTonTransaction(walletID: wallet.id, address: account.rawAddress, network: .testnet,
                                                         requestID: "disposable/0", parameters: parameters)
        }
        for changes: [String: Any] in [["network": "-239"], ["from": "0:" + String(repeating: "00", count: 32)],
                                      ["valid_until": 3], ["valid_until": NSNull()], ["items": []], ["messages": []]] {
            do { _ = try await review(changes); XCTFail("Accepted malformed request") } catch {}
        }
        for invalid: [String: Any] in [["address": account.rawAddress, "amount": "42"],
            ["address": account.displayAddress, "amount": "42", "payload": "AQ=="],
            ["address": account.displayAddress, "amount": "42", "stateInit": comment],
            ["address": account.displayAddress, "amount": "42", "extra_currency": ["8": "55"]]] {
            do { _ = try await review(message: invalid); XCTFail("Accepted malformed message") } catch {}
        }

        let explicitExpiry = UInt64(Date().timeIntervalSince1970) + 200
        let explicit = try await review(["valid_until": explicitExpiry])
        XCTAssertEqual(explicit.expires, explicitExpiry)
        // The account waits for a lost message until it expires, so a website cannot ask for years.
        let capped = try await review(["valid_until": UInt64(UInt32.max)])
        XCTAssertLessThanOrEqual(capped.expires, UInt64(Date().timeIntervalSince1970) + 300)
        let reviewed = try await review()
        XCTAssertEqual(reviewed.network, .testnet)
        XCTAssertEqual(reviewed.destination, account.testnetDisplayAddress)
        XCTAssertEqual(reviewed.effects, ["0.01 TON · Transfer TON"])
        XCTAssertEqual(reviewed.estimatedFee, 1_350_000)
        XCTAssertEqual(reviewed.payloadHash?.count, 64)
        XCTAssertEqual(reviewed.comment, "Test payment")
        XCTAssertNil(EngineStore.comment(in: nil))
        // An order to a contract is not a text.
        XCTAssertNil(EngineStore.comment(in: try Builder().store(uint: 0x0F8A_7EA5, bits: 32).writeSnakeData(Data("Test".utf8)).endCell().toBoc().base64EncodedString()))
        XCTAssertEqual(reviewed.stateInitHash, String(account.rawAddress.dropFirst(2)))
        let restore = try TonConnectTransferRequest.decodeCanonical(reviewed.request)
        do { _ = try await signer.sendTonTransaction(walletID: wallet.id, review: reviewed, approval: .password("wrong")); XCTFail("Missing consent") }
        catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
        lock.withLock { fee += 50000 }
        do { _ = try await signer.sendTonTransaction(walletID: wallet.id, review: reviewed, approval: .password(password)); XCTFail("Accepted changed fee") }
        catch { XCTAssertNotNil(error as? WalletError) }
        lock.withLock { fee -= 49988 }
        XCTAssertTrue(lock.withLock { broadcasts.isEmpty })
        let result = try await signer.sendTonTransaction(walletID: wallet.id, review: reviewed, approval: .password(password))
        await fulfillment(of: [sent], timeout: 1)
        XCTAssertEqual(lock.withLock { broadcasts }, [result.boc])
        let message = try TonTransferTransactionBuilder.inspectSignedMessage(XCTUnwrap(Data(base64Encoded: result.boc)), tonConnect: restore)
        XCTAssertEqual(message.sequenceNumber, 7)
        XCTAssertEqual(message.amountNanotons, "10000000")
        XCTAssertFalse(message.bounce)
        XCTAssertEqual(message.messageBodyHashHex, try restore.bindingHashHex())
        XCTAssertTrue(try Curve25519.Signing.PublicKey(rawRepresentation: restore.publicKey).isValidSignature(message.signature,
            for: Data(hexStringSSF: message.signingPayloadHashHex)))
        do { _ = try await signer.sendTonTransaction(walletID: wallet.id, review: reviewed, approval: .password(password)); XCTFail("Duplicate submission") }
        catch { XCTAssertNotNil(error as? WalletError) }
        await services.vault.lock()
        do { _ = try await signer.sendTonTransaction(walletID: wallet.id, review: reviewed, approval: .password(password)); XCTFail("Sent while locked") }
        catch { XCTAssertEqual(error as? WalletError, .vaultLocked) }
    }
}
